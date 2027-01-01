import 'dart:io';
import 'dart:typed_data';

import 'print_models.dart';
import 'printer_backend.dart';

typedef CommandRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

/// macOS dan Linux: lewat perintah CUPS `lp` dan `lpstat`.
class CupsPrinterBackend implements PrinterBackend {
  const CupsPrinterBackend({this.run = _run});

  final CommandRunner run;

  static Future<ProcessResult> _run(String executable, List<String> args) =>
      // LC_ALL=C: keluaran lpstat diurai, jadi bahasanya harus tetap.
      Process.run(executable, args, environment: const {'LC_ALL': 'C'});

  @override
  Future<List<PrinterInfo>> listPrinters() async {
    // Tanpa printer, lpstat keluar dengan kode 1; itu bukan kesalahan.
    final names = await _command('lpstat', ['-e']);
    final defaultOutput = await _command('lpstat', ['-d']);
    final stateOutput = await _command('lpstat', ['-p']);

    final defaultName = RegExp(r'destination: (\S+)')
        .firstMatch('${defaultOutput.stdout}')?[1];
    final states = <String, PrinterState>{
      for (final match in RegExp(
        r'^printer (\S+) (.*)$',
        multiLine: true,
      ).allMatches('${stateOutput.stdout}'))
        match[1]!: match[2]!.startsWith('disabled')
            ? PrinterState.paused
            : PrinterState.ready,
    };
    return [
      for (final line in '${names.stdout}'.split('\n'))
        if (line.trim() case final name when name.isNotEmpty)
          PrinterInfo(
            name: name,
            isDefault: name == defaultName,
            state: states[name] ?? PrinterState.unknown,
          ),
    ];
  }

  @override
  Future<void> printRaw(String printer, Uint8List data, String jobName) =>
      _print(data, ['-d', printer, '-t', jobName, '-o', 'raw']);

  @override
  Future<void> printPdf(
    String printer,
    Uint8List pdf,
    String jobName, {
    required int copies,
    PaperSize? paper,
  }) => _print(pdf, [
    '-d', printer, '-t', jobName, '-n', '$copies', //
    if (paper != null) ...[
      '-o',
      'media=Custom.${_mm(paper.widthMm)}x${_mm(paper.heightMm)}mm',
      '-o',
      'fit-to-page',
    ],
  ]);

  static String _mm(double value) => value.toStringAsFixed(1);

  Future<void> _print(Uint8List data, List<String> arguments) async {
    // createTemp membuat folder 0700, jadi pengguna lain tak bisa membacanya.
    final folder = await Directory.systemTemp.createTemp('flutterman_');
    try {
      final file = File('${folder.path}/job');
      await file.writeAsBytes(data, flush: true);
      final result = await _command('lp', [...arguments, '--', file.path]);
      if (result.exitCode != 0) {
        throw PrinterException(
          'Printer menolak dokumen.',
          detail: '${result.stderr}'.trim(),
        );
      }
    } finally {
      await folder.delete(recursive: true);
    }
  }

  Future<ProcessResult> _command(String executable, List<String> args) async {
    try {
      return await run(executable, args);
    } on ProcessException {
      throw PrinterException('CUPS ($executable) tidak terpasang.');
    }
  }
}
