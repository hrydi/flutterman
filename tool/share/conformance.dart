import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// Satu pengguna uji: header apa pun yang membuat server mengenalinya.
typedef Headers = Map<String, String>;

class ConformanceConfig {
  const ConformanceConfig({
    required this.baseUrl,
    required this.owner,
    required this.sender,
    required this.colleague,
    required this.outsider,
    required this.senderId,
    required this.document,
    required this.outsiderDocument,
    this.expiry,
    this.reportTimeout,
    this.onlineWindow,
  });

  final String baseUrl;

  /// [owner], [sender], [colleague] satu kantor; [outsider] kantor lain.
  final Headers owner;
  final Headers sender;
  final Headers colleague;
  final Headers outsider;
  final String senderId;

  /// Dokumen yang boleh dicetak [sender].
  final Object document;

  /// Dokumen yang boleh dicetak [outsider]. Harus miliknya sendiri: kalau tidak,
  /// penolakan dokumen menutupi kebocoran stasiun antar-kantor.
  final Object outsiderDocument;

  /// Isi bila server uji memakai batas waktu singkat; kalau null dilewati.
  final Duration? expiry;
  final Duration? reportTimeout;
  final Duration? onlineWindow;
}

class CheckFailed implements Exception {
  const CheckFailed(this.message);
  final String message;
  @override
  String toString() => message;
}

typedef _Reply = ({int status, dynamic body});

/// Menjalankan semua pemeriksaan dan mengembalikan nama serta kegagalannya.
class ShareConformance {
  ShareConformance(this.config);

  final ConformanceConfig config;
  final _client = HttpClient();

  Map<String, Future<void> Function()> get checks => {
    'tanpa login ditolak': _login,
    'alur normal dari kirim sampai tercetak': _happyPath,
    'kantor lain tidak bisa melihat atau memakai': _isolation,
    'rekan sekantor tidak bisa mengintip pekerjaan orang lain': _jobPrivacy,
    'hanya pemilik yang bisa mengambil pekerjaan': _claimOwner,
    'satu pekerjaan hanya terambil sekali walau diminta bersamaan': _claimRace,
    'kirim ulang dengan requestId sama tidak dobel': _idempotent,
    'klik ganda bersamaan tidak dobel': _idempotentRace,
    'tab baru mengambil alih, tab lama ditolak': _takeover,
    'pekerjaan terputus menjadi "uncertain", tidak dicetak ulang': _uncertain,
    'laporan tanpa token yang benar ditolak': _reportToken,
    'laporan berulang aman': _reportTwice,
    'pembatalan hanya sebelum diambil': _cancel,
    'jeda langsung terlihat offline, lalu aktif lagi': _pause,
    'pemilik bisa memblokir dan membuka blokir': _block,
    'menghentikan berbagi membatalkan antrean': _stop,
    'dokumen asing dan isi salah ditolak': _badInput,
    'menunggu pekerjaan: jawaban datang setelah ada kiriman': _longPoll,
    if (config.onlineWindow != null) 'stasiun diam dianggap offline': _offline,
    if (config.expiry != null) 'pekerjaan lama kedaluwarsa': _expire,
    if (config.reportTimeout != null)
      'tanpa laporan terlalu lama menjadi "uncertain"': _reportTimeout,
  };

  /// Menghapus stasiun uji dari server.
  Future<void> cleanUp() async {
    final station = await _activate();
    await _ok(config.owner, 'DELETE', '/stations/${station.id}');
  }

  void close() => _client.close(force: true);

  // --- Pemeriksaan ---------------------------------------------------------

  Future<void> _login() async {
    _status(await _call(const {}, 'GET', '/stations'), 401);
  }

  Future<void> _happyPath() async {
    final station = await _activate();
    final list = await _ok(config.sender, 'GET', '/stations');
    final seen = (list as List).cast<Map>().firstWhere(
      (s) => s['id'] == station.id,
      orElse: () => throw const CheckFailed('Stasiun tidak muncul di daftar.'),
    );
    _equal(seen['online'], true, 'online');
    _equal(seen['mine'], false, 'mine');
    final job = await _submit(station);
    _equal(job['status'], 'waiting', 'status awal');
    final claimed = await _claim(station);
    _equal(claimed!['id'], job['id'], 'pekerjaan yang diambil');
    final items = claimed['items'];
    if (items is! List || items.isEmpty) {
      throw const CheckFailed('"items" kosong.');
    }
    for (final item in items.cast<Map>()) {
      base64.decode(item['data'] as String);
      if (!const {'raw', 'pdf', 'image'}.contains(item['type'])) {
        throw const CheckFailed('"type" salah.');
      }
    }
    await _expectStatus(job, 'claimed');
    await _report(station, job, 'spooled');
    await _expectStatus(job, 'spooled');
    _equal(await _claim(station), null, 'antrean setelah selesai');
  }

  Future<void> _isolation() async {
    final station = await _activate();
    final list = await _ok(config.outsider, 'GET', '/stations') as List;
    if (list.cast<Map>().any((s) => s['id'] == station.id)) {
      throw const CheckFailed('Stasiun terlihat oleh kantor lain.');
    }
    final foreign = await _trySubmit(
      config.outsider,
      station,
      document: config.outsiderDocument,
    );
    _status(foreign, 404);
    _equal(foreign.body['code'], 'NOT_FOUND', 'kode');
    final job = await _submit(station);
    _status(await _call(config.outsider, 'GET', '/jobs/${job['id']}'), 404);
    _status(
      await _call(config.outsider, 'POST', '/jobs/${job['id']}/cancel'),
      404,
    );
  }

  Future<void> _jobPrivacy() async {
    final station = await _activate();
    final job = await _submit(station);
    _status(await _call(config.colleague, 'GET', '/jobs/${job['id']}'), 404);
    _status(
      await _call(config.colleague, 'POST', '/jobs/${job['id']}/cancel'),
      404,
    );
    _status(
      await _call(config.colleague, 'GET', '/stations/${station.id}/jobs'),
      404,
    );
  }

  Future<void> _claimOwner() async {
    final station = await _activate();
    await _submit(station);
    for (final user in [config.sender, config.outsider]) {
      _status(await _rawClaim(user, station), 404);
    }
    for (final (method, path) in [
      ('DELETE', '/stations/${station.id}'),
      ('POST', '/stations/${station.id}/block'),
    ]) {
      _status(
        await _call(config.sender, method, path, {
          'userId': config.senderId,
          'blocked': true,
        }),
        404,
      );
    }
  }

  Future<void> _claimRace() async {
    for (var round = 0; round < 5; round++) {
      final station = await _activate();
      await _submit(station);
      final replies = await Future.wait([
        for (var i = 0; i < 12; i++) _rawClaim(config.owner, station),
      ]);
      final taken = replies.where((r) => r.status == 200).length;
      _equal(taken, 1, 'jumlah pengambilan');
    }
  }

  Future<void> _idempotent() async {
    final station = await _activate();
    final id = _random();
    final first = await _submit(station, requestId: id);
    final second = await _submit(station, requestId: id);
    _equal(second['id'], first['id'], 'pekerjaan');
    await _claim(station);
    await _report(station, first, 'spooled');
    final third = await _submit(station, requestId: id);
    _equal(third['status'], 'spooled', 'status kiriman ulang');
    _equal(await _claim(station), null, 'antrean');
  }

  Future<void> _idempotentRace() async {
    final station = await _activate();
    final id = _random();
    final jobs = await Future.wait([
      for (var i = 0; i < 8; i++) _submit(station, requestId: id),
    ]);
    _equal({for (final j in jobs) j['id']}.length, 1, 'jumlah pekerjaan');
  }

  Future<void> _takeover() async {
    final old = await _activate();
    final current = await _activate();
    _equal(current.id, old.id, 'stasiun untuk printer yang sama');
    final reply = await _rawClaim(config.owner, old);
    _status(reply, 409);
    _equal(reply.body['code'], 'STATION_TAKEN_OVER', 'kode');
    await _submit(current);
    if (await _claim(current) == null) {
      throw const CheckFailed('Tab baru tidak menerima pekerjaan.');
    }
  }

  Future<void> _uncertain() async {
    final station = await _activate();
    final job = await _submit(station);
    await _claim(station);
    // Tab ditutup lalu dibuka lagi, tanpa melapor.
    final reopened = await _activate();
    await _expectStatus(job, 'uncertain');
    _equal(await _claim(reopened), null, 'cetak ulang otomatis');
    final path = '/jobs/${job['id']}/resolve';
    _status(await _call(config.sender, 'POST', path, {'printed': true}), 403);
    await _ok(config.owner, 'POST', path, {'printed': true});
    await _expectStatus(job, 'spooled');
  }

  Future<void> _reportToken() async {
    final station = await _activate();
    final job = await _submit(station);
    final path = '/jobs/${job['id']}/report';
    final body = {'token': station.token, 'status': 'spooled'};
    // Belum diambil siapa pun.
    _status(await _call(config.owner, 'POST', path, body), 403);
    await _claim(station);
    _status(
      await _call(config.owner, 'POST', path, {...body, 'token': 'salah'}),
      403,
    );
    _status(await _call(config.sender, 'POST', path, body), 403);
    await _expectStatus(job, 'claimed');
  }

  Future<void> _reportTwice() async {
    final station = await _activate();
    final job = await _submit(station);
    await _claim(station);
    await _report(station, job, 'spooled');
    await _report(station, job, 'failed');
    await _expectStatus(job, 'spooled');
  }

  Future<void> _cancel() async {
    final station = await _activate();
    final first = await _submit(station);
    await _ok(config.sender, 'POST', '/jobs/${first['id']}/cancel');
    _equal(await _claim(station), null, 'antrean');
    final second = await _submit(station);
    await _claim(station);
    _status(
      await _call(config.sender, 'POST', '/jobs/${second['id']}/cancel'),
      409,
    );
  }

  Future<void> _pause() async {
    final station = await _activate();
    final path = '/stations/${station.id}/pause';
    _status(
      await _call(config.sender, 'POST', path, {'token': station.token}),
      404,
    );
    await _ok(config.owner, 'POST', path, {'token': station.token});
    final reply = await _trySubmit(config.sender, station);
    _status(reply, 409);
    _equal(reply.body['code'], 'STATION_OFFLINE', 'kode');
    await _claim(station);
    await _submit(station);
  }

  Future<void> _block() async {
    final station = await _activate();
    final job = await _submit(station);
    final path = '/stations/${station.id}/block';
    Future<void> set(bool blocked) => _ok(config.owner, 'POST', path, {
      'userId': config.senderId,
      'blocked': blocked,
    });
    await set(true);
    try {
      await _expectStatus(job, 'cancelled');
      _status(await _trySubmit(config.sender, station), 403);
      final other = await _trySubmit(config.colleague, station);
      if (other.status >= 300) {
        throw CheckFailed(
          'Rekan lain ikut ditolak: ${other.status} ${other.body}',
        );
      }
    } finally {
      await set(false);
    }
    await _submit(station);
  }

  Future<void> _stop() async {
    final station = await _activate();
    final job = await _submit(station);
    await _ok(config.owner, 'DELETE', '/stations/${station.id}');
    await _expectStatus(job, 'cancelled');
    final list = await _ok(config.sender, 'GET', '/stations') as List;
    if (list.cast<Map>().any((s) => s['id'] == station.id)) {
      throw const CheckFailed('Stasiun masih terlihat.');
    }
    if ((await _rawClaim(config.owner, station)).status < 400) {
      throw const CheckFailed('Token lama masih berlaku.');
    }
  }

  Future<void> _badInput() async {
    final station = await _activate();
    Future<int> submit(Map<String, Object?> change) async =>
        (await _call(config.sender, 'POST', '/jobs', {
          'stationId': station.id,
          'document': config.document,
          'requestId': _random(),
          ...change,
        })).status;
    _equal(
      await submit({
        'document': {'id': '__tidak_ada__'},
      }),
      404,
      'dokumen',
    );
    _equal(await submit({'copies': 0}), 400, 'copies 0');
    _equal(await submit({'copies': 100000}), 400, 'copies besar');
    _equal(await submit({'requestId': null}), 400, 'tanpa requestId');
    _equal(await submit({'stationId': '__tidak_ada__'}), 404, 'stasiun');
  }

  Future<void> _longPoll() async {
    final station = await _activate();
    final claim = _rawClaim(config.owner, station, wait: 10);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    final job = await _submit(station);
    var reply = await claim;
    // Server sederhana boleh langsung menjawab 204.
    if (reply.status == 204) reply = await _rawClaim(config.owner, station);
    _status(reply, 200);
    _equal(reply.body['id'], job['id'], 'pekerjaan');
  }

  Future<void> _offline() async {
    final station = await _activate();
    await Future<void>.delayed(
      config.onlineWindow! + const Duration(milliseconds: 300),
    );
    final reply = await _trySubmit(config.sender, station);
    _status(reply, 409);
    _equal(reply.body['code'], 'STATION_OFFLINE', 'kode');
  }

  Future<void> _expire() async {
    final station = await _activate();
    final job = await _submit(station);
    await Future<void>.delayed(
      config.expiry! + const Duration(milliseconds: 300),
    );
    await _expectStatus(job, 'expired');
    _equal(await _claim(station), null, 'antrean');
  }

  Future<void> _reportTimeout() async {
    final station = await _activate();
    final job = await _submit(station);
    await _claim(station);
    await Future<void>.delayed(
      config.reportTimeout! + const Duration(milliseconds: 300),
    );
    await _expectStatus(job, 'uncertain');
    // Laporan yang terlambat tetap diterima.
    await _report(station, job, 'spooled');
    await _expectStatus(job, 'spooled');
  }

  // --- Bantuan -------------------------------------------------------------

  Future<({String id, String token})> _activate() async {
    final body = await _ok(config.owner, 'POST', '/stations', {
      'name': 'Uji kesesuaian',
      'printer': 'Uji kesesuaian',
    });
    final station = (id: body['id'] as String, token: body['token'] as String);
    // Kosongkan sisa pemeriksaan sebelumnya.
    while (await _claim(station) != null) {}
    return station;
  }

  Future<_Reply> _trySubmit(
    Headers user,
    ({String id, String token}) station, {
    String? requestId,
    Object? document,
  }) => _call(user, 'POST', '/jobs', {
    'stationId': station.id,
    'document': document ?? config.document,
    'requestId': requestId ?? _random(),
  });

  Future<Map> _submit(
    ({String id, String token}) station, {
    String? requestId,
  }) async {
    final reply = await _trySubmit(
      config.sender,
      station,
      requestId: requestId,
    );
    if (reply.status != 200) _status(reply, 201);
    return reply.body as Map;
  }

  Future<_Reply> _rawClaim(
    Headers user,
    ({String id, String token}) station, {
    int wait = 0,
  }) => _call(user, 'POST', '/stations/${station.id}/claim', {
    'token': station.token,
    'wait': wait,
  });

  Future<Map?> _claim(({String id, String token}) station) async {
    final reply = await _rawClaim(config.owner, station);
    if (reply.status == 204) return null;
    _status(reply, 200);
    return reply.body as Map;
  }

  Future<void> _report(
    ({String id, String token}) station,
    Map job,
    String status,
  ) => _ok(config.owner, 'POST', '/jobs/${job['id']}/report', {
    'token': station.token,
    'status': status,
  });

  Future<void> _expectStatus(Map job, String status) async {
    final now = await _ok(config.sender, 'GET', '/jobs/${job['id']}');
    _equal(now['status'], status, 'status');
  }

  Future<dynamic> _ok(
    Headers user,
    String method,
    String path, [
    Object? body,
  ]) async {
    final reply = await _call(user, method, path, body);
    if (reply.status >= 300) {
      throw CheckFailed('$method $path menjawab ${reply.status} ${reply.body}');
    }
    return reply.body;
  }

  Future<_Reply> _call(
    Headers user,
    String method,
    String path, [
    Object? body,
  ]) async {
    final request = await _client.openUrl(
      method,
      Uri.parse('${config.baseUrl}$path'),
    );
    user.forEach(request.headers.set);
    if (method != 'GET') {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body ?? const {}));
    }
    final response = await request.close().timeout(const Duration(seconds: 40));
    final text = await utf8.decodeStream(response);
    if (text.isEmpty) return (status: response.statusCode, body: null);
    try {
      return (status: response.statusCode, body: jsonDecode(text));
    } on FormatException {
      throw CheckFailed(
        '$method $path menjawab ${response.statusCode}, bukan JSON.',
      );
    }
  }

  static void _status(_Reply reply, int expected) {
    if (reply.status != expected) {
      throw CheckFailed(
        'Seharusnya HTTP $expected, tetapi ${reply.status} ${reply.body ?? ''}',
      );
    }
  }

  static void _equal(Object? actual, Object? expected, String what) {
    if (actual != expected) {
      throw CheckFailed('$what: seharusnya $expected, tetapi $actual.');
    }
  }

  static String _random() {
    final random = Random.secure();
    return [
      for (var i = 0; i < 16; i++)
        random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
  }
}
