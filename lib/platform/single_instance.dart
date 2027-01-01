import 'dart:async';
import 'dart:io';

/// Satu proses per pengguna, dijaga kunci berkas. Proses kedua meminta yang
/// pertama menampilkan jendelanya.
class SingleInstance {
  SingleInstance._(this._lock, this._folder);

  final RandomAccessFile _lock;
  final Directory _folder;
  StreamSubscription<FileSystemEvent>? _watcher;

  static const quitArgument = '--quit';

  static const _requestName = 'show.request';
  static const _quitName = 'quit.request';

  /// Null bila sudah ada proses lain yang berjalan.
  static Future<SingleInstance?> acquire(Directory folder) async {
    final instance = await _tryLock(folder);
    if (instance == null) await _request(folder, _requestName);
    return instance;
  }

  /// Meminta proses yang sedang berjalan keluar dengan rapi, lalu menunggunya.
  /// Dipakai installer.
  static Future<void> quitRunning(Directory folder) async {
    final idle = await _tryLock(folder);
    if (idle != null) return idle.release();
    await _request(folder, _quitName);
    final freed = await waitUntilFree(
      folder,
      timeout: const Duration(seconds: 10),
    );
    await freed?.release();
  }

  static Future<void> _request(Directory folder, String name) => File(
    '${folder.path}/$name',
  ).writeAsString('${DateTime.now().microsecondsSinceEpoch}', flush: true);

  /// Menunggu proses lain keluar. Null bila melewati [timeout].
  static Future<SingleInstance?> waitUntilFree(
    Directory folder, {
    required Duration timeout,
  }) async {
    final watch = Stopwatch()..start();
    while (watch.elapsed < timeout) {
      final instance = await _tryLock(folder);
      if (instance != null) return instance;
      await Future<void>.delayed(const Duration(milliseconds: 300));
    }
    return null;
  }

  static Future<SingleInstance?> _tryLock(Directory folder) async {
    await folder.create(recursive: true);
    final file = await File('${folder.path}/instance.lock')
        .open(mode: FileMode.write);
    try {
      await file.lock(FileLock.exclusive);
      return SingleInstance._(file, folder);
    } on FileSystemException {
      await file.close();
      return null;
    }
  }

  void listen({
    required void Function() onShow,
    required void Function() onQuit,
  }) {
    _watcher = _folder.watch().listen((event) {
      if (event.path.endsWith(_requestName)) onShow();
      if (event.path.endsWith(_quitName)) onQuit();
    });
  }

  Future<void> release() async {
    await _watcher?.cancel();
    await _lock.close();
  }
}
