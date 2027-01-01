import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

import 'app/app_controller.dart';
import 'app/desktop_shell.dart';
import 'core/printing/cups_backend.dart';
import 'core/printing/windows_backend.dart';
import 'platform/autostart.dart';
import 'platform/single_instance.dart';
import 'platform/update_launcher.dart';
import 'platform/windows_pdf_printer.dart';
import 'ui/app.dart';

Future<void> main(List<String> args) async {
  WidgetsFlutterBinding.ensureInitialized();

  final folder = await getApplicationSupportDirectory();
  if (await UpdateLauncher.applyIfRequested(args, folder)) exit(0);
  if (args.contains(SingleInstance.quitArgument)) {
    await SingleInstance.quitRunning(folder);
    exit(0);
  }

  final instance = await SingleInstance.acquire(folder);
  if (instance == null) exit(0);

  await windowManager.ensureInitialized();
  final controller = AppController(
    folder: folder,
    backend: Platform.isWindows
        ? const WindowsPrinterBackend(pdfPrinter: printPdfOnWindows)
        : const CupsPrinterBackend(),
  );
  final shell = DesktopShell(controller: controller, instance: instance);

  runApp(FlutterManApp(controller: controller));
  await shell.init(hidden: Autostart.startedHidden(args));
  await controller.start();
  controller.updates.start(
    previousFailed: args.contains(UpdateLauncher.failedArgument),
  );
  unawaited(controller.refreshPrinters());
}
