import 'dart:typed_data';

import 'print_models.dart';

/// Kegagalan spooler dengan pesan yang layak ditampilkan.
class PrinterException implements Exception {
  const PrinterException(this.message);
  final String message;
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
