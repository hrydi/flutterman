// Memeriksa apakah sebuah backend memenuhi kontrak docs/SHARE.md.
// Jalankan: dart run tool/share_conformance.dart konfigurasi.json
// Contoh konfigurasi: tool/share/config.example.json
import 'dart:convert';
import 'dart:io';

import 'share/conformance.dart';

Future<void> main(List<String> args) async {
  if (args.length != 1) {
    stderr.writeln('Pemakaian: share_conformance.dart <konfigurasi.json>');
    exit(64);
  }
  final json =
      jsonDecode(File(args.single).readAsStringSync()) as Map<String, Object?>;
  Headers user(String key) =>
      (json[key]! as Map<String, Object?>).cast<String, String>();
  Duration? seconds(String key) =>
      json[key] == null ? null : Duration(seconds: json[key]! as int);

  final suite = ShareConformance(
    ConformanceConfig(
      baseUrl: json['baseUrl']! as String,
      owner: user('owner'),
      sender: user('sender'),
      colleague: user('colleague'),
      outsider: user('outsider'),
      senderId: json['senderId']! as String,
      document: json['document']!,
      outsiderDocument: json['outsiderDocument']!,
      expiry: seconds('expirySeconds'),
      reportTimeout: seconds('reportTimeoutSeconds'),
      onlineWindow: seconds('onlineWindowSeconds'),
    ),
  );
  var failures = 0;
  for (final MapEntry(key: name, value: check) in suite.checks.entries) {
    try {
      await check();
      stdout.writeln('LOLOS  $name');
    } catch (error) {
      failures++;
      stdout.writeln('GAGAL  $name\n       $error');
    }
  }
  try {
    await suite.cleanUp();
  } catch (error) {
    stdout.writeln('Stasiun uji tidak bisa dihapus: $error');
  }
  suite.close();
  stdout.writeln('${suite.checks.length - failures} lolos, $failures gagal');
  exit(failures == 0 ? 0 : 1);
}
