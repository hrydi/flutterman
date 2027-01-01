import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../example/print_share.dart';
import '../example/server.dart';
import 'share_suite.dart';

/// Server contoh harus lolos tes kesesuaian yang dipakai backend lain.
void main() {
  final servers = <bool, HttpServer>{};

  setUpAll(() async {
    for (final (short, share) in [
      (false, PrintShare(render: renderInvoice)),
      (
        true,
        PrintShare(
          render: renderInvoice,
          onlineWindow: shortLimit,
          jobExpiry: shortLimit,
          reportTimeout: shortLimit,
        ),
      ),
    ]) {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) => unawaited(handleShare(request, share)));
      servers[short] = server;
    }
  });
  tearDownAll(() async {
    for (final server in servers.values) {
      await server.close(force: true);
    }
  });

  shareTests((short) => servers[short]!.port);
}
