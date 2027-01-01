// Contoh backend web: menyajikan halaman dan menandatangani pesan.
// Jalankan: dart run example/server.dart   lalu buka http://localhost:8080
//
// Kunci privat hanya ada di server. Di aplikasi nyata, /api/sign WAJIB berada
// di belakang login dan memeriksa apakah pengguna boleh mencetak dokumen itu.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';

const origin = 'http://localhost:8080';

Future<void> main() async {
  final keys = Directory('example/keys');
  final certFile = File('${keys.path}/certificate.pem');
  final keyFile = File('${keys.path}/private-key.pem');
  if (!certFile.existsSync() || !keyFile.existsSync()) {
    stdout.writeln('Membuat sertifikat contoh...');
    keys.createSync(recursive: true);
    final pair = CryptoUtils.generateRSAKeyPair();
    final private = pair.privateKey as RSAPrivateKey;
    final csr = X509Utils.generateRsaCsrPem(
      const {'CN': 'Contoh Aplikasi Web', 'O': 'Contoh'},
      private,
      pair.publicKey as RSAPublicKey,
    );
    keyFile.writeAsStringSync(CryptoUtils.encodeRSAPrivateKeyToPem(private));
    certFile.writeAsStringSync(
      X509Utils.generateSelfSignedCertificate(private, csr, 365),
    );
  }
  final certificate = certFile.readAsStringSync();
  final privateKey = CryptoUtils.rsaPrivateKeyFromPem(
    keyFile.readAsStringSync(),
  );

  const files = {
    '/': ('example/public/index.html', 'text/html'),
    '/flutterman.js': ('web_sdk/flutterman.js', 'text/javascript'),
  };

  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 8080);
  stdout.writeln('Contoh web: $origin');
  await for (final request in server) {
    final response = request.response;
    final file = files[request.uri.path];
    if (request.method == 'GET' && file != null) {
      response.headers.set('content-type', '${file.$2}; charset=utf-8');
      response.write(File(file.$1).readAsStringSync());
    } else if (request.method == 'GET' &&
        request.uri.path == '/api/certificate') {
      response.write(certificate);
    } else if (request.method == 'POST' && request.uri.path == '/api/sign') {
      final message = await utf8.decodeStream(request);
      if (request.headers.value('origin') == origin && _maySign(message)) {
        response.write(
          base64.encode(
            CryptoUtils.rsaSign(
              privateKey,
              Uint8List.fromList(utf8.encode(message)),
            ),
          ),
        );
      } else {
        response.statusCode = HttpStatus.forbidden;
      }
    } else {
      response.statusCode = HttpStatus.notFound;
    }
    await response.close();
  }
}

/// Jangan pernah menandatangani teks sembarang: periksa isi pesan dulu.
bool _maySign(String message) {
  final parts = message.split('\n');
  if (parts.length != 3 || parts[0] != 'FLUTTERMAN-V1') return false;
  try {
    final payload = jsonDecode(parts[2]) as Map<String, Object?>;
    return switch (parts[1]) {
      'AUTH' => payload['origin'] == origin,
      'CALL' => const {'printers.list', 'print'}.contains(payload['call']),
      _ => false,
    };
  } on FormatException {
    return false;
  }
}
