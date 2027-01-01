// Inti Flutterman tanpa UI, untuk mengembangkan sisi web.
// Semua situs otomatis diizinkan, TETAPI hasil cetak hanya ditulis ke folder
// build/dev_prints; printer sungguhan tidak pernah disentuh.
// Jalankan: dart run tool/dev_bridge.dart
import 'dart:io';
import 'dart:typed_data';

import 'package:flutterman/app/bridge.dart';
import 'package:flutterman/core/printing/print_models.dart';
import 'package:flutterman/core/printing/printer_backend.dart';
import 'package:flutterman/core/security/access_controller.dart';

Future<void> main() async {
  final output = Directory('build/dev_prints')..createSync(recursive: true);
  final bridge = Bridge(
    folder: Directory('build/dev_bridge'),
    backend: _FolderPrinter(output),
    prompt: (request, _) async {
      stdout.writeln(
        'Izin otomatis: ${request.origin} (${request.certificate.subject}, '
        '${request.trusted ? 'tepercaya' : 'tidak tepercaya'})',
      );
      return Decision.allowOnce;
    },
    onChanged: () {},
  );
  await bridge.start();
  stdout.writeln('Bridge: ${bridge.server.url}, hasil di ${output.path}');
}

class _FolderPrinter implements PrinterBackend {
  _FolderPrinter(this.output);
  final Directory output;

  @override
  Future<List<PrinterInfo>> listPrinters() async => const [
    PrinterInfo(
      name: 'Folder (pengembangan)',
      isDefault: true,
      state: PrinterState.ready,
    ),
  ];

  @override
  Future<void> printRaw(String printer, Uint8List data, String jobName) =>
      _write(data, 'raw');

  @override
  Future<void> printPdf(
    String printer,
    Uint8List pdf,
    String jobName, {
    required int copies,
    PaperSize? paper,
  }) => _write(pdf, 'pdf');

  Future<void> _write(Uint8List data, String extension) async {
    final name = '${DateTime.now().microsecondsSinceEpoch}.$extension';
    await File('${output.path}/$name').writeAsBytes(data);
    stdout.writeln('Tercetak: $name (${data.length} byte)');
  }
}
