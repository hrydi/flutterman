import 'dart:convert';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart' as crypto;

import '../protocol.dart';

/// Sertifikat X.509 RSA yang sudah diperiksa formatnya.
class BridgeCertificate {
  BridgeCertificate._({
    required this.pem,
    required this.fingerprint,
    required this.subject,
    required this.issuer,
    required this.notBefore,
    required this.notAfter,
    required this.isCa,
    required String signatureAlgorithm,
    required Map<String, String?> subjectDn,
    required Map<String, String?> issuerDn,
    required RSAPublicKey publicKey,
  }) : _signatureAlgorithm = signatureAlgorithm,
       _subjectDn = subjectDn,
       _issuerDn = issuerDn,
       _publicKey = publicKey;

  static const _maxPemLength = 16 * 1024;
  static final _pemPattern = RegExp(
    r'^\s*-----BEGIN CERTIFICATE-----([A-Za-z0-9+/=\s]+)-----END CERTIFICATE-----\s*$',
  );

  /// Mengurai tepat satu sertifikat PEM.
  factory BridgeCertificate.parse(String source) {
    if (source.length > _maxPemLength) {
      throw _invalid('Sertifikat terlalu besar.');
    }
    final match = _pemPattern.firstMatch(source);
    if (match == null) {
      throw _invalid('Isi harus tepat satu sertifikat berformat PEM.');
    }
    try {
      final der = base64.decode(match[1]!.replaceAll(RegExp(r'\s'), ''));
      // PEM dinormalkan agar sidik jari dan kunci pasti dari byte yang sama.
      final pem = X509Utils.formatKeyString(
        base64.encode(der),
        X509Utils.BEGIN_CERT,
        X509Utils.END_CERT,
      );
      final tbs = X509Utils.x509CertificateFromPem(pem).tbsCertificate!;
      final keyInfo = tbs.subjectPublicKeyInfo;
      if (!(keyInfo.algorithmReadableName ?? '').contains('rsaEncryption')) {
        throw _invalid('Hanya kunci RSA yang didukung.');
      }
      final key = CryptoUtils.rsaPublicKeyFromDERBytes(_hex(keyInfo.bytes!));
      final bits = key.modulus!.bitLength;
      if (bits < 2048 || bits > 8192) {
        throw _invalid('Kunci RSA harus 2048 sampai 8192 bit.');
      }
      final exponent = key.exponent!;
      // Eksponen kecil rawan dipalsukan; yang raksasa membuat verifikasi makan
      // waktu lebih dari sedetik dan bisa dipakai membuat aplikasi macet.
      if (exponent < BigInt.from(65537) ||
          exponent.bitLength > 32 ||
          exponent.isEven) {
        throw _invalid('Eksponen kunci RSA tidak aman.');
      }
      return BridgeCertificate._(
        pem: pem,
        fingerprint: crypto.sha256.convert(der).toString(),
        subject: _displayName(tbs.subject),
        issuer: _displayName(tbs.issuer),
        notBefore: tbs.validity.notBefore,
        notAfter: tbs.validity.notAfter,
        isCa: tbs.extensions?.cA ?? false,
        signatureAlgorithm: tbs.signatureAlgorithmReadableName ?? '',
        subjectDn: tbs.subject,
        issuerDn: tbs.issuer,
        publicKey: key,
      );
    } on BridgeException {
      rethrow;
    } catch (_) {
      // Pustaka ASN.1 melempar beragam tipe (termasuk Error) untuk DER rusak.
      throw _invalid('Sertifikat tidak bisa dibaca.');
    }
  }

  final String pem;

  /// SHA-256 dari DER, heksadesimal huruf kecil.
  final String fingerprint;
  final String subject;
  final String issuer;
  final DateTime notBefore;
  final DateTime notAfter;
  final bool isCa;
  final String _signatureAlgorithm;
  final Map<String, String?> _subjectDn;
  final Map<String, String?> _issuerDn;
  final RSAPublicKey _publicKey;

  bool isValidAt(DateTime time) =>
      !time.isBefore(notBefore) && !time.isAfter(notAfter);

  /// RSASSA-PKCS1-v1_5 dengan SHA-256 atas byte UTF-8 [message].
  bool verify(String message, String signatureBase64) {
    try {
      return CryptoUtils.rsaVerify(
        _publicKey,
        Uint8List.fromList(utf8.encode(message)),
        base64.decode(signatureBase64),
        algorithm: 'SHA-256/RSA',
      );
    } catch (_) {
      // Tanda tangan cacat format diperlakukan sama dengan tidak sah.
      return false;
    }
  }

  /// Apakah sertifikat ini diterbitkan langsung oleh [authority].
  bool isIssuedBy(BridgeCertificate authority) {
    const accepted = {
      'sha256WithRSAEncryption',
      'sha384WithRSAEncryption',
      'sha512WithRSAEncryption',
    };
    if (!authority.isCa || !accepted.contains(_signatureAlgorithm)) {
      return false;
    }
    if (!_sameName(_issuerDn, authority._subjectDn)) return false;
    try {
      return X509Utils.checkX509Signature(pem, parent: authority.pem);
    } catch (_) {
      return false;
    }
  }

  static bool _sameName(Map<String, String?> a, Map<String, String?> b) =>
      a.length == b.length && a.keys.every((key) => a[key] == b[key]);

  static String _displayName(Map<String, String?> dn) {
    final name =
        dn['2.5.4.3'] ?? dn['2.5.4.10'] ?? dn.values.nonNulls.firstOrNull;
    return sanitizeText(name ?? '(tanpa nama)');
  }

  static Uint8List _hex(String value) => Uint8List.fromList([
    for (var i = 0; i < value.length; i += 2)
      int.parse(value.substring(i, i + 2), radix: 16),
  ]);

  static BridgeException _invalid(String message) =>
      BridgeException(ErrorCode.certificateInvalid, message, fatal: true);
}

/// Buang karakter kontrol dan pengubah arah teks agar nama dari luar tidak bisa
/// memalsukan tampilan dialog izin, lalu batasi panjangnya.
String sanitizeText(String value, {int maxLength = 128}) {
  final clean = value
      .replaceAll(
        RegExp(
          '[\\x00-\\x1f\\x7f-\\x9f\\u200b-\\u200f\\u2028-\\u202e'
          '\\u2060-\\u2069\\ufeff]',
        ),
        ' ',
      )
      .trim();
  if (clean.runes.length <= maxLength) return clean;
  return String.fromCharCodes(clean.runes.take(maxLength));
}
