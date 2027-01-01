// Contoh server berbagi printer. Kontraknya: docs/SHARE.md.
//
// Logika antrean ini yang perlu ditiru di backend lain. Data disimpan di memori
// supaya mudah dibaca; aplikasi nyata memakai database, dan langkah "ambil
// pekerjaan" harus satu transaksi yang mengunci baris.
import 'dart:async';
import 'dart:convert';
import 'dart:math';

/// Pengguna yang sudah login di web app. [group] adalah kantornya.
class ShareUser {
  const ShareUser(this.id, this.name, this.group);
  final String id;
  final String name;
  final String group;
}

class ShareReply {
  const ShareReply(this.status, [this.body]);
  final int status;
  final Object? body;
}

/// Isi cetakan yang dibuat server dari sebuah dokumen.
class RenderedDocument {
  const RenderedDocument(this.title, this.content);
  final String title;
  final Map<String, Object?> content;
}

/// Mengembalikan null bila dokumen tidak ada atau [user] tidak berhak.
typedef DocumentRenderer = RenderedDocument? Function(
  ShareUser user,
  Object? document,
);

class _Error implements Exception {
  const _Error(this.status, this.code, this.message);
  final int status;
  final String code;
  final String message;
}

class _Station {
  _Station(this.id, this.owner);
  final String id;
  final ShareUser owner;
  String name = '';
  String printer = '';
  String token = '';
  DateTime lastSeen = DateTime(0);
  final blocked = <String>{};
  Completer<void>? wake;
}

enum _Status {
  waiting,
  claimed,
  spooled,
  failed,
  uncertain,
  expired,
  cancelled,
}

class _Job {
  _Job(this.id, this.station, this.sender, this.document, this.copies, this.at);
  final String id;
  final _Station station;
  final ShareUser sender;
  final RenderedDocument document;
  final int copies;
  final DateTime at;
  _Status status = _Status.waiting;
  String? message;
  String? claimToken;
  DateTime? claimedAt;
}

class PrintShare {
  PrintShare({
    required this.render,
    this.onlineWindow = const Duration(seconds: 45),
    this.jobExpiry = const Duration(minutes: 15),
    this.reportTimeout = const Duration(minutes: 2),
  });

  final DocumentRenderer render;
  final Duration onlineWindow;
  final Duration jobExpiry;
  final Duration reportTimeout;

  final _stations = <String, _Station>{};
  final _jobs = <String, _Job>{};

  /// requestId per pengirim, agar klik ganda tidak menjadi dua cetakan.
  final _requests = <String, _Job>{};

  Future<ShareReply> handle(
    ShareUser user,
    String method,
    List<String> path,
    Map<String, Object?> body,
  ) async {
    _sweep();
    try {
      return switch ((method, path)) {
        ('GET', ['stations']) => _list(user),
        ('POST', ['stations']) => _activate(user, body),
        ('DELETE', ['stations', final id]) => _deactivate(user, id),
        ('POST', ['stations', final id, 'claim']) => await _claim(
          user,
          id,
          body,
        ),
        ('POST', ['stations', final id, 'pause']) => _pause(user, id, body),
        ('POST', ['stations', final id, 'block']) => _block(user, id, body),
        ('GET', ['stations', final id, 'jobs']) => _stationJobs(user, id),
        ('POST', ['jobs']) => _submit(user, body),
        ('GET', ['jobs', final id]) => ShareReply(200, _view(_job(user, id))),
        ('POST', ['jobs', final id, 'cancel']) => _cancel(user, id),
        ('POST', ['jobs', final id, 'report']) => _report(user, id, body),
        ('POST', ['jobs', final id, 'resolve']) => _resolve(user, id, body),
        _ => throw const _Error(404, 'NOT_FOUND', 'Alamat tidak dikenal.'),
      };
    } on _Error catch (e) {
      return ShareReply(e.status, {'code': e.code, 'message': e.message});
    }
  }

  // --- Stasiun -------------------------------------------------------------

  ShareReply _list(ShareUser user) => ShareReply(200, [
    for (final s in _stations.values)
      if (s.owner.group == user.group && !s.blocked.contains(user.id))
        {
          'id': s.id,
          'name': s.name,
          'printer': s.printer,
          'owner': s.owner.name,
          'online': _online(s),
          'mine': s.owner.id == user.id,
        },
  ]);

  ShareReply _activate(ShareUser user, Map<String, Object?> body) {
    final printer = _text(body, 'printer');
    final name = _text(body, 'name');
    // Printer yang sama milik orang yang sama memakai stasiun yang sama, jadi
    // blokir dan riwayatnya tidak hilang saat halaman dibuka ulang.
    final station = _stations.values.firstWhere(
      (s) => s.owner.id == user.id && s.printer == printer,
      orElse: () => _Station(_id(), user),
    );
    _stations[station.id] = station;
    // Tab lama kehilangan haknya; pekerjaan yang sedang ia pegang tidak jelas.
    _abandon(station);
    station
      ..name = name
      ..printer = printer
      ..token = _id()
      ..lastSeen = DateTime.now();
    _wake(station);
    return ShareReply(200, {'id': station.id, 'token': station.token});
  }

  ShareReply _deactivate(ShareUser user, String id) {
    final station = _owned(user, id);
    _abandon(station);
    for (final job in _jobs.values) {
      if (job.station == station && job.status == _Status.waiting) {
        job
          ..status = _Status.cancelled
          ..message = 'Berbagi printer dihentikan.';
      }
    }
    _stations.remove(id);
    station.token = '';
    _wake(station);
    return const ShareReply(204);
  }

  /// Stasiun memberi tahu bahwa ia tidak bisa mencetak (Flutterman mati, tab
  /// ditutup), agar pengirim langsung melihat printer tidak aktif. Permintaan
  /// pekerjaan berikutnya mengaktifkannya lagi.
  ShareReply _pause(ShareUser user, String id, Map<String, Object?> body) {
    final station = _owned(user, id);
    _requireToken(station, body['token']);
    station.lastSeen = DateTime(0);
    return const ShareReply(204);
  }

  ShareReply _block(ShareUser user, String id, Map<String, Object?> body) {
    final station = _owned(user, id);
    final target = _text(body, 'userId');
    if (body['blocked'] == true) {
      station.blocked.add(target);
      for (final job in _jobs.values) {
        if (job.station == station &&
            job.sender.id == target &&
            job.status == _Status.waiting) {
          job
            ..status = _Status.cancelled
            ..message = 'Tidak diizinkan pemilik printer.';
        }
      }
    } else {
      station.blocked.remove(target);
    }
    return const ShareReply(204);
  }

  ShareReply _stationJobs(ShareUser user, String id) {
    final station = _owned(user, id);
    final jobs = _jobs.values.where((j) => j.station == station).toList();
    return ShareReply(200, [
      for (final job in jobs.reversed.take(50)) _view(job),
    ]);
  }

  /// Ambil satu pekerjaan. Boleh menahan jawaban sampai `wait` detik.
  Future<ShareReply> _claim(
    ShareUser user,
    String id,
    Map<String, Object?> body,
  ) async {
    final station = _owned(user, id);
    final token = body['token'];
    final wait = body['wait'];
    final deadline = DateTime.now().add(
      Duration(seconds: wait is int ? wait.clamp(0, 25) : 0),
    );
    _requireToken(station, token);
    // Stasiun hanya meminta saat menganggur, jadi pekerjaan yang belum
    // dilaporkan tidak diketahui nasibnya. JANGAN dikirim ulang.
    _abandon(station);

    station.lastSeen = DateTime.now();
    while (true) {
      _sweep();
      final job = _jobs.values
          .where((j) => j.station == station && j.status == _Status.waiting)
          .firstOrNull;
      if (job != null) {
        // Di database: SELECT ... FOR UPDATE, atau
        // UPDATE ... SET status='claimed' WHERE id=? AND status='waiting'
        // lalu pastikan tepat satu baris berubah.
        job
          ..status = _Status.claimed
          ..claimToken = station.token
          ..claimedAt = DateTime.now();
        return ShareReply(200, {
          'id': job.id,
          'title': job.document.title,
          'sender': {'id': job.sender.id, 'name': job.sender.name},
          'copies': job.copies,
          ...job.document.content,
        });
      }
      final left = deadline.difference(DateTime.now());
      if (left <= Duration.zero) return const ShareReply(204);
      final wake = station.wake ??= Completer<void>();
      await wake.future.timeout(left, onTimeout: () {});
      _requireToken(station, token);
    }
  }

  // --- Pekerjaan -----------------------------------------------------------

  ShareReply _submit(ShareUser user, Map<String, Object?> body) {
    final requestId = _text(body, 'requestId');
    final previous = _requests['${user.id} $requestId'];
    if (previous != null) return ShareReply(200, _view(previous));

    final station = _stations[body['stationId']];
    if (station == null || station.owner.group != user.group) {
      throw const _Error(404, 'NOT_FOUND', 'Printer tidak ditemukan.');
    }
    if (station.blocked.contains(user.id)) {
      throw const _Error(403, 'NOT_ALLOWED', 'Pemilik tidak mengizinkan Anda.');
    }
    if (!_online(station)) {
      throw const _Error(409, 'STATION_OFFLINE', 'Printer sedang tidak aktif.');
    }
    final copies = body['copies'] ?? 1;
    if (copies is! int || copies < 1 || copies > 20) {
      throw const _Error(400, 'BAD_REQUEST', 'Jumlah salinan 1 sampai 20.');
    }
    // Hak akses diperiksa dengan akun pengirim, dan isinya dibekukan sekarang.
    final document = render(user, body['document']);
    if (document == null) {
      throw const _Error(404, 'DOCUMENT_NOT_FOUND', 'Dokumen tidak ditemukan.');
    }
    final job = _Job(_id(), station, user, document, copies, DateTime.now());
    _jobs[job.id] = job;
    _requests['${user.id} $requestId'] = job;
    _wake(station);
    return ShareReply(201, _view(job));
  }

  ShareReply _cancel(ShareUser user, String id) {
    final job = _job(user, id);
    if (job.status != _Status.waiting) {
      throw const _Error(
        409,
        'NOT_CANCELLABLE',
        'Pekerjaan sudah diambil stasiun.',
      );
    }
    job.status = _Status.cancelled;
    return ShareReply(200, _view(job));
  }

  ShareReply _report(ShareUser user, String id, Map<String, Object?> body) {
    final job = _job(user, id);
    final status = switch (body['status']) {
      'spooled' => _Status.spooled,
      'failed' => _Status.failed,
      'uncertain' => _Status.uncertain,
      _ => throw const _Error(400, 'BAD_REQUEST', 'Status tidak dikenal.'),
    };
    if (job.station.owner.id != user.id ||
        job.claimToken == null ||
        job.claimToken != body['token']) {
      throw const _Error(403, 'NOT_ALLOWED', 'Bukan pekerjaan stasiun ini.');
    }
    job.station.lastSeen = DateTime.now();
    // Laporan terlambat tetap berguna untuk pekerjaan yang "perlu dicek".
    if (job.status == _Status.claimed || job.status == _Status.uncertain) {
      job
        ..status = status
        ..message = body['message'] as String?;
    }
    return ShareReply(200, _view(job));
  }

  /// Pemilik melihat kertasnya dan memutuskan pekerjaan yang tidak jelas.
  ShareReply _resolve(ShareUser user, String id, Map<String, Object?> body) {
    final job = _job(user, id);
    if (job.station.owner.id != user.id) {
      throw const _Error(403, 'NOT_ALLOWED', 'Hanya pemilik printer.');
    }
    if (job.status != _Status.uncertain || body['printed'] is! bool) {
      throw const _Error(409, 'NOT_UNCERTAIN', 'Pekerjaan tidak perlu dicek.');
    }
    final printed = body['printed']! as bool;
    job
      ..status = printed ? _Status.spooled : _Status.failed
      ..message = printed ? null : 'Tidak tercetak. Silakan kirim ulang.';
    return ShareReply(200, _view(job));
  }

  // --- Bantuan -------------------------------------------------------------

  /// Dihitung saat ada permintaan, jadi tidak perlu cron.
  void _sweep() {
    final now = DateTime.now();
    for (final job in _jobs.values) {
      if (job.status == _Status.waiting && now.difference(job.at) > jobExpiry) {
        job
          ..status = _Status.expired
          ..message = 'Stasiun tidak mengambilnya tepat waktu.';
      } else if (job.status == _Status.claimed &&
          now.difference(job.claimedAt!) > reportTimeout) {
        _markUncertain(job);
      }
    }
  }

  void _abandon(_Station station) {
    for (final job in _jobs.values) {
      if (job.station == station && job.status == _Status.claimed) {
        _markUncertain(job);
      }
    }
  }

  void _markUncertain(_Job job) => job
    ..status = _Status.uncertain
    ..message = 'Stasiun terputus. Cek kertas di printer.';

  bool _online(_Station s) =>
      DateTime.now().difference(s.lastSeen) < onlineWindow;

  void _wake(_Station station) {
    station.wake?.complete();
    station.wake = null;
  }

  void _requireToken(_Station station, Object? token) {
    if (token is! String || token.isEmpty || token != station.token) {
      throw const _Error(
        409,
        'STATION_TAKEN_OVER',
        'Stasiun ini dibuka di tempat lain atau sudah dihentikan.',
      );
    }
  }

  /// 404, bukan 403, agar orang luar tidak tahu stasiun atau pekerjaan itu ada.
  _Station _owned(ShareUser user, String id) {
    final station = _stations[id];
    if (station == null || station.owner.id != user.id) {
      throw const _Error(404, 'NOT_FOUND', 'Stasiun tidak ditemukan.');
    }
    return station;
  }

  _Job _job(ShareUser user, String id) {
    final job = _jobs[id];
    if (job == null ||
        (job.sender.id != user.id && job.station.owner.id != user.id)) {
      throw const _Error(404, 'NOT_FOUND', 'Pekerjaan tidak ditemukan.');
    }
    return job;
  }

  Map<String, Object?> _view(_Job job) => {
    'id': job.id,
    'stationId': job.station.id,
    'title': job.document.title,
    'sender': {'id': job.sender.id, 'name': job.sender.name},
    'copies': job.copies,
    'status': job.status.name,
    'message': job.message,
    'createdAt': job.at.toUtc().toIso8601String(),
  };

  static String _text(Map<String, Object?> body, String key) {
    final value = body[key];
    if (value is! String || value.trim().isEmpty || value.length > 200) {
      throw _Error(400, 'BAD_REQUEST', 'Kolom "$key" tidak ada atau salah.');
    }
    return value.trim();
  }

  static String _id() {
    final random = Random.secure();
    return base64Url.encode(List.generate(18, (_) => random.nextInt(256)));
  }
}
