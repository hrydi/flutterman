import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import '../audit_log.dart';
import '../printing/print_models.dart';
import '../printing/print_service.dart';
import '../protocol.dart';
import '../security/access_controller.dart';
import '../security/certificate.dart';
import 'guarded_socket.dart';

class SessionLimits {
  const SessionLimits({
    this.authTimeout = const Duration(seconds: 30),
    this.clockSkew = const Duration(seconds: 60),
    this.maxAuthBytes = 64 * 1024,
    this.maxQueuedBytes = 96 * 1024 * 1024,
    this.maxMessageBytes = 48 * 1024 * 1024,
    this.maxPendingCalls = 16,
    this.maxAttachments = 50,
  });

  final Duration authTimeout;
  final Duration clockSkew;

  /// Seluruh byte yang boleh dikirim sebelum pengguna memberi izin.
  final int maxAuthBytes;

  /// Pesan yang sudah diterima tetapi belum diverifikasi.
  final int maxQueuedBytes;
  final int maxMessageBytes;
  final int maxPendingCalls;
  final int maxAttachments;
}

/// Satu koneksi WebSocket: hello -> auth -> call bertanda tangan.
class BridgeSession {
  BridgeSession({
    required this.socket,
    required this.guard,
    required this.origin,
    required this.access,
    required this.printService,
    required this.audit,
    required this.rejected,
    required this.limits,
    required this.onChanged,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now,
       id = _randomHex(16),
       _nonce = _randomHex(32);

  final WebSocket socket;
  final SocketGuard guard;
  final String origin;
  final AccessController access;
  final PrintService printService;
  final AuditLog audit;
  final AuditLog rejected;
  final SessionLimits limits;
  final void Function() onChanged;
  final DateTime Function() _now;

  final String id;
  final String _nonce;
  final _closed = Completer<void>();

  BridgeCertificate? _certificate;
  bool _authStarted = false;
  int _lastSequence = 0;
  int _pendingCalls = 0;
  int _queuedBytes = 0;
  Timer? _authTimer;
  Future<void> _queue = Future.value();

  /// Terisi hanya setelah sertifikat, tanda tangan, dan izin lolos.
  BridgeCertificate? get certificate => _certificate;
  bool get authenticated => _certificate != null;
  Future<void> get closed => _closed.future;

  void start() {
    socket.pingInterval = const Duration(seconds: 20);
    _authTimer = Timer(limits.authTimeout, () {
      close(WebSocketStatus.policyViolation, 'Batas waktu autentikasi');
    });
    guard.onExceeded = _onTooLarge;
    socket.listen(
      _onMessage,
      onError: (_) => _onDone(),
      onDone: _onDone,
      cancelOnError: true,
    );
    _send({
      'type': 'hello',
      'app': Protocol.appName,
      'version': Protocol.appVersion,
      'protocol': Protocol.version,
      'sessionId': id,
      'nonce': _nonce,
    });
  }

  Future<void> close(int code, String reason) => socket.close(code, reason);

  void _onDone() {
    _authTimer?.cancel();
    if (!_closed.isCompleted) _closed.complete();
  }

  void _onMessage(Object? raw) {
    final size = raw is String ? raw.length : 0;
    _queuedBytes += size;
    if (_queuedBytes > limits.maxQueuedBytes) {
      _onTooLarge();
      return;
    }
    // Antrean menjaga urutan verifikasi; proses cetak berjalan di luar antrean.
    _queue = _queue
        .then((_) => _handle(raw))
        .whenComplete(() => _queuedBytes -= size);
  }

  void _onTooLarge() {
    unawaited(
      _fail(
        null,
        const BridgeException(
          ErrorCode.tooLarge,
          'Pesan melebihi batas ukuran.',
          fatal: true,
        ),
      ),
    );
  }

  Future<void> _handle(Object? raw) async {
    if (_closed.isCompleted || socket.readyState != WebSocket.open) return;
    Object? callId;
    try {
      if (raw is! String) {
        throw const BridgeException(
          ErrorCode.badRequest,
          'Hanya pesan teks yang didukung.',
          fatal: true,
        );
      }
      final message = JsonMap.decode(raw);
      final id = message['id'];
      if (id is String && id.length <= 64) callId = id;
      switch (message['type']) {
        case 'auth':
          await _authenticate(message);
        case 'call':
          final call = await _verifyCall(message);
          unawaited(_run(callId, call));
        default:
          throw const BridgeException(
            ErrorCode.badRequest,
            'Tipe pesan tidak dikenal.',
            fatal: true,
          );
      }
    } catch (error) {
      await _fail(callId, error);
    }
  }

  Future<void> _authenticate(JsonMap message) async {
    if (_authStarted) {
      throw const BridgeException(
        ErrorCode.badRequest,
        'Sesi ini sudah diautentikasi.',
        fatal: true,
      );
    }
    _authStarted = true;

    final certificate = BridgeCertificate.parse(
      message.require<String>('certificate'),
    );
    final payloadText = message.require<String>('payload');
    _requireSignature(
      certificate,
      Protocol.authMessage(payloadText),
      message.require<String>('signature'),
    );
    final payload = JsonMap.decode(payloadText);
    _requireSessionBinding(payload);
    if (payload.require<String>('origin').toLowerCase() != origin) {
      throw const BridgeException(
        ErrorCode.signatureInvalid,
        'Origin yang ditandatangani tidak cocok dengan situs ini.',
        fatal: true,
      );
    }

    // Kepemilikan kunci terbukti. Mulai sini waktu milik pengguna (dialog).
    _authTimer?.cancel();
    await access.authorize(certificate, origin, closed);
    if (_closed.isCompleted) return;

    _certificate = certificate;
    guard.authenticated = true;
    audit.record('session.authorized', _identity(certificate));
    _send({'type': 'ready', 'sessionId': id});
    onChanged();
  }

  Future<_VerifiedCall> _verifyCall(JsonMap message) async {
    final certificate = _certificate;
    if (certificate == null) {
      throw const BridgeException(
        ErrorCode.authRequired,
        'Selesaikan handshake lebih dulu.',
        fatal: true,
      );
    }
    if (!certificate.isValidAt(_now())) {
      throw const BridgeException(
        ErrorCode.certificateInvalid,
        'Sertifikat sudah kedaluwarsa.',
        fatal: true,
      );
    }
    // Mode ketat dan pencabutan kepercayaan berlaku juga untuk sesi berjalan.
    access.requireStillAccepted(certificate);
    final payloadText = message.require<String>('payload');
    _requireSignature(
      certificate,
      Protocol.callMessage(payloadText),
      message.require<String>('signature'),
    );
    final payload = JsonMap.decode(payloadText);
    _requireSessionBinding(payload);

    final sequence = payload.require<int>('seq');
    if (sequence <= _lastSequence) {
      throw const BridgeException(
        ErrorCode.replay,
        'Nomor urut pesan sudah pernah dipakai.',
        fatal: true,
      );
    }
    _lastSequence = sequence;

    final digests = payload.optional<List<Object?>>('attachments') ?? const [];
    final encoded = message.optional<List<Object?>>('attachments') ?? const [];
    if (digests.length != encoded.length ||
        digests.length > limits.maxAttachments ||
        digests.any((d) => d is! String) ||
        encoded.any((e) => e is! String)) {
      throw const BridgeException(
        ErrorCode.badRequest,
        'Daftar lampiran tidak sesuai.',
      );
    }
    final attachments = await _decodeAttachments(
      encoded.cast<String>(),
      digests.cast<String>(),
    );
    return _VerifiedCall(
      name: payload.require<String>('call'),
      params: payload.object('params') ?? JsonMap(const {}),
      attachments: attachments,
    );
  }

  Future<void> _run(Object? callId, _VerifiedCall call) async {
    if (_pendingCalls >= limits.maxPendingCalls) {
      await _fail(
        callId,
        const BridgeException(
          ErrorCode.busy,
          'Terlalu banyak permintaan yang belum selesai.',
        ),
      );
      return;
    }
    _pendingCalls++;
    try {
      final result = await _dispatch(call);
      _send({'type': 'result', 'id': callId, 'result': result});
    } catch (error) {
      await _fail(callId, error);
    } finally {
      _pendingCalls--;
    }
  }

  Future<Object?> _dispatch(_VerifiedCall call) async {
    switch (call.name) {
      case 'printers.list':
        final printers = await printService.listPrinters();
        return [for (final p in printers) p.toJson()];
      case 'print':
        final request = PrintRequest.parse(call.params, call.attachments);
        final job = await printService.submit(request, source: origin);
        return {'jobId': job.id, 'printer': job.printer, 'status': 'spooled'};
      default:
        throw BridgeException(
          ErrorCode.unknownCall,
          'Perintah "${sanitizeText(call.name, maxLength: 40)}" tidak dikenal.',
        );
    }
  }

  void _requireSignature(
    BridgeCertificate certificate,
    String message,
    String signature,
  ) {
    if (certificate.verify(message, signature)) return;
    throw const BridgeException(
      ErrorCode.signatureInvalid,
      'Tanda tangan digital tidak sah.',
      fatal: true,
    );
  }

  void _requireSessionBinding(JsonMap payload) {
    if (payload.require<String>('sessionId') != id ||
        payload.require<String>('nonce') != _nonce) {
      throw const BridgeException(
        ErrorCode.replay,
        'Pesan ditandatangani untuk sesi lain.',
        fatal: true,
      );
    }
    final sentAt = payload.require<int>('timestamp');
    final drift = (_now().millisecondsSinceEpoch - sentAt).abs();
    if (drift > limits.clockSkew.inMilliseconds) {
      throw const BridgeException(
        ErrorCode.expired,
        'Masa berlaku pesan sudah lewat.',
      );
    }
  }

  Future<void> _fail(Object? callId, Object error) async {
    final failure = error is BridgeException
        ? error
        : const BridgeException(
            ErrorCode.internal,
            'Terjadi kesalahan di aplikasi.',
          );
    (authenticated ? audit : rejected).record('session.error', {
      'origin': origin,
      'code': failure.code.wire,
      // Detail internal hanya untuk log lokal, tidak dikirim ke situs.
      if (error is! BridgeException) 'detail': '$error',
    });
    _send({
      'type': 'error',
      'id': callId,
      'code': failure.code.wire,
      'message': failure.message,
    });
    // Sebelum autentikasi selesai tidak ada kesempatan kedua di sesi ini.
    if (failure.fatal || !authenticated) {
      await close(WebSocketStatus.policyViolation, failure.code.wire);
    }
  }

  void _send(Map<String, Object?> message) {
    if (socket.readyState == WebSocket.open) socket.add(jsonEncode(message));
  }

  Map<String, Object?> _identity(BridgeCertificate certificate) => {
    'origin': origin,
    'subject': certificate.subject,
    'fingerprint': certificate.fingerprint,
  };

  static String _randomHex(int bytes) {
    final random = Random.secure();
    return [
      for (var i = 0; i < bytes; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }
}

class _VerifiedCall {
  const _VerifiedCall({
    required this.name,
    required this.params,
    required this.attachments,
  });

  final String name;
  final JsonMap params;
  final List<Uint8List> attachments;
}

/// Dekode dan cocokkan SHA-256. Data besar dikerjakan di isolate lain agar UI
/// tidak tersendat.
Future<List<Uint8List>> _decodeAttachments(
  List<String> encoded,
  List<String> digests,
) {
  final size = encoded.fold<int>(0, (sum, e) => sum + e.length);
  if (size < 256 * 1024) {
    return Future.sync(() => _decodeSync(encoded, digests));
  }
  return Isolate.run(() => _decodeSync(encoded, digests));
}

List<Uint8List> _decodeSync(List<String> encoded, List<String> digests) {
  final result = <Uint8List>[];
  for (var i = 0; i < encoded.length; i++) {
    final Uint8List bytes;
    try {
      bytes = base64.decode(encoded[i]);
    } on FormatException {
      throw const BridgeException(
        ErrorCode.badRequest,
        'Lampiran bukan base64 yang sah.',
      );
    }
    if (crypto.sha256.convert(bytes).toString() != digests[i]) {
      throw const BridgeException(
        ErrorCode.digestMismatch,
        'Isi lampiran tidak cocok dengan yang ditandatangani.',
        fatal: true,
      );
    }
    result.add(bytes);
  }
  return result;
}
