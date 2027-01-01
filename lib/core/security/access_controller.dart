import 'dart:async';

import '../json_store.dart';
import '../protocol.dart';
import 'certificate.dart';
import 'trust_store.dart';

enum Decision { allowOnce, allowAlways, deny, block }

class ApprovalRequest {
  ApprovalRequest({
    required this.origin,
    required this.certificate,
    required this.trusted,
  });

  final String origin;
  final BridgeCertificate certificate;

  final bool trusted;

  /// Izin permanen hanya untuk sertifikat tepercaya di halaman yang isinya tidak
  /// bisa diubah pihak lain di jaringan.
  bool get canRemember => trusted && !insecureOrigin;

  bool get insecureOrigin {
    final uri = Uri.parse(origin);
    return uri.scheme == 'http' &&
        !const {'localhost', '127.0.0.1', '[::1]', '::1'}.contains(uri.host);
  }
}

/// Perkiraan pemilik situs: `a.toko.co.id` dan `b.toko.co.id` menjadi
/// `toko.co.id`, agar subdomain baru tidak menghindari jeda dan blokir.
///
/// Tanpa daftar akhiran publik, domain bersama seperti `github.io` ikut
/// tergabung; akibatnya hanya dialog yang lebih jarang, bukan izin yang meluas.
String siteOf(String origin) {
  final host = Uri.parse(origin).host;
  final labels = host.split('.');
  final isAddress = host.contains(':') || int.tryParse(labels.last) != null;
  if (labels.length < 2 || isAddress || host.endsWith('.localhost')) {
    return origin;
  }
  final shortSuffix =
      labels.last.length == 2 && labels[labels.length - 2].length <= 3;
  final keep = shortSuffix ? 3 : 2;
  return labels.skip(labels.length > keep ? labels.length - keep : 0).join('.');
}

/// Meminta keputusan ke pengguna. [cancelled] selesai bila situs sudah putus.
typedef ApprovalPrompt = Future<Decision> Function(
  ApprovalRequest request,
  Future<void> cancelled,
);

/// Izin yang diingat, terikat ke pasangan situs dan sertifikat.
class SitePermission {
  const SitePermission({
    required this.origin,
    required this.fingerprint,
    required this.subject,
    required this.allowed,
    required this.since,
  });

  final String origin;

  /// [anyCertificate] memblokir situs apa pun sertifikatnya.
  final String fingerprint;
  final String subject;
  final bool allowed;
  final DateTime since;

  static const anyCertificate = '*';

  Map<String, Object?> toJson() => {
    'origin': origin,
    'fingerprint': fingerprint,
    'subject': subject,
    'allowed': allowed,
    'since': since.toUtc().toIso8601String(),
  };

  static SitePermission? tryParse(Object? json) => switch (json) {
    {
      'origin': final String origin,
      'fingerprint': final String fingerprint,
      'subject': final String subject,
      'allowed': final bool allowed,
      'since': final String since,
    } =>
      SitePermission(
        origin: origin,
        fingerprint: fingerprint,
        subject: subject,
        allowed: allowed,
        since: DateTime.tryParse(since) ?? DateTime.now(),
      ),
    _ => null,
  };
}

/// Memutuskan apakah pasangan situs + sertifikat boleh memakai printer.
class AccessController {
  AccessController({
    required this.trustStore,
    required JsonStore store,
    required this.prompt,
    required this.trustedOnly,
    DateTime Function()? clock,
    this.denyCooldown = const Duration(seconds: 30),
    this.refusalWindow = const Duration(minutes: 10),
    this.maxRefusals = 3,
  }) : _store = store,
       _now = clock ?? DateTime.now {
    final saved = _store.readSync()['sites'];
    if (saved is List) {
      _permissions.addAll(saved.map(SitePermission.tryParse).nonNulls);
    }
  }

  final TrustStore trustStore;
  final ApprovalPrompt prompt;
  final bool Function() trustedOnly;
  final Duration denyCooldown;

  /// Setelah [maxRefusals] penolakan dalam [refusalWindow], situs dengan
  /// sertifikat tak dikenal ditolak tanpa dialog.
  final Duration refusalWindow;
  final int maxRefusals;
  final JsonStore _store;
  final DateTime Function() _now;

  final List<SitePermission> _permissions = [];
  final Map<String, DateTime> _deniedAt = {};
  final List<DateTime> _refusals = [];
  final Map<String, _PendingPrompt> _pending = {};

  List<SitePermission> get permissions => List.unmodifiable(_permissions);

  /// Selesai normal bila diizinkan, melempar [BridgeException] bila tidak.
  Future<void> authorize(
    BridgeCertificate certificate,
    String origin,
    Future<void> cancelled,
  ) async {
    final now = _now();
    if (!certificate.isValidAt(now)) {
      throw const BridgeException(
        ErrorCode.certificateInvalid,
        'Sertifikat sudah kedaluwarsa atau belum berlaku.',
        fatal: true,
      );
    }
    final trusted = trustStore.isTrusted(certificate, now);
    if (!trusted && trustedOnly()) {
      throw const BridgeException(
        ErrorCode.certificateUntrusted,
        'Sertifikat tidak terdaftar di aplikasi ini.',
        fatal: true,
      );
    }
    final saved = _find(origin, certificate.fingerprint);
    final request = ApprovalRequest(
      origin: origin,
      certificate: certificate,
      trusted: trusted,
    );
    if (saved != null && !saved.allowed) throw _denied;
    if (saved != null && request.canRemember) return;
    if (!trusted && _siteBlocked(origin)) throw _denied;

    // Satu situs tidak bisa membanjiri pengguna dengan dialog berulang.
    final site = siteOf(origin);
    final deniedAt = _deniedAt[site];
    if (deniedAt != null && now.difference(deniedAt) < denyCooldown) {
      throw _denied;
    }
    if (!trusted) _requireCalm(now);

    final key = '$origin ${certificate.fingerprint}';
    if (!trusted &&
        _pending.values.any((p) => p.site == site && p.key != key)) {
      throw _denied;
    }
    final pending = _pending.putIfAbsent(key, () {
      final entry = _PendingPrompt(key, site, trusted: trusted);
      entry.decision = prompt(request, entry.abandoned.future)
          .then((decision) => _apply(request, decision))
          .whenComplete(() {
            _pending.remove(key);
          });
      return entry;
    });
    pending.join(cancelled);

    if (!await pending.decision) throw _denied;
  }

  /// Melempar bila sesi yang sudah berjalan tidak lagi memenuhi aturan.
  void requireStillAccepted(BridgeCertificate certificate) {
    if (trustedOnly() && !trustStore.isTrusted(certificate, _now())) {
      throw const BridgeException(
        ErrorCode.certificateUntrusted,
        'Sertifikat tidak terdaftar di aplikasi ini.',
        fatal: true,
      );
    }
  }

  bool _siteBlocked(String origin) {
    final site = siteOf(origin);
    return _permissions.any(
      (p) =>
          p.fingerprint == SitePermission.anyCertificate &&
          siteOf(p.origin) == site,
    );
  }

  /// Menahan banjir dialog dari banyak domain sekaligus.
  void _requireCalm(DateTime now) {
    _refusals.removeWhere((t) => now.difference(t) > refusalWindow);
    final waiting = _pending.values.where((p) => !p.trusted).length;
    if (_refusals.length + waiting >= maxRefusals) throw _denied;
  }

  Future<bool> _apply(ApprovalRequest request, Decision decision) async {
    switch (decision) {
      case Decision.allowOnce:
        _refusals.clear();
        return true;
      case Decision.allowAlways:
        // UI tidak menawarkan ini bila !canRemember; jaga juga di sini.
        _refusals.clear();
        if (request.canRemember) await _remember(request, allowed: true);
        return true;
      case Decision.deny:
        _deniedAt[siteOf(request.origin)] = _now();
        if (!request.trusted) _refusals.add(_now());
        return false;
      case Decision.block:
        if (!request.trusted) _refusals.add(_now());
        await _remember(request, allowed: false);
        return false;
    }
  }

  Future<void> _remember(ApprovalRequest request, {required bool allowed}) {
    // Situs tak dikenal bisa membuat sertifikat baru kapan saja, jadi blokir
    // berlaku untuk seluruh sertifikat dari situs itu.
    final fingerprint = !allowed && !request.trusted
        ? SitePermission.anyCertificate
        : request.certificate.fingerprint;
    _permissions.removeWhere(
      (p) => p.origin == request.origin && p.fingerprint == fingerprint,
    );
    _permissions.add(
      SitePermission(
        origin: request.origin,
        fingerprint: fingerprint,
        subject: request.certificate.subject,
        allowed: allowed,
        since: _now(),
      ),
    );
    return _save();
  }

  Future<void> forget(SitePermission permission) {
    _permissions.remove(permission);
    return _save();
  }

  SitePermission? _find(String origin, String fingerprint) {
    final matches = _permissions.where(
      (p) =>
          p.origin == origin &&
          (p.fingerprint == fingerprint ||
              p.fingerprint == SitePermission.anyCertificate),
    );
    // Blokir selalu menang atas izin.
    return matches.where((p) => !p.allowed).firstOrNull ?? matches.firstOrNull;
  }

  Future<void> _save() => _store.write({
    'sites': [for (final p in _permissions) p.toJson()],
  });

  static const _denied = BridgeException(
    ErrorCode.denied,
    'Pengguna tidak mengizinkan situs ini mencetak.',
    fatal: true,
  );
}

/// Satu dialog untuk beberapa tab; dibatalkan hanya bila semua tab putus.
class _PendingPrompt {
  _PendingPrompt(this.key, this.site, {required this.trusted});

  final String key;
  final String site;
  final bool trusted;
  late final Future<bool> decision;
  final abandoned = Completer<void>();
  int _waiting = 0;

  void join(Future<void> cancelled) {
    _waiting++;
    cancelled.whenComplete(() {
      if (--_waiting == 0 && !abandoned.isCompleted) abandoned.complete();
    });
  }
}
