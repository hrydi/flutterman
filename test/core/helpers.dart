import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutterman/core/printing/print_models.dart';
import 'package:flutterman/core/printing/printer_backend.dart';
import 'package:flutterman/core/protocol.dart';
import 'package:flutterman/core/security/certificate.dart';

/// Pasangan kunci + sertifikat untuk tes, dibuat saat tes berjalan.
class TestIdentity {
  TestIdentity._(this.key, this.publicKey, this.pem);

  factory TestIdentity.selfSigned(String name, {bool ca = false}) =>
      TestIdentity._create(name, ca: ca);

  factory TestIdentity.issuedBy(TestIdentity issuer, String issuerName) =>
      TestIdentity._create('Situs', issuer: issuer, issuerName: issuerName);

  factory TestIdentity._create(
    String name, {
    bool ca = false,
    TestIdentity? issuer,
    String? issuerName,
    int keySize = 2048,
  }) {
    final pair = CryptoUtils.generateRSAKeyPair(keySize: keySize);
    final key = pair.privateKey as RSAPrivateKey;
    final public = pair.publicKey as RSAPublicKey;
    final csr = X509Utils.generateRsaCsrPem({'CN': name}, key, public);
    return TestIdentity._(
      key,
      public,
      X509Utils.generateSelfSignedCertificate(
        issuer?.key ?? key,
        csr,
        30,
        cA: ca ? true : null,
        issuer: issuerName == null ? null : {'CN': issuerName},
      ),
    );
  }

  factory TestIdentity.weak() => TestIdentity._create('Lemah', keySize: 1024);

  final RSAPrivateKey key;
  final RSAPublicKey publicKey;
  final String pem;

  BridgeCertificate get certificate => BridgeCertificate.parse(pem);

  String sign(String message) => base64.encode(
    CryptoUtils.rsaSign(key, Uint8List.fromList(utf8.encode(message))),
  );
}

class FakeBackend implements PrinterBackend {
  final raw = <(String, String)>[];
  final pdf = <(String, int, PaperSize?)>[];
  String? failure;
  String? failureDetail;

  @override
  Future<List<PrinterInfo>> listPrinters() async => const [
    PrinterInfo(name: 'Kasir', isDefault: true, state: PrinterState.ready),
    PrinterInfo(name: 'Label', state: PrinterState.ready),
  ];

  @override
  Future<void> printRaw(String printer, Uint8List data, String jobName) async {
    if (failure case final message?) {
      throw PrinterException(message, detail: failureDetail);
    }
    raw.add((printer, utf8.decode(data)));
  }

  @override
  Future<void> printPdf(
    String printer,
    Uint8List data,
    String jobName, {
    required int copies,
    PaperSize? paper,
  }) async => pdf.add((printer, copies, paper));
}

typedef Json = Map<String, Object?>;

/// Klien tingkat rendah yang sengaja bisa mengirim pesan salah.
class TestClient {
  TestClient._(this.socket, this.origin) {
    _messages = StreamIterator(socket);
  }

  static Future<TestClient> open(
    String url, {
    String origin = 'https://toko.test',
  }) async {
    final client = TestClient._(
      await WebSocket.connect(url, headers: {'origin': origin}),
      origin,
    );
    client.hello = (await client.next())!;
    return client;
  }

  final WebSocket socket;
  final String origin;
  late final Json hello;
  late final StreamIterator<Object?> _messages;
  int _sequence = 0;

  /// Null bila koneksi sudah ditutup server.
  Future<Json?> next() async {
    final more = await _messages.moveNext().timeout(const Duration(seconds: 5));
    return more ? jsonDecode(_messages.current! as String) as Json : null;
  }

  Json binding() => {
    'sessionId': hello['sessionId'],
    'nonce': hello['nonce'],
    'timestamp': DateTime.now().millisecondsSinceEpoch,
  };

  Future<Json?> auth(
    TestIdentity identity, {
    Json override = const {},
    TestIdentity? signer,
  }) {
    final payload = jsonEncode({...binding(), 'origin': origin, ...override});
    socket.add(
      jsonEncode({
        'type': 'auth',
        'certificate': identity.pem,
        'payload': payload,
        'signature': (signer ?? identity).sign(Protocol.authMessage(payload)),
      }),
    );
    return next();
  }

  String callFrame(
    TestIdentity identity,
    String call, {
    Json params = const {},
    List<String> data = const [],
    Json override = const {},
  }) {
    final bytes = data.map(utf8.encode).toList();
    final payload = jsonEncode({
      ...binding(),
      'seq': ++_sequence,
      'call': call,
      'params': params,
      'attachments': [
        for (final b in bytes) crypto.sha256.convert(b).toString(),
      ],
      ...override,
    });
    return jsonEncode({
      'type': 'call',
      'id': 'c$_sequence',
      'payload': payload,
      'signature': identity.sign(Protocol.callMessage(payload)),
      'attachments': [for (final b in bytes) base64.encode(b)],
    });
  }

  Future<Json?> call(
    TestIdentity identity,
    String name, {
    Json params = const {},
    List<String> data = const [],
    Json override = const {},
  }) {
    socket.add(
      callFrame(identity, name, params: params, data: data, override: override),
    );
    return next();
  }
}
