import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;

import '../audit_log.dart';
import '../printing/print_service.dart';
import '../security/access_controller.dart';
import '../settings.dart';
import 'guarded_socket.dart';
import 'session.dart';

class BridgeServerException implements Exception {
  const BridgeServerException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Server WebSocket yang hanya mendengarkan di loopback (127.0.0.1).
class BridgeServer {
  BridgeServer({
    required this.access,
    required this.printService,
    required this.audit,
    required this.rejected,
    required this.onChanged,
    this.limits = const SessionLimits(),
    this.clock,
  });

  static const _maxConnections = 64;
  static const _maxConnectionsPerOrigin = 16;

  final AccessController access;
  final PrintService printService;
  final AuditLog audit;

  /// Kejadian dari situs yang belum diizinkan. Dipisah supaya situs asing tidak
  /// bisa menggusur catatan penting di [audit].
  final AuditLog rejected;
  final void Function() onChanged;
  final SessionLimits limits;
  final DateTime Function()? clock;

  final List<BridgeSession> _sessions = [];
  HttpServer? _plain;
  HttpServer? _secure;
  Set<String> _allowedHosts = const {};
  String? _tlsHost;

  /// Kegagalan WSS tidak mematikan WS, tetapi perlu ditampilkan.
  String? tlsError;

  bool get running => _plain != null;
  int? get port => _plain?.port;
  String? get url => running ? 'ws://127.0.0.1:${_plain!.port}' : null;
  String? get secureUrl =>
      _secure == null ? null : 'wss://$_tlsHost:${_secure!.port}';
  List<BridgeSession> get sessions =>
      List.unmodifiable(_sessions.where((s) => s.authenticated));

  Future<void> start(Settings settings) async {
    if (running) return;
    tlsError = null;
    _tlsHost = settings.tlsHost.trim().isEmpty
        ? 'localhost'
        : settings.tlsHost.trim().toLowerCase();
    _allowedHosts = {'127.0.0.1', 'localhost', _tlsHost!};
    _plain = await _bindFirst(settings.ports);
    _serve(_plain!);

    if (settings.tlsEnabled) {
      try {
        final context = SecurityContext()
          ..useCertificateChain(settings.tlsCertificatePath)
          ..usePrivateKey(settings.tlsKeyPath);
        _secure = await HttpServer.bindSecure(
          InternetAddress.loopbackIPv4,
          settings.tlsPort,
          context,
        );
        _serve(_secure!);
      } on IOException catch (error) {
        tlsError = 'WSS tidak aktif: $error';
      }
    }
    audit.record('server.started', {'url': url, 'secureUrl': secureUrl});
    onChanged();
  }

  Future<void> stop() async {
    if (!running) return;
    final servers = [_plain, _secure].nonNulls.toList();
    _plain = null;
    _secure = null;
    await closeSessions((_) => true, reason: 'Layanan dihentikan');
    await Future.wait(servers.map((s) => s.close(force: true)));
    audit.record('server.stopped');
    onChanged();
  }

  /// Dipakai saat izin atau kepercayaan dicabut.
  Future<void> closeSessions(
    bool Function(BridgeSession session) test, {
    String reason = 'Izin dicabut',
  }) async {
    for (final session in _sessions.where(test).toList()) {
      // Jangan menunggu closing handshake dari klien yang mungkin macet.
      unawaited(session.close(WebSocketStatus.policyViolation, reason));
    }
  }

  Future<HttpServer> _bindFirst(List<int> ports) async {
    for (final port in ports) {
      try {
        return await HttpServer.bind(InternetAddress.loopbackIPv4, port);
      } on SocketException {
        continue;
      }
    }
    throw BridgeServerException(
      'Semua port sedang dipakai: ${ports.join(', ')}.',
    );
  }

  void _serve(HttpServer server) {
    server
      ..autoCompress = false
      ..idleTimeout = const Duration(seconds: 10)
      ..listen((request) async {
        try {
          await _accept(request);
        } catch (error) {
          rejected.record('connection.failed', {'detail': '$error'});
        }
      });
  }

  Future<void> _accept(HttpRequest request) async {
    final origin = _parseOrigin(request.headers['origin']);
    final host = request.headers.host?.toLowerCase();
    final int status;
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      status = HttpStatus.upgradeRequired;
    } else if (host == null || !_allowedHosts.contains(host)) {
      // Menolak DNS rebinding: domain penyerang yang diarahkan ke 127.0.0.1.
      status = HttpStatus.forbidden;
    } else if (origin == null) {
      status = HttpStatus.forbidden;
    } else if (_sessions.length >= _maxConnections ||
        _sessions.where((s) => s.origin == origin).length >=
            _maxConnectionsPerOrigin) {
      status = HttpStatus.tooManyRequests;
    } else {
      final guard = SocketGuard(
        maxAuthBytes: limits.maxAuthBytes,
        maxMessageBytes: limits.maxMessageBytes,
      );
      _open(await _upgrade(request, guard), origin, guard);
      return;
    }
    request.response.statusCode = status;
    await request.response.close();
  }

  /// Handshake ditulis sendiri agar [guard] bisa disisipkan di bawah WebSocket.
  Future<WebSocket> _upgrade(HttpRequest request, SocketGuard guard) async {
    const magic = '258EAFA5-E914-47DA-95CA-C5AB0DC85B11';
    final key = request.headers.value('sec-websocket-key')!;
    final accept = base64.encode(
      crypto.sha1.convert(ascii.encode('$key$magic')).bytes,
    );
    final response = request.response
      ..statusCode = HttpStatus.switchingProtocols
      ..contentLength = 0;
    response.headers
      ..set(HttpHeaders.connectionHeader, 'Upgrade')
      ..set(HttpHeaders.upgradeHeader, 'websocket')
      ..set('sec-websocket-accept', accept);
    final socket = await response.detachSocket();
    return WebSocket.fromUpgradedSocket(
      GuardedSocket(socket, guard),
      serverSide: true,
      // Tanpa kompresi: mencegah bom dekompresi.
      compression: CompressionOptions.compressionOff,
    );
  }

  void _open(WebSocket socket, String origin, SocketGuard guard) {
    final session = BridgeSession(
      socket: socket,
      guard: guard,
      origin: origin,
      access: access,
      printService: printService,
      audit: audit,
      rejected: rejected,
      limits: limits,
      onChanged: onChanged,
      clock: clock,
    );
    _sessions.add(session);
    session.closed.then((_) {
      _sessions.remove(session);
      onChanged();
    });
    session.start();
  }

  /// Hanya situs http(s) dengan tepat satu header Origin. "null" (iframe
  /// sandbox, file://) ditolak karena tidak mengenali siapa pun.
  static String? _parseOrigin(List<String>? values) {
    if (values == null || values.length != 1) return null;
    final uri = Uri.tryParse(values.single);
    if (uri == null || uri.host.isEmpty) return null;
    if (uri.scheme != 'https' && uri.scheme != 'http') return null;
    if (values.single.length > 300) return null;
    return uri.origin.toLowerCase();
  }
}
