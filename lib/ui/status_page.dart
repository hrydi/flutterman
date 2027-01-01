import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import '../core/printing/print_models.dart';
import 'update_panel.dart';
import 'widgets.dart';

class StatusPage extends StatelessWidget {
  const StatusPage({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final server = controller.bridge.server;
    final sessions = server.sessions;
    return PageBody(
      title: controller.statusLabel,
      action: FilledButton.tonalIcon(
        onPressed: controller.toggle,
        icon: Icon(controller.running ? Icons.pause : Icons.play_arrow),
        label: Text(controller.running ? 'Jeda layanan' : 'Jalankan layanan'),
      ),
      children: [
        UpdateBanner(updates: controller.updates),
        if (controller.updates.error case final error?) ErrorNote(error),
        if (controller.serverError case final error?) ErrorNote(error),
        if (server.tlsError case final error?) ErrorNote(error),
        if (server.url case final url?)
          SelectableText(
            [url, ?server.secureUrl].join('   '),
            style: Theme.of(context).textTheme.bodyLarge,
          ),
        const SectionTitle('Situs terhubung'),
        if (sessions.isEmpty)
          const EmptyNote('Belum ada situs yang terhubung.')
        else
          for (final session in sessions)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.language),
              title: Text(session.origin),
              subtitle: Text(session.certificate!.subject),
            ),
        SectionTitle(
          'Printer',
          action: TextButton.icon(
            onPressed: controller.refreshPrinters,
            icon: const Icon(Icons.refresh, size: 18),
            label: const Text('Muat ulang'),
          ),
        ),
        if (controller.printerError case final error?) ErrorNote(error),
        if (controller.printers.isEmpty && controller.printerError == null)
          const EmptyNote('Tidak ada printer terpasang di komputer ini.'),
        for (final printer in controller.printers)
          _PrinterTile(printer: printer, controller: controller),
      ],
    );
  }
}

class _PrinterTile extends StatelessWidget {
  const _PrinterTile({required this.printer, required this.controller});

  final PrinterInfo printer;
  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final state = switch (printer.state) {
      PrinterState.ready => 'Siap',
      PrinterState.paused => 'Dijeda',
      PrinterState.offline => 'Offline',
      PrinterState.error => 'Perlu diperiksa',
      PrinterState.unknown => 'Status tidak diketahui',
    };
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: IconButton(
        tooltip: printer.isDefault ? 'Printer default' : 'Jadikan default',
        onPressed: printer.isDefault
            ? null
            : () => controller.setDefaultPrinter(printer.name),
        icon: Icon(
          printer.isDefault ? Icons.star : Icons.star_border,
          color: printer.isDefault
              ? Theme.of(context).colorScheme.primary
              : null,
        ),
      ),
      title: Text(printer.name),
      subtitle: Text(
        [
          state,
          if (printer.driver.isNotEmpty) printer.driver,
          if (printer.interactive) 'selalu membuka dialog simpan',
        ].join(', '),
      ),
      trailing: OutlinedButton(
        onPressed: () => runWithFeedback(
          context,
          () => controller.printTestPage(printer.name),
          success: 'Cetak uji dikirim ke ${printer.name}.',
        ),
        child: const Text('Cetak uji'),
      ),
    );
  }
}
