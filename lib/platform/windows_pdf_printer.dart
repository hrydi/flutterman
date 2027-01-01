import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../core/printing/print_models.dart';
import '../core/printing/printer_backend.dart';

/// Mencetak PDF tanpa dialog di Windows (PDFium + GDI lewat paket `printing`).
Future<void> printPdfOnWindows(
  String printer,
  Uint8List pdf,
  String jobName, {
  required int copies,
  PaperSize? paper,
}) async {
  for (var copy = 0; copy < copies; copy++) {
    final bool accepted;
    try {
      accepted = await Printing.directPrintPdf(
        printer: Printer(url: printer, name: printer),
        onLayout: (_) => pdf,
        name: jobName,
        format: paper == null
            ? PdfPageFormat.a4
            : PdfPageFormat(
                paper.widthMm * PdfPageFormat.mm,
                paper.heightMm * PdfPageFormat.mm,
              ),
        dynamicLayout: false,
        usePrinterSettings: paper == null,
      );
    } catch (error) {
      throw PrinterException('PDF gagal dicetak.', detail: '$error');
    }
    if (!accepted) throw const PrinterException('Printer menolak PDF.');
  }
}
