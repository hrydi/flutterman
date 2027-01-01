import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterman/app/bridge.dart';
import 'package:flutterman/core/security/access_controller.dart';
import 'package:flutterman/core/server/session.dart';
import 'package:flutterman/core/settings.dart';

import 'helpers.dart';

/// Klien mentah untuk mengirim frame yang tidak bisa dibuat `WebSocket`.
class RawClient {
  RawClient(this.socket) {
    socket.listen(received.addAll, onDone: closed.complete, onError: (_) {});
    socket.done.ignore();
  }

  static Future<RawClient> open(int port) async {
    final client = RawClient(await Socket.connect('127.0.0.1', port));
    client.socket.write(
      'GET / HTTP/1.1\r\nHost: 127.0.0.1:$port\r\n'
      'Origin: https://jahat.test\r\nConnection: Upgrade\r\n'
      'Upgrade: websocket\r\nSec-WebSocket-Version: 13\r\n'
      'Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\n\r\n',
    );
    await client.waitFor('"type":"hello"');
    return client;
  }

  final Socket socket;
  final received = <int>[];
  final closed = Completer<void>();

  /// Frame teks bertopeng nol; [finished] false berarti masih ada lanjutan.
  void frame(List<int> data, {bool first = true, bool finished = true}) {
    final header = ByteData(14)
      ..setUint8(0, (finished ? 0x80 : 0) | (first ? 1 : 0))
      ..setUint8(1, 0x80 | 127)
      ..setUint64(2, data.length);
    socket
      ..add(header.buffer.asUint8List())
      ..add(data);
  }

  Future<void> waitFor(String text) async {
    final deadline = DateTime.now().add(const Duration(seconds: 5));
    while (!latin1.decode(received).contains(text)) {
      if (DateTime.now().isAfter(deadline)) fail('Tidak menerima $text');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }
}

void main() {
  late TestIdentity site;
  late Directory folder;
  late FakeBackend backend;
  late Bridge bridge;
  late List<ApprovalRequest> prompts;
  late Decision answer;

  setUpAll(() => site = TestIdentity.selfSigned('Toko'));

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('flutterman_hard_');
    backend = FakeBackend();
    prompts = [];
    answer = Decision.deny;
    bridge = Bridge(
      folder: folder,
      backend: backend,
      prompt: (request, _) async {
        prompts.add(request);
        return answer;
      },
      onChanged: () {},
      limits: const SessionLimits(
        maxAuthBytes: 16 * 1024,
        maxMessageBytes: 256 * 1024,
      ),
    );
    await bridge.server.start(const Settings(ports: [0]));
  });

  tearDown(() async {
    await bridge.stop();
    await bridge.flushLogs();
    await folder.delete(recursive: true);
  });

  Future<Json?> attempt(String origin, [TestIdentity? identity]) async {
    final client = await TestClient.open(bridge.server.url!, origin: origin);
    return client.auth(identity ?? site);
  }

  Future<TestClient> connected() async {
    answer = Decision.allowOnce;
    final client = await TestClient.open(bridge.server.url!);
    expect((await client.auth(site))!['type'], 'ready');
    return client;
  }

  const rawItem = {
    'items': [
      {'type': 'raw', 'attachment': 0},
    ],
  };

  group('batas memori', () {
    test('satu frame besar sebelum izin ditolak', () async {
      final client = await RawClient.open(bridge.server.port!);
      client.frame(Uint8List(20 * 1024));
      await client.waitFor('PAYLOAD_TOO_LARGE');
    });

    test('pesan yang dipecah menjadi frame kecil juga ditolak', () async {
      final client = await RawClient.open(bridge.server.port!);
      for (var i = 0; i < 20; i++) {
        client.frame(Uint8List(1024), first: i == 0, finished: false);
      }
      await client.waitFor('PAYLOAD_TOO_LARGE');
    });

    test('panjang frame yang diklaim raksasa ditolak dari headernya', () async {
      final client = await RawClient.open(bridge.server.port!);
      client.socket.add([0x81, 0xff, 0xff, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0]);
      await client.waitFor('PAYLOAD_TOO_LARGE');
    });

    test('setelah izin batasnya per pesan, bukan per koneksi', () async {
      final client = await connected();
      for (var i = 0; i < 4; i++) {
        final reply = await client.call(
          site,
          'print',
          params: rawItem,
          data: ['x' * (100 * 1024)],
        );
        expect(reply!['type'], 'result');
      }
      final reply = await client.call(
        site,
        'print',
        params: rawItem,
        data: ['x' * (300 * 1024)],
      );
      expect(reply!['code'], 'PAYLOAD_TOO_LARGE');
      expect(await client.next(), isNull);
      expect(backend.raw, hasLength(4));
    });

    test('salinan tidak bisa melipatgandakan data raw', () async {
      final client = await connected();
      final reply = await client.call(
        site,
        'print',
        params: {...rawItem, 'copies': 100},
        data: ['x' * (150 * 1024)],
      );
      // 150 KB x 100 masih di bawah batas 64 MB.
      expect(reply!['type'], 'result');
      expect(backend.raw.single.$2, hasLength(150 * 1024 * 100));
    });
  });

  group('banjir dialog', () {
    test('subdomain dihitung sebagai satu situs', () async {
      for (var i = 0; i < 10; i++) {
        await attempt('https://s$i.jahat.test');
      }
      expect(prompts, hasLength(1));
    });

    test('banyak domain berhenti memunculkan dialog setelah tiga penolakan, '
        'tetapi sertifikat tepercaya tetap ditanyakan', () async {
      for (var i = 0; i < 10; i++) {
        await attempt('https://jahat$i.test');
      }
      expect(prompts, hasLength(3));
      await bridge.trust(site.certificate);
      answer = Decision.allowAlways;
      expect((await attempt('https://toko.test'))!['type'], 'ready');
      expect(prompts, hasLength(4));
    });

    test('blokir situs tak dikenal mencakup subdomainnya', () async {
      answer = Decision.block;
      await attempt('https://a.jahat.test');
      answer = Decision.allowOnce;
      expect((await attempt('https://b.jahat.test'))!['code'], 'ACCESS_DENIED');
      expect(prompts, hasLength(1));
    });

    test('siteOf', () {
      expect(siteOf('https://a.b.toko.com'), 'toko.com');
      expect(siteOf('https://a.toko.co.id'), 'toko.co.id');
      expect(siteOf('https://toko.co.id'), 'toko.co.id');
      expect(siteOf('https://kasir.toko.id'), isNot('toko.co.id'));
      expect(siteOf('http://localhost:8080'), 'http://localhost:8080');
      expect(siteOf('http://192.168.1.5'), 'http://192.168.1.5');
    });
  });

  test('mode ketat memutus sesi tak tepercaya yang sedang berjalan', () async {
    final client = await connected();
    await bridge.saveSettings(const Settings(trustedOnly: true));
    expect(await client.next(), isNull);
  });

  test('situs HTTP tidak bisa mendapat izin permanen', () async {
    await bridge.trust(site.certificate);
    answer = Decision.allowAlways;
    await attempt('http://toko.test');
    expect(bridge.access.permissions, isEmpty);
    await attempt('http://toko.test');
    expect(prompts, hasLength(2));
    await attempt('http://localhost:8080');
    expect(bridge.access.permissions, hasLength(1));
  });

  test('percobaan situs asing tidak menulis ke log utama', () async {
    await bridge.audit.flush();
    final before = bridge.audit.file.lengthSync();
    await attempt('https://jahat.test');
    await bridge.flushLogs();
    expect(bridge.audit.file.lengthSync(), before);
    expect(bridge.rejected.file.readAsStringSync(), contains('jahat.test'));
  });

  test('rincian teknis tidak sampai ke situs', () async {
    backend
      ..failure = 'Printer menolak dokumen.'
      ..failureDetail = '/tmp/rahasia';
    final client = await connected();
    final reply = await client.call(
      site,
      'print',
      params: rawItem,
      data: ['x'],
    );
    expect(jsonEncode(reply), isNot(contains('rahasia')));
    await bridge.flushLogs();
    expect(bridge.audit.file.readAsStringSync(), contains('/tmp/rahasia'));
  });
}
