import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import '../core/security/certificate.dart';
import 'widgets.dart';

class CertificatesPage extends StatelessWidget {
  const CertificatesPage({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final certificates = controller.bridge.trustStore.anchors;
    return PageBody(
      title: 'Sertifikat tepercaya',
      action: FilledButton.tonalIcon(
        onPressed: () => runWithFeedback(context, () => _import(context)),
        icon: const Icon(Icons.add),
        label: const Text('Impor sertifikat'),
      ),
      children: [
        const Text(
          'Situs dengan sertifikat di daftar ini, atau yang diterbitkan oleh '
          'CA di daftar ini, bisa diberi izin permanen.',
        ),
        const SizedBox(height: 8),
        if (certificates.isEmpty)
          const EmptyNote(
            'Belum ada. Minta berkas certificate.pem ke pengelola aplikasi web.',
          ),
        for (final certificate in certificates)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
              certificate.isCa ? Icons.account_balance : Icons.badge_outlined,
            ),
            title: Text(
              '${certificate.subject}${certificate.isCa ? ' (CA)' : ''}',
            ),
            subtitle: Text(
              '${certificate.isValidAt(DateTime.now()) ? 'Berlaku sampai' : 'Tidak berlaku, batas'} '
              '${formatDate(certificate.notAfter)}\n'
              '${formatFingerprint(certificate.fingerprint)}',
            ),
            trailing: TextButton(
              onPressed: () => runWithFeedback(
                context,
                () => controller.bridge.distrust(certificate.fingerprint),
              ),
              child: const Text('Hapus'),
            ),
          ),
      ],
    );
  }

  Future<void> _import(BuildContext context) async {
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Sertifikat PEM', extensions: ['pem', 'crt', 'cer']),
      ],
    );
    if (file == null) return;
    final certificate = await controller.importCertificate(file.path);
    if (!context.mounted) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => _ConfirmTrust(certificate: certificate),
    );
    if (confirmed ?? false) await controller.bridge.trust(certificate);
  }
}

class _ConfirmTrust extends StatelessWidget {
  const _ConfirmTrust({required this.certificate});

  final BridgeCertificate certificate;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('Percayai ${certificate.subject}?'),
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            certificate.isCa
                ? 'Ini sertifikat CA: semua situs yang sertifikatnya '
                      'diterbitkan CA ini akan dianggap tepercaya.'
                : 'Situs yang memakai sertifikat ini akan dianggap tepercaya.',
          ),
          const SizedBox(height: 12),
          const Text('Cocokkan sidik jari ini dengan pengelola aplikasi web:'),
          const SizedBox(height: 4),
          SelectableText(formatFingerprint(certificate.fingerprint)),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: const Text('Batal'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, true),
        child: const Text('Percayai'),
      ),
    ],
  );
}
