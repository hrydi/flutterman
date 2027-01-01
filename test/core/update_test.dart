import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterman/core/protocol.dart';
import 'package:flutterman/core/update/release_key.dart';
import 'package:flutterman/core/update/update_client.dart';
import 'package:flutterman/core/update/update_installer.dart';
import 'package:flutterman/core/update/update_manifest.dart';
import 'package:flutterman/platform/single_instance.dart';
import 'package:path/path.dart' as p;

import 'helpers.dart';

void main() {
  late TestIdentity releaseKey;
  late Directory folder;

  setUpAll(() => releaseKey = TestIdentity.selfSigned('Rilis'));
  setUp(() => folder = Directory.systemTemp.createTempSync('flutterman_up_'));
  tearDown(() => folder.deleteSync(recursive: true));

  final rejected = throwsA(isA<UpdateException>());

  group('UpdateClient', () {
    late HttpServer server;
    late Map<String, List<int>> files;
    late Uint8List package;

    setUp(() async {
      package = Uint8List.fromList(List.generate(200000, (i) => i % 251));
      files = {};
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final body = files[request.uri.path];
        request.response.statusCode = body == null ? 404 : 200;
        if (body != null) request.response.add(body);
        await request.response.close();
      });
    });
    tearDown(() => server.close(force: true));

    void publish(String version, {TestIdentity? signer, Json file = const {}}) {
      final manifest = utf8.encode(
        jsonEncode({
          'app': 'flutterman',
          'version': version,
          'files': {
            'windows': {
              'name': 'paket.zip',
              'size': package.length,
              'sha256': crypto.sha256.convert(package).toString(),
              ...file,
            },
          },
        }),
      );
      files['/latest/download/update.json'] = manifest;
      files['/latest/download/update.json.sig'] = CryptoUtils.rsaSign(
        (signer ?? releaseKey).key,
        manifest,
      );
      files['/download/v$version/paket.zip'] = package;
    }

    UpdateClient client({String current = '1.1.0'}) => UpdateClient(
      baseUrl: 'http://127.0.0.1:${server.port}',
      publicKeyPem: CryptoUtils.encodeRSAPublicKeyToPem(releaseKey.publicKey),
      current: AppVersion.tryParse(current),
      platform: 'windows',
    );

    test('menemukan dan mengunduh versi baru', () async {
      publish('1.10.0');
      final update = await client(current: '1.9.9').check();
      expect(update!.version.text, '1.10.0');
      var progress = 0.0;
      final file = await client().download(
        update,
        folder,
        onProgress: (v) => progress = v,
      );
      expect(file.readAsBytesSync(), package);
      expect(progress, 1);
    });

    test(
      'versi sama, versi lama, dan rilis tanpa update.json diabaikan',
      () async {
        expect(await client().check(), isNull);
        for (final version in ['1.1.0', '1.0.9']) {
          publish(version);
          expect(await client().check(), isNull);
        }
      },
    );

    test('tanda tangan kunci lain, diubah, atau hilang ditolak', () async {
      publish('2.0.0', signer: TestIdentity.selfSigned('Palsu'));
      await expectLater(client().check(), rejected);

      publish('2.0.0');
      final manifest = files['/latest/download/update.json']!;
      files['/latest/download/update.json'] = utf8.encode(
        utf8.decode(manifest).replaceFirst('2.0.0', '3.0.0'),
      );
      await expectLater(client().check(), rejected);

      publish('2.0.0');
      files.remove('/latest/download/update.json.sig');
      await expectLater(client().check(), rejected);
    });

    test('nama berkas yang keluar dari folder ditolak', () async {
      for (final name in ['../evil.zip', r'..\evil.zip', 'a/b.zip', '-x.zip']) {
        publish('2.0.0', file: {'name': name});
        await expectLater(client().check(), rejected, reason: name);
      }
    });

    test('paket yang ditukar, terpotong, atau kepanjangan dihapus', () async {
      publish('2.0.0');
      final update = (await client().check())!;
      final swapped = Uint8List.fromList(package)..[5] ^= 1;
      for (final body in [
        swapped,
        package.sublist(0, 1000),
        [...package, 1],
      ]) {
        files['/download/v2.0.0/paket.zip'] = body;
        await expectLater(client().download(update, folder), rejected);
        expect(folder.listSync(), isEmpty);
      }
    });

    test('server mati menghasilkan pesan yang jelas', () async {
      final offline = client();
      await server.close(force: true);
      await expectLater(offline.check(), rejected);
    });
  });

  test('kunci di aplikasi sama dengan yang dipakai workflow rilis', () {
    final file = File('tool/update-public-key.pem').readAsStringSync();
    expect(releasePublicKey.trim(), file.replaceAll('\r', '').trim());
  });

  test('versi di aplikasi sama dengan pubspec', () {
    // Bila berbeda, aplikasi akan menawarkan versi yang sudah terpasang.
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final version = RegExp(
      r'^version: ([0-9.]+)',
      multiLine: true,
    ).firstMatch(pubspec)![1];
    expect(Protocol.appVersion, version);
  });

  group('pemasangan', () {
    late Directory package;
    late Directory install;

    File write(Directory root, String name, String content) =>
        File(p.join(root.path, name))
          ..createSync(recursive: true)
          ..writeAsStringSync(content);
    String? read(String name) {
      final file = File(p.join(install.path, name));
      return file.existsSync() ? file.readAsStringSync() : null;
    }

    setUp(() {
      package = Directory(p.join(folder.path, 'paket.app'))..createSync();
      install = Directory(p.join(folder.path, 'terpasang.app'))..createSync();
      write(package, 'flutterman', 'baru');
      write(package, 'data/app.so', 'baru');
      write(package, 'data/tambahan', 'baru');
      write(install, 'flutterman', 'lama');
      write(install, 'data/app.so', 'lama');
    });

    test('mengganti isi aplikasi', () async {
      write(install, 'milik-pengguna.txt', 'tetap');
      await applyPackage(package.path, install.path);
      expect(read('flutterman'), 'baru');
      expect(read('data/app.so'), 'baru');
      expect(read('data/tambahan'), 'baru');
      // Bundel macOS diganti utuh; di OS lain berkas pengguna dibiarkan.
      expect(read('milik-pengguna.txt'), Platform.isMacOS ? isNull : 'tetap');
      expect(
        folder
            .listSync(recursive: true)
            .where((e) => e.path.contains('backup')),
        isEmpty,
      );
    });

    test('kegagalan di tengah jalan mengembalikan versi lama', () async {
      // Folder di tempat yang seharusnya berkas membuat penyalinan gagal.
      Directory(p.join(install.path, 'data', 'tambahan')).createSync();
      await expectLater(applyPackage(package.path, install.path), rejected);
      expect(read('flutterman'), 'lama');
      expect(read('data/app.so'), 'lama');
    }, skip: Platform.isMacOS ? 'Bundel diganti utuh' : false);

    test('paket rilis bisa dibongkar di OS ini', () async {
      final name = Platform.isMacOS ? 'flutterman.app' : 'flutterman';
      final root = Directory(p.join(folder.path, name))..createSync();
      write(root, 'isi', 'x');
      if (!Platform.isWindows) {
        Link(p.join(root.path, 'tautan')).createSync('isi');
        Process.runSync('chmod', ['755', p.join(root.path, 'isi')]);
      }
      final archive = File(p.join(folder.path, 'paket.bin'));
      final result = switch (Platform.operatingSystem) {
        'windows' => Process.runSync(r'C:\Windows\System32\tar.exe', [
          '-a', '-cf', '${archive.path}.zip', '-C', root.path, '.', //
        ]),
        'macos' => Process.runSync('ditto', [
          '-c', '-k', '--keepParent', root.path, archive.path, //
        ]),
        _ => Process.runSync('tar', [
          '-czf', archive.path, '-C', folder.path, name, //
        ]),
      };
      expect(result.exitCode, 0, reason: '${result.stderr}');
      final source = Platform.isWindows ? File('${archive.path}.zip') : archive;
      final extracted = await extractPackage(
        source,
        Directory(p.join(folder.path, 'hasil')),
      );
      final content = File(p.join(extracted, 'isi'));
      expect(content.readAsStringSync(), 'x');
      if (!Platform.isWindows) {
        expect(content.statSync().mode & 0x40, isNot(0), reason: 'executable');
        expect(
          FileSystemEntity.isLinkSync(p.join(extracted, 'tautan')),
          isTrue,
        );
      }
      await expectLater(
        extractPackage(
          File(p.join(folder.path, 'rusak'))..writeAsStringSync('bukan arsip'),
          Directory(p.join(folder.path, 'hasil2')),
        ),
        rejected,
      );
    });
  });

  test('pemasang menunggu sampai versi lama keluar', () async {
    final first = (await SingleInstance.acquire(folder))!;
    // Kunci berkas di Linux/macOS berlaku per proses, jadi hanya Windows yang
    // bisa menguji penolakannya dari proses yang sama.
    if (Platform.isWindows) {
      expect(
        await SingleInstance.waitUntilFree(
          folder,
          timeout: const Duration(milliseconds: 500),
        ),
        isNull,
      );
    }
    await first.release();
    final second = await SingleInstance.waitUntilFree(
      folder,
      timeout: const Duration(seconds: 2),
    );
    expect(second, isNotNull);
    await second!.release();
  });
}
