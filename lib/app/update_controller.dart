import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../core/update/update_client.dart';
import '../core/update/update_installer.dart';
import '../core/update/update_manifest.dart';
import '../platform/update_launcher.dart';

enum UpdateStep { idle, checking, downloading, installing }

/// Pemeriksaan harian dan pemasangan satu klik.
class UpdateController extends ChangeNotifier {
  UpdateController({
    required this.folder,
    required this.enabled,
    required this.isBusy,
    UpdateClient? client,
  }) : client = client ?? UpdateClient();

  static const _firstCheck = Duration(seconds: 30);
  static const _interval = Duration(hours: 24);

  /// Folder kerja untuk unduhan; dikosongkan tiap aplikasi dibuka.
  final Directory folder;
  final bool Function() enabled;

  /// True selama ada dokumen yang belum selesai dicetak.
  final bool Function() isBusy;
  final UpdateClient client;

  /// Menutup aplikasi dengan rapi setelah versi baru mengambil alih.
  Future<void> Function()? onReadyToQuit;

  UpdateManifest? available;
  UpdateStep step = UpdateStep.idle;
  double progress = 0;
  String? error;

  /// True bila pemeriksaan terakhir berhasil dan tidak ada yang baru.
  bool upToDate = false;
  Timer? _timer;

  void start({bool previousFailed = false}) {
    if (previousFailed) {
      error = 'Pembaruan gagal dipasang. Versi lama tetap dipakai.';
    }
    unawaited(_cleanUp());
    _timer = Timer(_firstCheck, _scheduled);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _scheduled() async {
    _timer = Timer(_interval, _scheduled);
    // Kegagalan pemeriksaan otomatis (mis. sedang offline) tidak ditampilkan.
    if (enabled()) await check(quiet: true);
  }

  Future<void> check({bool quiet = false}) async {
    if (step != UpdateStep.idle) return;
    _set(UpdateStep.checking);
    try {
      available = await client.check();
      upToDate = available == null;
      if (!quiet || available != null) error = null;
    } on UpdateException catch (e) {
      if (!quiet) error = e.message;
    } finally {
      _set(UpdateStep.idle);
    }
  }

  Future<void> install() async {
    final update = available;
    if (update == null || step != UpdateStep.idle) return;
    error = null;
    progress = 0;
    _set(UpdateStep.downloading);
    try {
      final obstacle = await InstallLayout.current().whyNotUpdatable();
      if (obstacle != null) {
        throw UpdateException('$obstacle Unduh dan pasang secara manual.');
      }
      final archive = await client.download(
        update,
        folder,
        onProgress: (value) {
          // Cukup per satu persen; notifikasi tiap potongan membebani UI.
          if (value - progress < 0.01 && value < 1) return;
          progress = value;
          notifyListeners();
        },
      );
      _set(UpdateStep.installing);
      final package = await extractPackage(
        archive,
        Directory('${folder.path}/package'),
      );
      while (isBusy()) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      await UpdateLauncher.handOver(package);
      await onReadyToQuit?.call();
    } on UpdateException catch (e) {
      error = e.message;
      _set(UpdateStep.idle);
    } on IOException {
      error = 'Pembaruan tidak bisa disiapkan di komputer ini.';
      _set(UpdateStep.idle);
    }
  }

  static Future<void> openReleasePage() async {
    const url = UpdateClient.releasePage;
    final (command, arguments) = switch (Platform.operatingSystem) {
      'windows' => ('explorer.exe', [url]),
      'macos' => ('/usr/bin/open', [url]),
      _ => ('xdg-open', [url]),
    };
    await Process.start(command, arguments, mode: ProcessStartMode.detached);
  }

  void _set(UpdateStep value) {
    step = value;
    notifyListeners();
  }

  Future<void> _cleanUp() async {
    // Pemasang dari folder ini mungkin belum sepenuhnya keluar.
    await Future<void>.delayed(const Duration(seconds: 5));
    try {
      if (await folder.exists()) await folder.delete(recursive: true);
    } on FileSystemException {
      // Dicoba lagi saat aplikasi dibuka berikutnya.
    }
  }
}
