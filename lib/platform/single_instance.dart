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
    await folder.create(recursive: true);
    final file = await File('${folder.path}/instance.lock')
        .open(mode: FileMode.write);
    try {
      await file.lock(FileLock.exclusive);
      return SingleInstance._(file, folder);
    } on FileSystemException {
      await file.close();
      await File(
        '${folder.path}/$_requestName',
      ).writeAsString('${DateTime.now().microsecondsSinceEpoch}', flush: true);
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
