// Contoh backend Node dan PHP harus lolos tes kesesuaian yang sama dengan
// server Dart. Dilewati bila Node atau PHP tidak terpasang. Lokasi programnya
// bisa ditentukan lewat SHARE_TEST_NODE dan SHARE_TEST_PHP.
@Timeout(Duration(minutes: 1))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'share_suite.dart';

const _backends = 'example/backends';

void main() {
  _backend(
    'Node',
    Platform.environment['SHARE_TEST_NODE'] ?? 'node',
    probe: ['-e', "require('node:sqlite'); console.log('siap')"],
    arguments: (port) => ['$_backends/node/server.mjs'],
  );
  _backend(
    'PHP',
    Platform.environment['SHARE_TEST_PHP'] ?? 'php',
    probe: ['-r', "echo extension_loaded('pdo_sqlite') ? 'siap' : '';"],
    arguments: (port) => ['-S', '127.0.0.1:$port', '$_backends/php/index.php'],
  );
}

void _backend(
  String name,
  String program, {
  required List<String> probe,
  required List<String> Function(int port) arguments,
}) {
  group(name, () {
    late Directory folder;
    final ports = <bool, int>{};
    final servers = <Process>[];

    setUpAll(() async {
      folder = Directory.systemTemp.createTempSync('flutterman-share');
      for (final short in [false, true]) {
        final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
        final port = ports[short] = free.port;
        await free.close();
        final server = await Process.start(
          program,
          arguments(port),
          environment: {
            'PORT': '$port',
            'SHARE_DB': '${folder.path}/share-$short.sqlite',
            if (short)
              for (final limit in ['ONLINE', 'EXPIRY', 'REPORT'])
                'SHARE_${limit}_SECONDS': '${shortLimit.inSeconds}',
          },
        );
        server.stdout.listen((_) {});
        server.stderr.listen((_) {});
        servers.add(server);
        await _waitFor(port);
      }
    });
    tearDownAll(() async {
      for (final server in servers) {
        server.kill();
        await server.exitCode;
      }
      folder.deleteSync(recursive: true);
    });

    shareTests((short) => ports[short]!);
  }, skip: _ready(program, probe) ? false : '$name tidak tersedia');
}

bool _ready(String program, List<String> probe) {
  try {
    return '${Process.runSync(program, probe).stdout}'.trim() == 'siap';
  } on ProcessException {
    return false;
  }
}

Future<void> _waitFor(int port) async {
  for (var attempt = 0; ; attempt++) {
    try {
      final socket = await Socket.connect('127.0.0.1', port);
      socket.destroy();
      return;
    } on SocketException {
      if (attempt == 100) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}
