import 'dart:io';

import 'package:tray_manager/tray_manager.dart';

/// Ikon dan menu system tray.
class AppTray with TrayListener {
  AppTray({
    required this.onOpen,
    required this.onToggleService,
    required this.onUpdate,
    required this.onQuit,
  });

  final void Function() onOpen;
  final void Function() onToggleService;
  final void Function() onUpdate;
  final void Function() onQuit;

  bool? _running;
  String? _status;
  String? _newVersion;

  Future<void> init() async {
    trayManager.addListener(this);
    await update(running: false, status: 'Memulai');
  }

  Future<void> update({
    required bool running,
    required String status,
    String? newVersion,
  }) async {
    if (running == _running && status == _status && newVersion == _newVersion) {
      return;
    }
    if (running != _running) {
      final state = running ? 'active' : 'paused';
      await trayManager.setIcon(
        Platform.isWindows
            ? 'assets/tray_$state.ico'
            : Platform.isMacOS
            ? 'assets/tray_${state}_template.png'
            : 'assets/tray_$state.png',
        isTemplate: Platform.isMacOS,
      );
    }
    _running = running;
    _status = status;
    _newVersion = newVersion;
    // Plugin tidak menyediakan tooltip di Linux.
    if (!Platform.isLinux) await trayManager.setToolTip('Flutterman: $status');
    await trayManager.setContextMenu(
      Menu(
        items: [
          MenuItem(label: status, disabled: true),
          MenuItem.separator(),
          MenuItem(label: 'Buka Flutterman', onClick: (_) => onOpen()),
          if (newVersion != null)
            MenuItem(
              label: 'Perbarui ke versi $newVersion',
              onClick: (_) => onUpdate(),
            ),
          MenuItem(
            label: running ? 'Jeda layanan' : 'Jalankan layanan',
            onClick: (_) => onToggleService(),
          ),
          MenuItem.separator(),
          MenuItem(label: 'Keluar', onClick: (_) => onQuit()),
        ],
      ),
    );
  }

  Future<void> dispose() async {
    trayManager.removeListener(this);
    await trayManager.destroy();
  }

  @override
  void onTrayIconMouseDown() {
    // Di macOS klik kiri lazimnya membuka menu; di Windows membuka jendela.
    Platform.isMacOS ? trayManager.popUpContextMenu() : onOpen();
  }

  @override
  void onTrayIconRightMouseDown() => trayManager.popUpContextMenu();
}
