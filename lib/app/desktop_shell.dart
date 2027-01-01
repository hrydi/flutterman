import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:window_manager/window_manager.dart';

import '../core/security/access_controller.dart';
import '../platform/single_instance.dart';
import '../platform/tray.dart';
import 'app_controller.dart';

/// Siklus hidup jendela dan tray: menutup jendela tidak menghentikan layanan.
class DesktopShell with WindowListener {
  DesktopShell({required this.controller, required this.instance});

  final AppController controller;
  final SingleInstance instance;
  late final AppTray _tray;
  bool _trayReady = false;
  bool _hideAfterApproval = false;

  Future<void> init({required bool hidden}) async {
    windowManager.addListener(this);
    await windowManager.setPreventClose(true);

    _tray = AppTray(
      onOpen: showWindow,
      onToggleService: controller.toggle,
      onUpdate: _update,
      onQuit: quit,
    );
    try {
      await _tray.init();
      _trayReady = true;
    } catch (error) {
      // Tanpa tray (mis. GNOME polos) jendela diminimalkan, bukan disembunyikan.
      debugPrint('System tray tidak tersedia: $error');
    }

    await windowManager.waitUntilReadyToShow(
      const WindowOptions(
        size: Size(960, 660),
        minimumSize: Size(720, 520),
        center: true,
        title: 'Flutterman',
      ),
      () async {
        if (hidden && _trayReady) {
          await windowManager.hide();
        } else {
          await showWindow();
        }
      },
    );

    instance.listen(onShow: showWindow, onQuit: quit);
    controller.updates.onReadyToQuit = quit;
    controller
      ..onApprovalNeeded = _showForApproval
      ..addListener(_onControllerChanged);
    _onControllerChanged();
  }

  Future<void> showWindow() async {
    _hideAfterApproval = false;
    await _bringToFront();
  }

  Future<void> _update() async {
    await showWindow();
    await controller.updates.install();
  }

  bool _quitting = false;

  Future<void> quit() async {
    if (_quitting) return;
    _quitting = true;
    await controller.stop();
    await controller.bridge.flushLogs();
    if (_trayReady) await _tray.dispose();
    await instance.release();
    await windowManager.setPreventClose(false);
    await windowManager.destroy();
    exit(0);
  }

  @override
  void onWindowClose() {
    // Menutup dialog izin berarti menolak, bukan menyembunyikan pertanyaannya.
    controller.currentApproval?.answer(Decision.deny);
    unawaited(_trayReady ? windowManager.hide() : windowManager.minimize());
  }

  Future<void> _showForApproval() async {
    if (!await windowManager.isVisible()) _hideAfterApproval = true;
    await _bringToFront();
    await windowManager.setAlwaysOnTop(true);
  }

  Future<void> _bringToFront() async {
    if (await windowManager.isMinimized()) await windowManager.restore();
    await windowManager.show();
    await windowManager.focus();
  }

  void _onControllerChanged() {
    if (_trayReady) {
      unawaited(
        _tray.update(
          running: controller.running,
          status: controller.statusLabel,
          newVersion: controller.updates.available?.version.text,
        ),
      );
    }
    if (controller.currentApproval == null) unawaited(_afterApprovals());
  }

  bool _settling = false;
  Future<void> _afterApprovals() async {
    if (_settling || !await windowManager.isAlwaysOnTop()) return;
    _settling = true;
    await windowManager.setAlwaysOnTop(false);
    if (_hideAfterApproval && _trayReady) await windowManager.hide();
    _hideAfterApproval = false;
    _settling = false;
  }
}
