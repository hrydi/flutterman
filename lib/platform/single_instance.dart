import 'dart:async';
import 'dart:io';

/// Satu proses per pengguna, dijaga kunci berkas. Proses kedua meminta yang
/// pertama menampilkan jendelanya.
class SingleInstance {
  SingleInstance._(this._lock, this._folder);

  final RandomAccessFile _lock;
  final Directory _folder;
  StreamSubscription<FileSystemEvent>? _watcher;

  static const _requestName = 'show.request';

  /// Null bila sudah ada proses lain yang berjalan.
  static Future<SingleInstance?> acquire(Directory folder) async {
    final instance = await _tryLock(folder);
    if (instance == null) {
      await File(
        '${folder.path}/$_requestName',
      ).writeAsString('${DateTime.now().microsecondsSinceEpoch}', flush: true);
    }
    return instance;
  }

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

  void onShowRequested(void Function() callback) {
    _watcher = _folder.watch().listen((event) {
      if (event.path.endsWith(_requestName)) callback();
    });
  }

  Future<void> release() async {
    await _watcher?.cancel();
    await _lock.close();
  }
}
