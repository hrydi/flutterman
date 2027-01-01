import 'dart:async';
import 'dart:typed_data';

import '../audit_log.dart';
import '../protocol.dart';
import 'image_to_pdf.dart';
import 'print_models.dart';
import 'printer_backend.dart';

/// Antrean cetak: satu pekerjaan sekaligus untuk tiap printer.
class PrintService {
  PrintService({
    required this.backend,
    required this.audit,
    required this.preferredPrinter,
    required this.onChanged,
  });

  static const _historyLimit = 200;

  /// Dokumen yang boleh menunggu di memori, gabungan semua situs.
  static const maxPendingBytes = 256 * 1024 * 1024;

  final PrinterBackend backend;
  final AuditLog audit;
  final String? Function() preferredPrinter;
  final void Function() onChanged;

  final List<PrintJob> _history = [];
  final Map<String, Future<void>> _tails = {};
  int _nextId = 1;
  int _pendingBytes = 0;

  /// True selama ada dokumen yang belum diterima spooler.
  bool get busy => _pendingBytes > 0;

  /// Terbaru lebih dulu.
  List<PrintJob> get history => List.unmodifiable(_history);

  /// Daftar printer; pilihan pengguna di aplikasi mengalahkan default sistem.
  Future<List<PrinterInfo>> listPrinters() async {
    final printers = await backend.listPrinters();
    final preferred = preferredPrinter();
    if (!printers.any((p) => p.name == preferred)) return printers;
    return [for (final p in printers) p.withDefault(p.name == preferred)];
  }

  /// Selesai setelah pekerjaan diterima spooler.
  Future<PrintJob> submit(
    PrintRequest request, {
    required String source,
  }) async {
    final size = request.byteCount;
    if (_pendingBytes + size > maxPendingBytes) {
      throw const BridgeException(
        ErrorCode.busy,
        'Terlalu banyak dokumen menunggu dicetak.',
      );
    }
    _pendingBytes += size;
    try {
      return await _submit(request, source);
    } finally {
      _pendingBytes -= size;
    }
  }

  Future<PrintJob> _submit(PrintRequest request, String source) async {
    final printers = await listPrinters();
    // Nama wajib cocok persis dengan printer terpasang; nama bebas dari situs
    // tidak pernah diteruskan ke sistem operasi.
    final target = printers
        .where(
          (p) =>
              request.printer == null ? p.isDefault : p.name == request.printer,
        )
        .firstOrNull;
    if (target == null) {
      throw BridgeException(
        ErrorCode.printerNotFound,
        request.printer == null
            ? 'Belum ada printer default.'
            : 'Printer tidak ditemukan.',
      );
    }

    final job = PrintJob(
      id: '${_nextId++}',
      name: request.jobName,
      printer: target.name,
      source: source,
      createdAt: DateTime.now(),
    );
    _history.insert(0, job);
    if (_history.length > _historyLimit) _history.removeLast();
    onChanged();

    final previous = _tails[target.name] ?? Future<void>.value();
    final current = previous.then((_) => _execute(job, request));
    _tails[target.name] = current;
    await current;
    if (identical(_tails[target.name], current)) _tails.remove(target.name);

    if (job.status == JobStatus.failed) {
      throw BridgeException(ErrorCode.printFailed, job.error!);
    }
    return job;
  }

  void clearHistory() {
    _history.removeWhere(
      (j) => j.status == JobStatus.spooled || j.status == JobStatus.failed,
    );
    onChanged();
  }

  /// Tidak pernah melempar: hasilnya dicatat di [job].
  Future<void> _execute(PrintJob job, PrintRequest request) async {
    job.status = JobStatus.printing;
    onChanged();
    try {
      final onlyRaw = request.items.every((i) => i.type == ContentType.raw);
      if (onlyRaw) {
        // Satu dokumen agar tidak disela pekerjaan dari aplikasi lain.
        final data = BytesBuilder(copy: false);
        for (var copy = 0; copy < request.copies; copy++) {
          for (final item in request.items) {
            data.add(item.data);
          }
        }
        await backend.printRaw(job.printer, data.takeBytes(), job.name);
      } else {
        for (final item in request.items) {
          await _printItem(job, request, item);
        }
      }
      job.status = JobStatus.spooled;
    } on PrinterException catch (error) {
      job
        ..status = JobStatus.failed
        ..error = error.message
        ..errorDetail = error.detail;
    } on BridgeException catch (error) {
      job
        ..status = JobStatus.failed
        ..error = error.message;
    } catch (error) {
      audit.record('print.exception', {'job': job.id, 'detail': '$error'});
      job
        ..status = JobStatus.failed
        ..error = 'Dokumen tidak bisa dicetak.';
    }
    audit.record('print.${job.status.name}', {
      'job': job.id,
      'origin': job.source,
      'printer': job.printer,
      'name': job.name,
      'copies': request.copies,
      'bytes': request.byteCount,
      'error': ?job.error,
      'detail': ?job.errorDetail,
    });
    onChanged();
  }

  Future<void> _printItem(
    PrintJob job,
    PrintRequest request,
    PrintItem item,
  ) async {
    if (item.type == ContentType.raw) {
      for (var copy = 0; copy < request.copies; copy++) {
        await backend.printRaw(job.printer, item.data, job.name);
      }
      return;
    }
    final pdf = item.type == ContentType.image
        ? await imageToPdf(item.data, request.paper)
        : item.data;
    await backend.printPdf(
      job.printer,
      pdf,
      job.name,
      copies: request.copies,
      paper: request.paper,
    );
  }
}
