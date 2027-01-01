import 'dart:io';

import '../core/update/update_installer.dart';
import 'autostart.dart';
import 'single_instance.dart';

/// Serah terima antar proses saat memperbarui.
///
/// Program yang sedang berjalan tidak bisa menimpa dirinya sendiri, jadi versi
/// baru dijalankan dari folder sementara, menunggu versi lama keluar, menyalin
/// dirinya ke folder aplikasi, lalu membuka hasilnya.
abstract final class UpdateLauncher {
  static const _applyArgument = '--apply-update';
  static const failedArgument = '--update-failed';

  /// Dipanggil versi lama. Setelah ini versi lama harus segera keluar.
  static Future<void> handOver(String packageRoot) async {
    final current = InstallLayout.current();
    final staged = current.executableIn(packageRoot);
    await Process.start(staged, [
      _applyArgument,
      current.root,
    ], mode: ProcessStartMode.detached);
  }

  /// Dipanggil di awal `main`. True bila proses ini bertugas memasang, dan
  /// pemanggil harus langsung keluar.
  static Future<bool> applyIfRequested(
    List<String> args,
    Directory folder,
  ) async {
    if (args.length != 2 || args.first != _applyArgument) return false;
    final installRoot = args[1];
    final staged = InstallLayout.current();
    var failed = false;
    SingleInstance? lock;
    try {
      lock = await SingleInstance.waitUntilFree(
        folder,
        timeout: const Duration(seconds: 60),
      );
      if (lock == null) return true; // versi lama batal keluar
      await applyPackage(staged.root, installRoot);
    } catch (_) {
      failed = true;
    } finally {
      await lock?.release();
    }
    await _open(installRoot, staged.executableIn(installRoot), [
      if (failed) failedArgument,
    ]);
    return true;
  }

  static Future<void> _open(
    String root,
    String executable,
    List<String> args,
  ) => Process.start(
    Platform.isMacOS ? '/usr/bin/open' : executable,
    Platform.isMacOS
        ? ['-n', root, if (args.isNotEmpty) '--args', ...args]
        : args,
    environment: const {Autostart.hiddenVariable: '0'},
    mode: ProcessStartMode.detached,
  );
}
