import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterman/core/printing/cups_backend.dart';
import 'package:flutterman/core/printing/image_to_pdf.dart';
import 'package:flutterman/core/printing/print_models.dart';
import 'package:flutterman/core/printing/printer_backend.dart';
import 'package:flutterman/core/printing/windows_backend.dart';
import 'package:image/image.dart' as img;

void main() {
  group('CUPS', () {
    late List<List<String>> calls;
    Future<ProcessResult> run(String executable, List<String> args) async {
      calls.add([executable, ...args]);
      final output = switch (args.first) {
        '-e' => 'Kasir\nLabel_Gudang\n',
        '-d' => 'system default destination: Label_Gudang\n',
        '-p' =>
          'printer Kasir disabled since Mon -\n'
              'printer Label_Gudang is idle.  enabled since Mon\n',
        _ => '',
      };
      return ProcessResult(0, 0, output, '');
    }

    setUp(() => calls = []);

    test('mengurai daftar, default, dan status', () async {
      final printers = await CupsPrinterBackend(run: run).listPrinters();
      expect(
        [for (final p in printers) (p.name, p.isDefault, p.state)],
        [
          ('Kasir', false, PrinterState.paused),
          ('Label_Gudang', true, PrinterState.ready),
        ],
      );
    });

    test('menyusun perintah lp dan menghapus berkas sementara', () async {
      await CupsPrinterBackend(run: run).printPdf(
        'Kasir',
        Uint8List.fromList([1]),
        'Nota',
        copies: 2,
        paper: const PaperSize(80, 200),
      );
      final call = calls.single;
      expect(call.take(7), ['lp', '-d', 'Kasir', '-t', 'Nota', '-n', '2']);
      expect(call, contains('media=Custom.80.0x200.0mm'));
      expect(File(call.last).existsSync(), isFalse);
    });
  });

  group('Windows winspool', () {
    final backend = WindowsPrinterBackend(
      pdfPrinter: (_, _, _, {required copies, paper}) async {},
    );

    test('daftar printer sama dengan yang dilaporkan Windows', () async {
      final result = await Process.run('powershell', [
        '-NoProfile',
        '-Command',
        'Get-CimInstance Win32_Printer | ForEach-Object Name',
      ]);
      final expected = '${result.stdout}'
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty);
      final printers = await backend.listPrinters();
      expect(printers.map((p) => p.name), unorderedEquals(expected));
    });

    test('printer yang tidak ada menghasilkan kesalahan jelas', () {
      expect(
        backend.printRaw('Tidak Ada 123', Uint8List(1), 'x'),
        throwsA(isA<PrinterException>()),
      );
    });
  }, skip: Platform.isWindows ? false : 'Hanya Windows');

  test('gambar menjadi PDF', () async {
    final png = img.encodePng(img.Image(width: 20, height: 10));
    final pdf = await imageToPdf(png, const PaperSize(100, 50));
    expect(String.fromCharCodes(pdf.take(4)), '%PDF');
  });
}
