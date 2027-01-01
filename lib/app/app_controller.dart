import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/printing/image_to_pdf.dart';
import '../core/printing/print_models.dart';
import '../core/printing/printer_backend.dart';
import '../core/protocol.dart';
import '../core/security/access_controller.dart';
import '../core/security/certificate.dart';
import '../core/settings.dart';
import '../platform/autostart.dart';
import 'bridge.dart';
import 'update_controller.dart';

class PendingApproval {
  PendingApproval(this.request);
  final ApprovalRequest request;
  final _result = Completer<Decision>();

  void answer(Decision decision) {
    if (!_result.isCompleted) _result.complete(decision);
  }
}

/// Status aplikasi untuk UI dan tray.
class AppController extends ChangeNotifier {
  AppController({required this.folder, required PrinterBackend backend}) {
    bridge = Bridge(
      folder: folder,
      backend: backend,
      prompt: _askUser,
      onChanged: notifyListeners,
    );
    updates = UpdateController(
      folder: Directory('${folder.path}/updates'),
      enabled: () => settings.checkUpdates,
      isBusy: () => bridge.printService.busy,
    )..addListener(notifyListeners);
  }

  /// Tanpa jawaban selama ini dianggap ditolak.
  static const approvalTimeout = Duration(minutes: 2);

  final Directory folder;
  late final Bridge bridge;
  late final UpdateController updates;

  /// Dipanggil saat dialog izin perlu dilihat pengguna.
  VoidCallback? onApprovalNeeded;

  final List<PendingApproval> _approvals = [];
  List<PrinterInfo> printers = const [];
  String? printerError;
  String? serverError;
  bool _refreshing = false;

  PendingApproval? get currentApproval => _approvals.firstOrNull;
  bool get running => bridge.server.running;
  Settings get settings => bridge.settings.value;

  String get statusLabel {
    if (serverError != null) return 'Gagal berjalan';
    if (!running) return 'Layanan dijeda';
    final count = bridge.server.sessions.length;
    return count == 0 ? 'Siap, menunggu situs' : '$count sesi terhubung';
  }

  Future<void> start() async {
    serverError = null;
    try {
      await bridge.start();
    } catch (error) {
      serverError = '$error';
    }
    notifyListeners();
  }

  Future<void> stop() async {
    await bridge.stop();
    notifyListeners();
  }

  Future<void> toggle() => running ? stop() : start();

  Future<void> refreshPrinters() async {
    if (_refreshing) return;
    _refreshing = true;
    try {
      printers = await bridge.printService.listPrinters();
      printerError = null;
    } catch (error) {
      printerError = '$error';
    } finally {
      _refreshing = false;
      notifyListeners();
    }
  }

  Future<void> setDefaultPrinter(String name) async {
    await bridge.saveSettings(settings.copyWith(defaultPrinter: () => name));
    await refreshPrinters();
  }

  Future<void> printTestPage(String printer) async {
    final pdf = await buildTestPage(printer);
    await bridge.printService.submit(
      PrintRequest(
        items: [PrintItem(ContentType.pdf, pdf)],
        printer: printer,
        jobName: 'Cetak uji',
      ),
      source: 'Aplikasi ini',
    );
  }

  Future<BridgeCertificate> importCertificate(String path) async {
    final file = File(path);
    if (await file.length() > 64 * 1024) {
      throw const BridgeException(
        ErrorCode.certificateInvalid,
        'Berkas terlalu besar untuk sebuah sertifikat.',
      );
    }
    return BridgeCertificate.parse(
      String.fromCharCodes(await file.readAsBytes()),
    );
  }

  Future<void> setLaunchAtLogin(bool enabled) async {
    await Autostart.set(enabled);
    await bridge.saveSettings(settings.copyWith(launchAtLogin: enabled));
    notifyListeners();
  }

  /// Menyimpan; layanan dimulai ulang hanya bila [restart].
  Future<void> saveSettings(Settings value, {bool restart = false}) async {
    await bridge.saveSettings(value);
    if (restart && running) {
      await stop();
      await start();
    }
    notifyListeners();
  }

  Future<Decision> _askUser(
    ApprovalRequest request,
    Future<void> cancelled,
  ) async {
    final approval = PendingApproval(request);
    _approvals.add(approval);
    notifyListeners();
    onApprovalNeeded?.call();
    final timer = Timer(approvalTimeout, () => approval.answer(Decision.deny));
    unawaited(cancelled.then((_) => approval.answer(Decision.deny)));
    try {
      return await approval._result.future;
    } finally {
      timer.cancel();
      _approvals.remove(approval);
      notifyListeners();
    }
  }
}
