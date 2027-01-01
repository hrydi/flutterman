import 'dart:typed_data';

import 'print_models.dart';

/// Kegagalan spooler.
class PrinterException implements Exception {
  const PrinterException(this.message, {this.detail});

  /// Dikirim ke situs, jadi tidak boleh memuat path atau keluaran sistem.
  final String message;

  /// Hanya untuk tampilan dan log di komputer ini.
  final String? detail;
  @override
  String toString() => message;
}

/// Akses ke spooler sistem operasi, selalu tanpa dialog cetak.
abstract interface class PrinterBackend {
  Future<List<PrinterInfo>> listPrinters();

  /// Kirim byte apa adanya (ESC/POS, ZPL, EPL, TSPL, PCL).
  Future<void> printRaw(String printer, Uint8List data, String jobName);

  /// [paper] null berarti memakai pengaturan bawaan printer.
  Future<void> printPdf(
    String printer,
    Uint8List pdf,
    String jobName, {
    required int copies,
    PaperSize? paper,
  });
}
