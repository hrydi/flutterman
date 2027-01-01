import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../example/print_share.dart';
import '../example/server.dart';
import '../tool/share/conformance.dart';

/// Server contoh harus lolos tes kesesuaian yang dipakai backend lain.
void main() {
  late HttpServer server;
  late ShareConformance suite;

  // Batas waktu singkat agar kedaluwarsa bisa diuji sungguhan.
  const window = Duration(seconds: 1);

  setUp(() async {
    final share = PrintShare(
      render: renderInvoice,
      onlineWindow: window,
      jobExpiry: window,
      reportTimeout: window,
    );
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) => unawaited(handleShare(request, share)));
    suite = _suite(server.port);
  });
  tearDown(() async {
    suite.close();
    await server.close(force: true);
  });

  for (final name in _suite(0).checks.keys) {
    test(name, () => suite.checks[name]!());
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
    expiry: const Duration(seconds: 1),
    reportTimeout: const Duration(seconds: 1),
    onlineWindow: const Duration(seconds: 1),
  ),
);
