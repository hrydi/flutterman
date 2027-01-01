import 'dart:typed_data';

import '../protocol.dart';
import '../security/certificate.dart';

enum PrinterState { ready, paused, offline, error, unknown }

class PrinterInfo {
  const PrinterInfo({
    required this.name,
    this.driver = '',
    this.isDefault = false,
    this.state = PrinterState.unknown,
    this.interactive = false,
  });

  final String name;
  final String driver;
  final bool isDefault;
  final PrinterState state;

  /// Driver membuka dialog sendiri (mis. Microsoft Print to PDF), jadi tidak
  /// bisa benar-benar silent.
  final bool interactive;

  PrinterInfo withDefault(bool value) => PrinterInfo(
    name: name,
    driver: driver,
    isDefault: value,
    state: state,
    interactive: interactive,
  );

  Map<String, Object?> toJson() => {
    'name': name,
    'driver': driver,
    'isDefault': isDefault,
    'state': state.name,
    'interactive': interactive,
  };
}

enum ContentType { raw, pdf, image }

class PrintItem {
  const PrintItem(this.type, this.data);
  final ContentType type;
  final Uint8List data;
}

/// Ukuran kertas dalam milimeter.
class PaperSize {
  const PaperSize(this.widthMm, this.heightMm);
  final double widthMm;
  final double heightMm;
}

class PrintRequest {
  const PrintRequest({
    required this.items,
    this.printer,
    this.jobName = 'Flutterman',
    this.copies = 1,
    this.paper,
  });

  factory PrintRequest.parse(JsonMap params, List<Uint8List> attachments) {
    final copies = params.optional<int>('copies') ?? 1;
    if (copies < 1 || copies > 100) throw _bad('"copies" harus 1 sampai 100.');

    PaperSize? paper;
    if (params.object('paper') case final size?) {
      final width = size.require<num>('widthMm').toDouble();
      final height = size.require<num>('heightMm').toDouble();
      bool valid(double v) => v >= 10 && v <= 3000;
      if (!valid(width) || !valid(height)) {
        throw _bad('Ukuran kertas harus 10 sampai 3000 mm.');
      }
      paper = PaperSize(width, height);
    }

    final items = <PrintItem>[];
    for (final raw in params.require<List<Object?>>('items')) {
      if (raw is! Map<String, Object?>) throw _bad('Isi "items" salah.');
      final item = JsonMap(raw);
      final type = ContentType.values.asNameMap()[item['type']];
      if (type == null) throw _bad('"type" harus raw, pdf, atau image.');
      final index = item.require<int>('attachment');
      if (index < 0 || index >= attachments.length) {
        throw _bad('Lampiran nomor $index tidak ada.');
      }
      final data = attachments[index];
      _checkContent(type, data);
      items.add(PrintItem(type, data));
    }
    if (items.isEmpty) throw _bad('Tidak ada yang dicetak.');

    final rawBytes = items
        .where((i) => i.type == ContentType.raw)
        .fold<int>(0, (sum, i) => sum + i.data.length);
    if (rawBytes * copies > maxRawBytes) {
      throw _bad('Data raw dikali jumlah salinan melebihi 64 MB.');
    }

    final name = sanitizeText(params.optional<String>('jobName') ?? '');
    return PrintRequest(
      items: items,
      printer: params.optional<String>('printer'),
      jobName: name.isEmpty ? 'Flutterman' : name,
      copies: copies,
      paper: paper,
    );
  }

  /// Mencegah salinan melipatgandakan pemakaian memori.
  static const maxRawBytes = 64 * 1024 * 1024;

  int get byteCount => items.fold(0, (sum, i) => sum + i.data.length);

  final List<PrintItem> items;
  final String? printer;
  final String jobName;
  final int copies;
  final PaperSize? paper;

  static void _checkContent(ContentType type, Uint8List data) {
    bool startsWith(List<int> magic) =>
        data.length >= magic.length &&
        Iterable<int>.generate(magic.length).every((i) => data[i] == magic[i]);
    final valid = switch (type) {
      ContentType.raw => data.isNotEmpty,
      ContentType.pdf => startsWith(const [0x25, 0x50, 0x44, 0x46]),
      ContentType.image =>
        startsWith(const [0x89, 0x50, 0x4e, 0x47]) ||
            startsWith(const [0xff, 0xd8, 0xff]),
    };
    if (!valid) throw _bad('Data ${type.name} kosong atau formatnya salah.');
  }

  static BridgeException _bad(String message) =>
      BridgeException(ErrorCode.badRequest, message);
}

enum JobStatus { queued, printing, spooled, failed }

class PrintJob {
  PrintJob({
    required this.id,
    required this.name,
    required this.printer,
    required this.source,
    required this.createdAt,
  });

  final String id;
  final String name;
  final String printer;
  final String source;
  final DateTime createdAt;
  JobStatus status = JobStatus.queued;
  String? error;

  /// Rincian teknis, tidak dikirim ke situs.
  String? errorDetail;
}
