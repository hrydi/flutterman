import 'dart:convert';

/// Konstanta dan tipe kesalahan protokol Flutterman v1.
/// Spesifikasi lengkap: docs/PROTOCOL.md.
abstract final class Protocol {
  static const version = 1;
  static const appName = 'Flutterman';
  static const appVersion = '1.0.1';

  static const defaultPorts = [28181, 28282, 28383];

  /// Awalan pemisah domain: tanda tangan untuk AUTH tidak bisa dipakai ulang
  /// sebagai CALL, dan sebaliknya.
  static const signaturePrefix = 'FLUTTERMAN-V1';

  static String authMessage(String payload) =>
      '$signaturePrefix\nAUTH\n$payload';

  static String callMessage(String payload) =>
      '$signaturePrefix\nCALL\n$payload';
}

/// Kode yang dikirim ke klien. Jangan mengubah nama yang sudah dirilis.
enum ErrorCode {
  badRequest('BAD_REQUEST'),
  authRequired('AUTH_REQUIRED'),
  certificateInvalid('CERTIFICATE_INVALID'),
  certificateUntrusted('CERTIFICATE_UNTRUSTED'),
  signatureInvalid('SIGNATURE_INVALID'),
  replay('REPLAY_DETECTED'),
  expired('MESSAGE_EXPIRED'),
  digestMismatch('DIGEST_MISMATCH'),
  denied('ACCESS_DENIED'),
  tooLarge('PAYLOAD_TOO_LARGE'),
  busy('BUSY'),
  unknownCall('UNKNOWN_CALL'),
  printerNotFound('PRINTER_NOT_FOUND'),
  printFailed('PRINT_FAILED'),
  internal('INTERNAL_ERROR');

  const ErrorCode(this.wire);
  final String wire;
}

class BridgeException implements Exception {
  const BridgeException(this.code, this.message, {this.fatal = false});

  final ErrorCode code;
  final String message;

  /// Bila true, koneksi ditutup setelah kesalahan dikirim.
  final bool fatal;

  @override
  String toString() => '${code.wire}: $message';
}

/// Pembaca JSON ketat untuk data dari klien.
extension type JsonMap(Map<String, Object?> _map) {
  static JsonMap decode(String source) {
    try {
      final value = jsonDecode(source);
      if (value is Map<String, Object?>) return JsonMap(value);
    } on FormatException {
      // Ditangani di bawah.
    }
    throw const BridgeException(
      ErrorCode.badRequest,
      'Pesan harus berupa objek JSON.',
      fatal: true,
    );
  }

  Object? operator [](String key) => _map[key];

  T require<T>(String key) {
    final value = _map[key];
    if (value is T) return value;
    throw BridgeException(
      ErrorCode.badRequest,
      'Kolom "$key" tidak ada atau tipenya salah.',
    );
  }

  T? optional<T>(String key) => _map[key] == null ? null : require<T>(key);

  JsonMap? object(String key) {
    final value = optional<Map<String, Object?>>(key);
    return value == null ? null : JsonMap(value);
  }
}
