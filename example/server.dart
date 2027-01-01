// Contoh backend web: menyajikan halaman dan menandatangani pesan.
// Jalankan: dart run example/server.dart   lalu buka http://localhost:8080
//
// Kunci privat hanya ada di server. Di aplikasi nyata, /api/sign WAJIB berada
// di belakang login dan memeriksa apakah pengguna boleh mencetak dokumen itu.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';

import 'print_share.dart';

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

  final share = PrintShare(render: renderInvoice);

  const files = {
    '/': ('example/public/index.html', 'text/html'),
    '/flutterman.js': ('web_sdk/flutterman.js', 'text/javascript'),
    '/flutterman-share.js': ('web_sdk/flutterman-share.js', 'text/javascript'),
    '/stasiun': ('example/public/station.html', 'text/html'),
    '/kirim': ('example/public/sender.html', 'text/html'),
    '/share.css': ('example/public/share.css', 'text/css'),
  };

  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 8080);
  stdout.writeln('Contoh web: $origin');
  await for (final request in server) {
    if (request.uri.path.startsWith('/api/print-share/')) {
      // Tidak ditunggu: permintaan pekerjaan bisa tertahan 25 detik.
      unawaited(handleShare(request, share));
      continue;
    }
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

/// Pengguna contoh. Aplikasi nyata mengambilnya dari sesi login; header
/// X-Demo-User di sini hanya agar beberapa orang bisa dicoba di satu browser.
const demoUsers = {
  'ani': ShareUser('ani', 'Ani', 'kantor-pusat'),
  'budi': ShareUser('budi', 'Budi', 'kantor-pusat'),
  'citra': ShareUser('citra', 'Citra', 'kantor-pusat'),
  'dodi': ShareUser('dodi', 'Dodi', 'kantor-cabang'),
};

Future<void> handleShare(HttpRequest request, PrintShare share) async {
  final response = request.response;
  ShareReply reply;
  final user = demoUsers[request.headers.value('x-demo-user')];
  try {
    final text = await utf8.decodeStream(request);
    final body = text.isEmpty ? const <String, Object?>{} : jsonDecode(text);
    if (user == null) {
      reply = const ShareReply(401, {
        'code': 'LOGIN_REQUIRED',
        'message': 'Silakan login.',
      });
    } else if (body is Map<String, Object?>) {
      reply = await share.handle(
        user,
        request.method,
        request.uri.pathSegments.skip(2).toList(),
        body,
      );
    } else {
      throw const FormatException();
    }
  } on FormatException {
    reply = const ShareReply(400, {
      'code': 'BAD_REQUEST',
      'message': 'Isi permintaan harus objek JSON.',
    });
  }
  try {
    response
      ..statusCode = reply.status
      ..headers.set('cache-control', 'no-store');
    if (reply.body != null) {
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode(reply.body));
    }
    await response.close();
  } on IOException {
    // Klien sudah pergi.
  }
}

/// Faktur contoh sebagai teks ESC/P untuk LX-310 (9 pin, kertas 80 kolom).
RenderedDocument? renderInvoice(ShareUser user, Object? document) {
  const invoices = {
    'INV-001': ('kantor-pusat', 'PT Maju Jaya', 1250000),
    'INV-002': ('kantor-pusat', 'CV Sumber Rejeki', 480000),
    'INV-900': ('kantor-cabang', 'UD Cabang', 99000),
  };
  final id = document is Map ? document['id'] : null;
  final invoice = invoices[id];
  if (invoice == null || invoice.$1 != user.group) return null;
  final (_, customer, total) = invoice;
  final line = '-' * 60;
  final text = StringBuffer()
    ..write('\x1b@') // reset
    ..write('\x1bC\x21') // panjang halaman 33 baris (kertas continuous 1/2)
    ..write('\x1bE') // tebal
    ..writeln('FAKTUR $id\r')
    ..write('\x1bF')
    ..writeln('$line\r')
    ..writeln('Kepada : $customer\r')
    ..writeln('Total  : Rp $total\r')
    ..writeln('$line\r')
    ..writeln('Dicetak untuk ${user.name}\r')
    ..write('\x0c'); // maju ke awal formulir berikutnya
  return RenderedDocument('Faktur $id', {
    'items': [
      {'type': 'raw', 'data': base64.encode(latin1.encode(text.toString()))},
    ],
  });
}
