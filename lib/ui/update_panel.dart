import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import '../app/update_controller.dart';
import '../core/protocol.dart';
import 'widgets.dart';

/// Pita di halaman Status, hanya bila ada versi baru.
class UpdateBanner extends StatelessWidget {
  const UpdateBanner({super.key, required this.updates});

  final UpdateController updates;

  @override
  Widget build(BuildContext context) {
    final update = updates.available;
    if (update == null) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final busy = updates.step != UpdateStep.idle;
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.secondaryContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(switch (updates.step) {
                UpdateStep.downloading =>
                  'Mengunduh versi ${update.version.text}, '
                      '${(updates.progress * 100).round()}%',
                UpdateStep.installing =>
                  'Memasang versi ${update.version.text}. Aplikasi akan '
                      'terbuka lagi sendiri.',
                _ => 'Versi ${update.version.text} tersedia.',
              }, style: TextStyle(color: colors.onSecondaryContainer)),
              if (!busy) ...[
                FilledButton(
                  onPressed: updates.install,
                  child: const Text('Perbarui'),
                ),
                const TextButton(
                  onPressed: UpdateController.openReleasePage,
                  child: Text('Lihat perubahan'),
                ),
              ],
            ],
          ),
          if (updates.step == UpdateStep.downloading)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: LinearProgressIndicator(value: updates.progress),
            ),
        ],
      ),
    );
  }
}

/// Bagian "Pembaruan" di Pengaturan.
class UpdateSettings extends StatelessWidget {
  const UpdateSettings({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final updates = controller.updates;
    final settings = controller.settings;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionTitle('Pembaruan'),
        UpdateBanner(updates: updates),
        if (updates.error case final error?) ErrorNote(error),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Periksa pembaruan tiap hari'),
          subtitle: const Text(
            'Menghubungi GitHub. Pemasangan selalu menunggu persetujuan Anda.',
          ),
          value: settings.checkUpdates,
          onChanged: (value) => runWithFeedback(
            context,
            () =>
                controller.saveSettings(settings.copyWith(checkUpdates: value)),
          ),
        ),
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton(
              onPressed: updates.step == UpdateStep.idle ? updates.check : null,
              child: Text(
                updates.step == UpdateStep.checking
                    ? 'Memeriksa...'
                    : 'Periksa sekarang',
              ),
            ),
            Text(
              updates.upToDate
                  ? 'Versi ${Protocol.appVersion} adalah yang terbaru.'
                  : 'Terpasang: versi ${Protocol.appVersion}',
            ),
          ],
        ),
      ],
    );
  }
}
