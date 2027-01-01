import '../json_store.dart';
import '../protocol.dart';
import 'certificate.dart';

/// Sertifikat yang dipercaya pengguna/admin: sertifikat situs (pin) atau CA.
class TrustStore {
  TrustStore(this._store) {
    final saved = _store.readSync()['certificates'];
    if (saved is! List) return;
    for (final pem in saved.whereType<String>()) {
      try {
        final certificate = BridgeCertificate.parse(pem);
        _anchors[certificate.fingerprint] = certificate;
      } on BridgeException {
        // Entri rusak diabaikan: gagal ke arah aman (tidak dipercaya).
      }
    }
  }

  final JsonStore _store;
  final Map<String, BridgeCertificate> _anchors = {};

  List<BridgeCertificate> get anchors => List.unmodifiable(_anchors.values);

  /// Rantai dibatasi satu tingkat: pin langsung, atau diterbitkan CA terdaftar.
  bool isTrusted(BridgeCertificate certificate, DateTime now) {
    if (!certificate.isValidAt(now)) return false;
    if (_anchors.containsKey(certificate.fingerprint)) return true;
    return _anchors.values.any(
      (ca) => ca.isValidAt(now) && certificate.isIssuedBy(ca),
    );
  }

  Future<void> add(BridgeCertificate certificate) {
    _anchors[certificate.fingerprint] = certificate;
    return _save();
  }

  Future<void> remove(String fingerprint) {
    _anchors.remove(fingerprint);
    return _save();
  }

  Future<void> _save() => _store.write({
    'certificates': [for (final c in _anchors.values) c.pem],
  });
}
