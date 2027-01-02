// Skill untuk AI agent harus tetap cocok dengan Flutterman yang sebenarnya:
// penandatangannya diuji dengan pemeriksa tanda tangan aplikasi ini.
@Timeout(Duration(minutes: 1))
library;

import 'dart:convert';
import 'dart:io';

import 'package:basic_utils/basic_utils.dart' show CryptoUtils;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterman/core/protocol.dart';
import 'package:path/path.dart' as p;

import 'core/helpers.dart';

const _skill = 'skills/flutterman';
const _origin = 'https://app.example.com';

/// Setiap program membaca {message, key, origin, hashes} dari stdin lalu
/// mencetak tanda tangan, atau "-" bila menolak.
final _runners = {
  'Node': (
    Platform.environment['SHARE_TEST_NODE'] ?? 'node',
    [
      '--input-type=module',
      '-e',
      '''
import { readFileSync } from 'node:fs';
import { pathToFileURL } from 'node:url';
const { signFlutterman } = await import(pathToFileURL('$_skill/assets/flutterman-sign.mjs'));
const i = JSON.parse(readFileSync(0, 'utf8'));
console.log(signFlutterman(i.message, { origin: i.origin, privateKey: i.key, allowedHashes: i.hashes ?? undefined }) ?? '-');
''',
    ],
  ),
  'PHP': (
    Platform.environment['SHARE_TEST_PHP'] ?? 'php',
    [
      '-r',
      '''
error_reporting(-1); ini_set('display_errors', '1');
require '$_skill/assets/flutterman_sign.php';
\$i = json_decode(stream_get_contents(STDIN), true);
\$s = flutterman_sign(\$i['message'], \$i['origin'], \$i['key'], ['printers.list', 'print'], \$i['hashes']);
echo \$s === null ? '-' : \$s;
''',
    ],
  ),
  'Python': (
    Platform.environment['SKILL_TEST_PYTHON'] ?? 'python3',
    [
      '-c',
      '''
import json, sys
sys.path.insert(0, '$_skill/assets')
from flutterman_sign import sign_flutterman
i = json.load(sys.stdin)
print(sign_flutterman(i['message'].encode(), origin=i['origin'], private_key=i['key'].encode(), allowed_hashes=i['hashes']) or '-')
''',
    ],
  ),
};

void main() {
  _site();
  late TestIdentity site;
  setUpAll(() => site = TestIdentity.selfSigned('Skill'));

  String build(String kind, Json payload, [String prefix = 'FLUTTERMAN-V1']) =>
      '$prefix\n$kind\n${jsonEncode(payload)}';
  final auth = build('AUTH', {'origin': _origin, 'nonce': 'x'});
  String call(String name, [List<String> hashes = const []]) => build('CALL', {
    'call': name,
    'jobName': ' Faktur é ',
    'attachments': hashes,
  });

  for (final MapEntry(key: name, value: (program, arguments))
      in _runners.entries) {
    Future<String> sign(String message, {List<String>? hashes}) async {
      final process = await Process.start(program, arguments);
      process.stdin.add(
        utf8.encode(
          jsonEncode({
            'message': message,
            'key': CryptoUtils.encodeRSAPrivateKeyToPem(site.key),
            'origin': _origin,
            'hashes': hashes,
          }),
        ),
      );
      await process.stdin.close();
      final output = await utf8.decodeStream(process.stdout);
      final errors = await utf8.decodeStream(process.stderr);
      expect(await process.exitCode, 0, reason: errors);
      return output.trim();
    }

    group('penandatangan $name', () {
      test('menandatangani pesan sah', () async {
        for (final message in [auth, call('printers.list'), call('print')]) {
          expect(site.certificate.verify(message, await sign(message)), isTrue);
        }
      });
      test('menolak pesan lain', () async {
        for (final message in [
          build('AUTH', {'origin': 'https://jahat.example'}),
          build('AUTH', {}),
          build('AUTH', {'origin': _origin}, 'LAIN'),
          build('LAIN', {'origin': _origin, 'call': 'print'}),
          call('files.delete'),
          'FLUTTERMAN-V1\nCALL\n"print"',
          'FLUTTERMAN-V1\nCALL\nbukan json',
          '$auth\nlagi',
          'teks sembarang',
          '',
        ]) {
          expect(await sign(message), '-', reason: message);
        }
      });
      test('bisa dibatasi ke dokumen tertentu', () async {
        expect(await sign(call('print', ['aa']), hashes: ['aa']), isNot('-'));
        expect(await sign(call('print', ['aa', 'bb']), hashes: ['aa']), '-');
        expect(await sign(call('print', ['aa']), hashes: []), '-');
      });
    }, skip: _ready(program, arguments) ? false : '$name tidak tersedia');
  }

  test('petunjuk skill cocok dengan isi repo', () {
    final files = [
      for (final f in Directory(_skill).listSync(recursive: true))
        if (f is File) f,
    ];
    final main = File('$_skill/SKILL.md').readAsStringSync();
    final header = RegExp(r'^---\n([\s\S]*?)\n---\n').firstMatch(main)![1]!;
    expect(header, startsWith('name: flutterman\ndescription: '));
    expect(header.split('description: ')[1].length, lessThanOrEqualTo(1024));
    for (final f in files.where((f) => f.path.endsWith('.md'))) {
      final text = f.readAsStringSync();
      for (final m in RegExp(
        r'`((?:assets|references|scripts)/[^`\s]+)`',
      ).allMatches(text)) {
        expect(File(p.join(_skill, m[1])).existsSync(), isTrue, reason: m[1]);
      }
      for (final m in RegExp(
        r'flutterman/(?:blob|tree)/main/([^`\s).]+(?:\.md)?)',
      ).allMatches(text)) {
        expect(
          FileSystemEntity.typeSync(m[1]!),
          isNot(FileSystemEntityType.notFound),
          reason: m[1],
        );
      }
    }
    // Setiap kode kesalahan yang bisa muncul dijelaskan.
    final guide = File('$_skill/references/troubleshooting.md')
        .readAsStringSync();
    for (final m in RegExp(
      r"FluttermanError\('([A-Z_]+)'",
    ).allMatches(File('web_sdk/flutterman.js').readAsStringSync())) {
      if (m[1] == 'BAD_REQUEST') continue;
      expect(guide, contains('`${m[1]}`'));
    }
    for (final port in Protocol.defaultPorts) {
      expect(guide, contains('ws://127.0.0.1:$port'));
    }
  });
}

void _site() =>
    test('halaman situs utuh dan tidak memuat apa pun dari luar', () {
      for (final page in ['site/index.html', 'site/en/index.html']) {
        final text = File(page).readAsStringSync();
        for (final m in RegExp(
          r'(?:src|href)="([^"#]+)"',
        ).allMatches(text.replaceAll(RegExp(r'<pre[\s\S]*?</pre>'), ''))) {
          final target = m[1]!;
          if (target.startsWith('https://') || target.endsWith('.skill')) {
            continue;
          }
          final path = p.join(p.dirname(page), target);
          expect(
            File(path).existsSync() ||
                File(p.join(path, 'index.html')).existsSync(),
            isTrue,
            reason: '$page: $target',
          );
        }
        expect(
          text,
          isNot(
            matches(
              RegExp(r'<(?:script|link rel="(?:stylesheet|icon)")[^>]+https:'),
            ),
          ),
        );
        for (final m in RegExp(r'href="#([a-z]+)"').allMatches(text)) {
          expect(text, contains('id="${m[1]}"'));
        }
        for (final port in Protocol.defaultPorts) {
          expect(text, contains('ws://127.0.0.1:$port'));
        }
      }
    });

bool _ready(String program, List<String> arguments) {
  try {
    final probe = switch (program) {
      _ when arguments.first == '-c' => [
        '-c',
        'import cryptography; print("siap")',
      ],
      _ when arguments.first == '-r' => [
        '-r',
        'echo extension_loaded("openssl") ? "siap" : "";',
      ],
      _ => ['-e', 'console.log("siap")'],
    };
    return '${Process.runSync(program, probe).stdout}'.trim() == 'siap';
  } on ProcessException {
    return false;
  }
}
