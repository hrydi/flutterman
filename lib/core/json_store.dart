import 'dart:convert';
import 'dart:io';

/// Berkas JSON yang ditulis secara atomik (tulis ke .tmp lalu rename).
class JsonStore {
  JsonStore(this.file);

  final File file;
  Future<void> _pending = Future.value();

  Map<String, Object?> readSync() {
    if (!file.existsSync()) return {};
    try {
      final value = jsonDecode(file.readAsStringSync());
      if (value is Map<String, Object?>) return value;
    } on FormatException {
      // Simpan salinan berkas rusak agar bisa diperiksa, lalu mulai bersih.
      file.copySync('${file.path}.corrupt');
    }
    return {};
  }

  Future<void> write(Map<String, Object?> data) {
    final text = const JsonEncoder.withIndent('  ').convert(data);
    final next = _pending.then((_) async {
      await file.parent.create(recursive: true);
      final tmp = File('${file.path}.tmp');
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(file.path);
    });
    // Kegagalan satu penulisan tidak boleh menghentikan penulisan berikutnya.
    _pending = next.catchError((_) {});
    return next;
  }
}
