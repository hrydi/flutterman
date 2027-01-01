import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterman/app/bridge.dart';
import 'package:flutterman/core/security/access_controller.dart';
import 'package:flutterman/core/settings.dart';

import 'helpers.dart';

void main() {
  late TestIdentity site;
  late TestIdentity other;
  late Directory folder;
  late FakeBackend backend;
  late Bridge bridge;
  late List<ApprovalRequest> prompts;
  late FutureOr<Decision> Function(ApprovalRequest, Future<void>) answer;

  setUpAll(() {
    site = TestIdentity.selfSigned('Toko');
    other = TestIdentity.selfSigned('Lain');
  });

  Bridge build() => Bridge(
    folder: folder,
    backend: backend,
    prompt: (request, cancelled) async {
      prompts.add(request);
      return answer(request, cancelled);
    },
    onChanged: () {},
  );

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('flutterman_test_');
    backend = FakeBackend();
    prompts = [];
    answer = (_, _) => Decision.allowOnce;
    bridge = build();
    // Port 0: biarkan OS memilih, supaya tes tidak bentrok.
    await bridge.server.start(const Settings(ports: [0]));
  });

  tearDown(() async {
    await bridge.stop();
    await bridge.audit.flush();
    await folder.delete(recursive: true);
  });

  String url() => bridge.server.url!;

  Json item(String type) => {
    'items': [
      {'type': type, 'attachment': 0},
    ],
  };

  Future<TestClient> connected() async {
    final client = await TestClient.open(url());
    expect((await client.auth(site))!['type'], 'ready');
    return client;
  }

  Future<void> expectRejected(
    TestClient client,
    Json? reply,
    String code,
  ) async {
    expect(reply!['code'], code);
    expect(await client.next(), isNull, reason: 'koneksi harus ditutup');
  }

  group('koneksi', () {
    Future<int> status(Map<String, String> headers) async {
      final client = HttpClient();
      final request = await client.get('127.0.0.1', bridge.server.port!, '/');
      const upgrade = {
        'connection': 'Upgrade',
        'upgrade': 'websocket',
        'sec-websocket-version': '13',
        'sec-websocket-key': 'dGhlIHNhbXBsZSBub25jZQ==',
      };
      ({...upgrade, ...headers}).forEach(request.headers.set);
      final response = await request.close();
      client.close(force: true);
      return response.statusCode;
    }

    test('menolak tanpa Origin, Origin null, dan skema asing', () async {
      expect(await status({}), HttpStatus.forbidden);
      expect(await status({'origin': 'null'}), HttpStatus.forbidden);
      expect(
        await status({'origin': 'chrome-extension://abc'}),
        HttpStatus.forbidden,
      );
    });

    test('menolak Host asing (DNS rebinding)', () async {
      expect(
        await status({
          'origin': 'https://toko.test',
          'host': 'jahat.test:${bridge.server.port}',
        }),
        HttpStatus.forbidden,
      );
    });
  });

  group('handshake', () {
    test('berhasil, lalu mencetak raw ke printer default', () async {
      final client = await connected();
      final reply = await client.call(
        site,
        'print',
        params: {...item('raw'), 'copies': 2},
        data: ['halo'],
      );
      expect(reply!['type'], 'result');
      expect(backend.raw, [('Kasir', 'halohalo')]);
    });

    test('CALL sebelum AUTH ditolak', () async {
      final client = await TestClient.open(url());
      await expectRejected(
        client,
        await client.call(site, 'printers.list'),
        'AUTH_REQUIRED',
      );
      expect(prompts, isEmpty);
    });

    test('sertifikat orang lain tanpa kuncinya ditolak tanpa dialog', () async {
      final client = await TestClient.open(url());
      await expectRejected(
        client,
        await client.auth(site, signer: other),
        'SIGNATURE_INVALID',
      );
      expect(prompts, isEmpty);
    });

    test('nonce sesi lain dan origin palsu ditolak', () async {
      var client = await TestClient.open(url());
      await expectRejected(
        client,
        await client.auth(site, override: {'nonce': '00'}),
        'REPLAY_DETECTED',
      );
      client = await TestClient.open(url());
      await expectRejected(
        client,
        await client.auth(site, override: {'origin': 'https://lain.test'}),
        'SIGNATURE_INVALID',
      );
      expect(prompts, isEmpty);
    });

    test('pesan kedaluwarsa ditolak', () async {
      final client = await TestClient.open(url());
      await expectRejected(
        client,
        await client.auth(site, override: {'timestamp': 1}),
        'MESSAGE_EXPIRED',
      );
    });
  });

  group('tanda tangan tiap perintah', () {
    test('kunci lain ditolak', () async {
      final client = await connected();
      await expectRejected(
        client,
        await client.call(other, 'printers.list'),
        'SIGNATURE_INVALID',
      );
    });

    test('payload yang diubah ditolak', () async {
      final client = await connected();
      final frame = jsonDecode(client.callFrame(site, 'printers.list')) as Json;
      frame['payload'] = (frame['payload']! as String).replaceFirst(
        'printers.list',
        'print',
      );
      client.socket.add(jsonEncode(frame));
      await expectRejected(client, await client.next(), 'SIGNATURE_INVALID');
    });

    test('pesan yang diputar ulang ditolak', () async {
      final client = await connected();
      final frame = client.callFrame(
        site,
        'print',
        params: item('raw'),
        data: ['sekali'],
      );
      client.socket.add(frame);
      expect((await client.next())!['type'], 'result');
      client.socket.add(frame);
      await expectRejected(client, await client.next(), 'REPLAY_DETECTED');
      expect(backend.raw, hasLength(1));
    });

    test('lampiran yang ditukar ditolak', () async {
      final client = await connected();
      final frame = jsonDecode(
        client.callFrame(site, 'print', params: item('raw'), data: ['asli']),
      ) as Json;
      frame['attachments'] = [base64.encode(utf8.encode('palsu'))];
      client.socket.add(jsonEncode(frame));
      await expectRejected(client, await client.next(), 'DIGEST_MISMATCH');
      expect(backend.raw, isEmpty);
    });
  });

  group('izin', () {
    test('sertifikat tak dikenal tidak pernah diingat', () async {
      answer = (_, _) => Decision.allowAlways;
      await connected();
      await connected();
      expect(prompts, hasLength(2));
      expect(prompts.first.trusted, isFalse);
      expect(bridge.access.permissions, isEmpty);
    });

    test('"Selalu izinkan" membuat cetak berikutnya tanpa dialog, '
        'juga setelah aplikasi dimulai ulang', () async {
      answer = (_, _) => Decision.allowAlways;
      await bridge.trust(site.certificate);
      await connected();
      await bridge.stop();
      bridge = build();
      await bridge.server.start(const Settings(ports: [0]));
      await connected();
      expect(prompts, hasLength(1));
    });

    test('izin terikat ke origin', () async {
      answer = (_, _) => Decision.allowAlways;
      await bridge.trust(site.certificate);
      await connected();
      final client = await TestClient.open(url(), origin: 'https://lain.test');
      await client.auth(site);
      expect(prompts, hasLength(2));
    });

    test(
      'tolak memberi jeda; blokir tak bisa dihindari sertifikat baru',
      () async {
        answer = (_, _) => Decision.deny;
        var client = await TestClient.open(url());
        await expectRejected(client, await client.auth(site), 'ACCESS_DENIED');
        client = await TestClient.open(url());
        await expectRejected(client, await client.auth(other), 'ACCESS_DENIED');
        expect(prompts, hasLength(1));

        answer = (_, _) => Decision.block;
        client = await TestClient.open(url(), origin: 'https://spam.test');
        await client.auth(site);
        client = await TestClient.open(url(), origin: 'https://spam.test');
        await expectRejected(client, await client.auth(other), 'ACCESS_DENIED');
        expect(prompts, hasLength(2));
      },
    );

    test('mode ketat menolak sertifikat tak dikenal tanpa dialog', () async {
      await bridge.settings.save(const Settings(trustedOnly: true));
      final client = await TestClient.open(url());
      await expectRejected(
        client,
        await client.auth(site),
        'CERTIFICATE_UNTRUSTED',
      );
      expect(prompts, isEmpty);
    });

    test('mencabut kepercayaan memutus sesi yang sedang aktif', () async {
      answer = (_, _) => Decision.allowAlways;
      await bridge.trust(site.certificate);
      final client = await connected();
      await bridge.distrust(site.certificate.fingerprint);
      expect(await client.next(), isNull);
    });

    test('mencabut izin situs memutus sesi yang sedang aktif', () async {
      answer = (_, _) => Decision.allowAlways;
      await bridge.trust(site.certificate);
      final client = await connected();
      await bridge.forgetSite(bridge.access.permissions.single);
      expect(await client.next(), isNull);
    });

    test('situs yang menutup koneksi membatalkan dialog', () async {
      final cancelledSeen = Completer<void>();
      answer = (_, cancelled) async {
        await cancelled;
        cancelledSeen.complete();
        return Decision.deny;
      };
      final client = await TestClient.open(url());
      unawaited(client.auth(site));
      while (prompts.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      await client.socket.close();
      await cancelledSeen.future.timeout(const Duration(seconds: 5));
    });
  });

  group('cetak', () {
    test(
      'printer tak dikenal dan isi salah ditolak, sesi tetap hidup',
      () async {
        final client = await connected();
        var reply = await client.call(
          site,
          'print',
          params: {...item('raw'), 'printer': '-o evil'},
          data: ['x'],
        );
        expect(reply!['code'], 'PRINTER_NOT_FOUND');
        reply = await client.call(
          site,
          'print',
          params: item('pdf'),
          data: ['bukan pdf'],
        );
        expect(reply!['code'], 'BAD_REQUEST');
        reply = await client.call(site, 'printers.list');
        expect(reply!['result'], hasLength(2));
      },
    );

    test('kegagalan spooler sampai ke situs', () async {
      backend.failure = 'Kertas habis';
      final client = await connected();
      final reply = await client.call(
        site,
        'print',
        params: item('raw'),
        data: ['x'],
      );
      expect(reply!['code'], 'PRINT_FAILED');
      expect(reply['message'], 'Kertas habis');
    });

    test('pdf meneruskan ukuran kertas dan jumlah salinan', () async {
      final client = await connected();
      await client.call(
        site,
        'print',
        params: {
          ...item('pdf'),
          'printer': 'Label',
          'copies': 3,
          'paper': {'widthMm': 100, 'heightMm': 50},
        },
        data: ['%PDF-1.4'],
      );
      final (printer, copies, paper) = backend.pdf.single;
      expect((printer, copies, paper!.widthMm), ('Label', 3, 100));
    });

    test('log audit tidak memuat isi dokumen', () async {
      final client = await connected();
      await client.call(site, 'print', params: item('raw'), data: ['RAHASIA']);
      await bridge.audit.flush();
      final log = bridge.audit.file.readAsStringSync();
      expect(log, contains('print.spooled'));
      expect(log, isNot(contains('RAHASIA')));
    });
  });
}
