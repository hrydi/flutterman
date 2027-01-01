import 'dart:convert';
import 'dart:io';

/// Catatan keamanan JSONL. Isi dokumen tidak pernah dicatat.
class AuditLog {
  AuditLog(this.file, {this.maxBytes = 5 * 1024 * 1024});

  final File file;
  final int maxBytes;
  Future<void> _pending = Future.value();

  void record(String event, [Map<String, Object?> details = const {}]) {
    final line = jsonEncode({
      'time': DateTime.now().toUtc().toIso8601String(),
      'event': event,
      ...details,
    });
    _pending = _pending.then((_) => _append(line)).catchError((Object e) {
      stderr.writeln('Gagal menulis audit log: $e');
    });
  }

  Future<void> flush() => _pending;

  Future<void> _append(String line) async {
    await file.parent.create(recursive: true);
    if (await file.exists() && await file.length() > maxBytes) {
      final old = File('${file.path}.1');
      if (await old.exists()) await old.delete();
      await file.rename(old.path);
    }
    await file.writeAsString('$line\n', mode: FileMode.append);
  }
}
