import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../system_path.dart';
import 'print_models.dart';
import 'printer_backend.dart';

typedef PdfPrinter = Future<void> Function(
  String printer,
  Uint8List pdf,
  String jobName, {
  required int copies,
  PaperSize? paper,
});

/// Windows: RAW langsung ke winspool, PDF lewat renderer yang disuntikkan.
class WindowsPrinterBackend implements PrinterBackend {
  const WindowsPrinterBackend({required this.pdfPrinter});

  final PdfPrinter pdfPrinter;

  // Spooler bisa lambat untuk printer jaringan, jadi panggil di isolate lain.
  @override
  Future<List<PrinterInfo>> listPrinters() =>
      Isolate.run(() => _Winspool().listPrinters());

  @override
  Future<void> printRaw(String printer, Uint8List data, String jobName) =>
      Isolate.run(() => _Winspool().writeRaw(printer, data, jobName));

  @override
  Future<void> printPdf(
    String printer,
    Uint8List pdf,
    String jobName, {
    required int copies,
    PaperSize? paper,
  }) => pdfPrinter(printer, pdf, jobName, copies: copies, paper: paper);
}

final class _PrinterInfo2 extends Struct {
  external Pointer<Utf16> serverName;
  external Pointer<Utf16> printerName;
  external Pointer<Utf16> shareName;
  external Pointer<Utf16> portName;
  external Pointer<Utf16> driverName;
  external Pointer<Utf16> comment;
  external Pointer<Utf16> location;
  external Pointer<Void> devMode;
  external Pointer<Utf16> sepFile;
  external Pointer<Utf16> printProcessor;
  external Pointer<Utf16> datatype;
  external Pointer<Utf16> parameters;
  external Pointer<Void> securityDescriptor;
  @Uint32()
  external int attributes;
  @Uint32()
  external int priority;
  @Uint32()
  external int defaultPriority;
  @Uint32()
  external int startTime;
  @Uint32()
  external int untilTime;
  @Uint32()
  external int status;
  @Uint32()
  external int jobs;
  @Uint32()
  external int averagePpm;
}

final class _DocInfo1 extends Struct {
  external Pointer<Utf16> docName;
  external Pointer<Utf16> outputFile;
  external Pointer<Utf16> datatype;
}

typedef _HandleNative = Int32 Function(IntPtr);
typedef _HandleDart = int Function(int);

class _Winspool {
  static final _spool = DynamicLibrary.open(systemPath('winspool.drv'));

  static final _enumPrinters = _spool
      .lookupFunction<
        Int32 Function(
          Uint32,
          Pointer<Utf16>,
          Uint32,
          Pointer<Uint8>,
          Uint32,
          Pointer<Uint32>,
          Pointer<Uint32>,
        ),
        int Function(
          int,
          Pointer<Utf16>,
          int,
          Pointer<Uint8>,
          int,
          Pointer<Uint32>,
          Pointer<Uint32>,
        )
      >('EnumPrintersW');
  static final _getDefaultPrinter = _spool
      .lookupFunction<
        Int32 Function(Pointer<Utf16>, Pointer<Uint32>),
        int Function(Pointer<Utf16>, Pointer<Uint32>)
      >('GetDefaultPrinterW');
  static final _openPrinter = _spool
      .lookupFunction<
        Int32 Function(Pointer<Utf16>, Pointer<IntPtr>, Pointer<Void>),
        int Function(Pointer<Utf16>, Pointer<IntPtr>, Pointer<Void>)
      >('OpenPrinterW');
  static final _getPrinterDriver = _spool
      .lookupFunction<
        Int32 Function(
          IntPtr,
          Pointer<Utf16>,
          Uint32,
          Pointer<Uint8>,
          Uint32,
          Pointer<Uint32>,
        ),
        int Function(
          int,
          Pointer<Utf16>,
          int,
          Pointer<Uint8>,
          int,
          Pointer<Uint32>,
        )
      >('GetPrinterDriverW');
  static final _startDoc = _spool
      .lookupFunction<
        Uint32 Function(IntPtr, Uint32, Pointer<_DocInfo1>),
        int Function(int, int, Pointer<_DocInfo1>)
      >('StartDocPrinterW');
  static final _write = _spool
      .lookupFunction<
        Int32 Function(IntPtr, Pointer<Uint8>, Uint32, Pointer<Uint32>),
        int Function(int, Pointer<Uint8>, int, Pointer<Uint32>)
      >('WritePrinter');
  static final _startPage = _spool.lookupFunction<_HandleNative, _HandleDart>(
    'StartPagePrinter',
  );
  static final _endPage = _spool.lookupFunction<_HandleNative, _HandleDart>(
    'EndPagePrinter',
  );
  static final _endDoc = _spool.lookupFunction<_HandleNative, _HandleDart>(
    'EndDocPrinter',
  );
  static final _abort = _spool.lookupFunction<_HandleNative, _HandleDart>(
    'AbortPrinter',
  );
  static final _close = _spool.lookupFunction<_HandleNative, _HandleDart>(
    'ClosePrinter',
  );

  static const _enumLocalAndConnections = 0x2 | 0x4;

  List<PrinterInfo> listPrinters() => using((arena) {
    final needed = arena<Uint32>();
    final count = arena<Uint32>();
    _enumPrinters(
      _enumLocalAndConnections,
      nullptr,
      2,
      nullptr,
      0,
      needed,
      count,
    );
    if (needed.value == 0) return const [];

    final size = needed.value;
    final buffer = arena<Uint8>(size);
    if (_enumPrinters(
          _enumLocalAndConnections,
          nullptr,
          2,
          buffer,
          size,
          needed,
          count,
        ) ==
        0) {
      throw const PrinterException('Windows tidak memberikan daftar printer.');
    }
    final defaultName = _defaultPrinter(arena);
    final entries = buffer.cast<_PrinterInfo2>();
    return [
      for (var i = 0; i < count.value; i++) _toInfo(entries[i], defaultName),
    ];
  });

  void writeRaw(String printer, Uint8List data, String jobName) =>
      using((arena) {
        final handlePointer = arena<IntPtr>();
        final name = printer.toNativeUtf16(allocator: arena);
        if (_openPrinter(name, handlePointer, nullptr) == 0) {
          throw const PrinterException('Printer tidak bisa dibuka.');
        }
        final handle = handlePointer.value;
        try {
          final document = arena<_DocInfo1>();
          document.ref
            ..docName = jobName.toNativeUtf16(allocator: arena)
            ..outputFile = nullptr
            ..datatype = _rawDatatype(
              handle,
              arena,
            ).toNativeUtf16(allocator: arena);
          if (_startDoc(handle, 1, document) == 0) {
            throw const PrinterException('Spooler menolak dokumen RAW.');
          }
          if (!_writePage(handle, data, arena) || _endDoc(handle) == 0) {
            // Jangan biarkan label/struk setengah jadi tercetak.
            _abort(handle);
            throw const PrinterException('Gagal mengirim data ke printer.');
          }
        } finally {
          _close(handle);
        }
      });

  bool _writePage(int handle, Uint8List data, Arena arena) {
    if (_startPage(handle) == 0) return false;
    final buffer = arena<Uint8>(data.length);
    buffer.asTypedList(data.length).setAll(0, data);
    final written = arena<Uint32>();
    var offset = 0;
    while (offset < data.length) {
      final ok = _write(handle, buffer + offset, data.length - offset, written);
      if (ok == 0 || written.value == 0) return false;
      offset += written.value;
    }
    return _endPage(handle) != 0;
  }

  /// Driver tipe 4 (berbasis XPS) butuh XPS_PASS agar byte tidak diubah.
  String _rawDatatype(int handle, Arena arena) {
    final needed = arena<Uint32>();
    _getPrinterDriver(handle, nullptr, 2, nullptr, 0, needed);
    final size = needed.value;
    if (size == 0) return 'RAW';
    final buffer = arena<Uint8>(size);
    final ok = _getPrinterDriver(handle, nullptr, 2, buffer, size, needed);
    // Kolom pertama DRIVER_INFO_2 adalah cVersion.
    return ok != 0 && buffer.cast<Uint32>().value >= 4 ? 'XPS_PASS' : 'RAW';
  }

  String? _defaultPrinter(Arena arena) {
    final length = arena<Uint32>();
    _getDefaultPrinter(nullptr, length);
    if (length.value == 0) return null;
    final buffer = arena<Uint16>(length.value).cast<Utf16>();
    return _getDefaultPrinter(buffer, length) == 0
        ? null
        : buffer.toDartString();
  }

  PrinterInfo _toInfo(_PrinterInfo2 info, String? defaultName) {
    String text(Pointer<Utf16> p) => p == nullptr ? '' : p.toDartString();
    final name = text(info.printerName);
    return PrinterInfo(
      name: name,
      driver: text(info.driverName),
      isDefault: name == defaultName,
      state: _state(info.status, info.attributes),
      interactive: text(info.portName).toUpperCase() == 'PORTPROMPT:',
    );
  }

  static PrinterState _state(int status, int attributes) {
    const paused = 0x1;
    const offline = 0x80;
    const workOffline = 0x400;
    // ERROR, PAPER_JAM, PAPER_OUT, PAPER_PROBLEM, NOT_AVAILABLE, NO_TONER,
    // USER_INTERVENTION, DOOR_OPEN.
    const errors =
        0x2 | 0x8 | 0x10 | 0x40 | 0x1000 | 0x40000 | 0x100000 | 0x400000;
    if (status & offline != 0 || attributes & workOffline != 0) {
      return PrinterState.offline;
    }
    if (status & errors != 0) return PrinterState.error;
    if (status & paused != 0) return PrinterState.paused;
    return PrinterState.ready;
  }
}
