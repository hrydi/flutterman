import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import '../core/printing/print_models.dart';
import 'widgets.dart';

class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final jobs = controller.bridge.printService.history;
    final colors = Theme.of(context).colorScheme;
    return PageBody(
      title: 'Riwayat cetak',
      action: TextButton(
        onPressed: jobs.isEmpty
            ? null
            : controller.bridge.printService.clearHistory,
        child: const Text('Bersihkan'),
      ),
      children: [
        if (jobs.isEmpty)
          const EmptyNote(
            'Dokumen yang dicetak sejak aplikasi dibuka akan muncul di sini.',
          ),
        for (final job in jobs)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: switch (job.status) {
              JobStatus.queued => const Icon(Icons.schedule),
              JobStatus.printing => const Icon(Icons.print),
              JobStatus.spooled => Icon(Icons.check, color: colors.primary),
              JobStatus.failed => Icon(
                Icons.error_outline,
                color: colors.error,
              ),
            },
            title: Text(job.name),
            subtitle: Text(
              '${job.printer}, dari ${job.source}'
              '${job.error == null ? '' : '\n${[job.error, ?job.errorDetail].join(' ')}'}',
            ),
            trailing: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(switch (job.status) {
                  JobStatus.queued => 'Antre',
                  JobStatus.printing => 'Mengirim',
                  JobStatus.spooled => 'Terkirim ke printer',
                  JobStatus.failed => 'Gagal',
                }),
                Text(
                  formatTime(job.createdAt),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ),
          ),
      ],
    );
  }
}
