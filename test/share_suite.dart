import 'package:flutter_test/flutter_test.dart';

import '../tool/share/conformance.dart';

/// Batas waktu singkat untuk pemeriksaan kedaluwarsa.
const shortLimit = Duration(seconds: 2);

/// Mendaftarkan semua pemeriksaan kesesuaian. [port] menerima true untuk server
/// dengan batas [shortLimit], dan false untuk server dengan batas normal.
///
/// Keduanya dipisah karena dengan batas singkat, mesin yang lambat membuat
/// stasiun keburu dianggap offline di tengah pemeriksaan lain.
void shareTests(int Function(bool short) port) {
  final general = _suite(0, null).checks.keys.toSet();
  for (final name in _suite(0, shortLimit).checks.keys) {
    final short = !general.contains(name);
    test(name, () async {
      final suite = _suite(port(short), short ? shortLimit : null);
      addTearDown(suite.close);
      await suite.checks[name]!();
    });
  }
}

ShareConformance _suite(int port, Duration? limit) => ShareConformance(
  ConformanceConfig(
    baseUrl: 'http://127.0.0.1:$port/api/print-share',
    owner: const {'x-demo-user': 'ani'},
    sender: const {'x-demo-user': 'budi'},
    colleague: const {'x-demo-user': 'citra'},
    outsider: const {'x-demo-user': 'dodi'},
    senderId: 'budi',
    document: const {'id': 'INV-001'},
    outsiderDocument: const {'id': 'INV-900'},
    expiry: limit,
    reportTimeout: limit,
    onlineWindow: limit,
  ),
);
