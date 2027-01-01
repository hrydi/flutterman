// Contoh backend Node dan PHP harus lolos tes kesesuaian yang sama dengan
// server Dart. Dilewati bila Node atau PHP tidak terpasang. Lokasi programnya
// bisa ditentukan lewat SHARE_TEST_NODE dan SHARE_TEST_PHP.
@Timeout(Duration(minutes: 1))
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../tool/share/conformance.dart';

const _seconds = 2;
const _backends = 'example/backends';

void main() {
  final node = Platform.environment['SHARE_TEST_NODE'] ?? 'node';
  final php = Platform.environment['SHARE_TEST_PHP'] ?? 'php';
  _backend(
    'Node',
    node,
    probe: ['-e', "require('node:sqlite'); console.log('siap')"],
    arguments: (port) => ['$_backends/node/server.mjs'],
  );
  _backend(
    'PHP',
    php,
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
    late Process server;
    late ShareConformance suite;

    setUpAll(() async {
      final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = free.port;
      await free.close();
      folder = Directory.systemTemp.createTempSync('flutterman-share');
      server = await Process.start(
        program,
        arguments(port),
        environment: {
          'PORT': '$port',
          'SHARE_DB': '${folder.path}/share.sqlite',
          'SHARE_ONLINE_SECONDS': '$_seconds',
          'SHARE_EXPIRY_SECONDS': '$_seconds',
          'SHARE_REPORT_SECONDS': '$_seconds',
        },
      );
      server.stdout.listen((_) {});
      server.stderr.listen((_) {});
      suite = _suite(port);
      await _waitFor(port);
    });
    tearDownAll(() async {
      suite.close();
      server.kill();
      await server.exitCode;
      folder.deleteSync(recursive: true);
    });

    for (final check in _suite(0).checks.keys) {
      test(check, () => suite.checks[check]!());
    }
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

ShareConformance _suite(int port) => ShareConformance(
  ConformanceConfig(
    baseUrl: 'http://127.0.0.1:$port/api/print-share',
    owner: const {'x-demo-user': 'ani'},
    sender: const {'x-demo-user': 'budi'},
    colleague: const {'x-demo-user': 'citra'},
    outsider: const {'x-demo-user': 'dodi'},
    senderId: 'budi',
    document: const {'id': 'INV-001'},
    outsiderDocument: const {'id': 'INV-900'},
    expiry: const Duration(seconds: _seconds),
    reportTimeout: const Duration(seconds: _seconds),
    onlineWindow: const Duration(seconds: _seconds),
  ),
);
