import 'dart:isolate';
import 'dart:typed_data';

import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'image_guard.dart';
import 'print_models.dart';

/// Gambar PNG/JPEG satu halaman, diperkecil agar muat. Default kertas A4.
Future<Uint8List> imageToPdf(Uint8List image, PaperSize? paper) =>
    Isolate.run(() {
      final safe = guardImage(image);
      final format = paper == null
          ? PdfPageFormat.a4
          : PdfPageFormat(
              paper.widthMm * PdfPageFormat.mm,
              paper.heightMm * PdfPageFormat.mm,
            );
      final document = pw.Document()
        ..addPage(
          pw.Page(
            pageFormat: format,
            margin: pw.EdgeInsets.zero,
            build: (_) => pw.Center(
              child: pw.Image(pw.MemoryImage(safe), fit: pw.BoxFit.contain),
            ),
          ),
        );
      return document.save();
    });

/// Halaman uji yang dicetak dari aplikasi.
Future<Uint8List> buildTestPage(String printer) {
  final document = pw.Document()
    ..addPage(
      pw.Page(
        pageFormat: const PdfPageFormat(
          72 * PdfPageFormat.mm,
          60 * PdfPageFormat.mm,
          marginAll: 4 * PdfPageFormat.mm,
        ),
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Text('Flutterman', style: const pw.TextStyle(fontSize: 16)),
            pw.SizedBox(height: 6),
            pw.Text('Cetak uji berhasil.'),
            pw.Text(
              printer.replaceAll(RegExp(r'[^\x20-\x7e]'), '?'),
              style: const pw.TextStyle(fontSize: 8),
            ),
            pw.Text(
              DateTime.now().toString().split('.').first,
              style: const pw.TextStyle(fontSize: 8),
            ),
          ],
        ),
      ),
    );
  return document.save();
}
