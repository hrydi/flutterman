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

  /// Bila false, izin permanen tidak boleh ditawarkan.
  final bool trusted;

  bool get insecureOrigin {
    final uri = Uri.parse(origin);
    return uri.scheme == 'http' &&
        !const {'localhost', '127.0.0.1', '[::1]', '::1'}.contains(uri.host);
  }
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
  final JsonStore _store;
  final DateTime Function() _now;

  final List<SitePermission> _permissions = [];
  final Map<String, DateTime> _deniedAt = {};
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
    if (saved != null && !saved.allowed) throw _denied;
    if (saved != null && trusted) return;

    // Satu situs tidak bisa membanjiri pengguna dengan dialog berulang.
    final deniedAt = _deniedAt[origin];
    if (deniedAt != null && now.difference(deniedAt) < denyCooldown) {
      throw _denied;
    }

    final key = '$origin ${certificate.fingerprint}';
    final pending = _pending.putIfAbsent(key, () {
      final request = ApprovalRequest(
        origin: origin,
        certificate: certificate,
        trusted: trusted,
      );
      final entry = _PendingPrompt();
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

  Future<bool> _apply(ApprovalRequest request, Decision decision) async {
    switch (decision) {
      case Decision.allowOnce:
        return true;
      case Decision.allowAlways:
        // UI tidak menawarkan ini untuk sertifikat tak dikenal; jaga juga di sini.
        if (request.trusted) await _remember(request, allowed: true);
        return true;
      case Decision.deny:
        _deniedAt[request.origin] = _now();
        return false;
      case Decision.block:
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
