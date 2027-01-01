import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import '../core/security/access_controller.dart';
import 'widgets.dart';

class SitesPage extends StatelessWidget {
  const SitesPage({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) {
    final sites = controller.bridge.access.permissions;
    return PageBody(
      title: 'Izin situs',
      children: [
        if (sites.isEmpty)
          const EmptyNote(
            'Belum ada izin tersimpan. Situs muncul di sini setelah Anda '
            'memilih "Selalu izinkan" atau "Blokir situs".',
          ),
        for (final site in sites) _tile(context, site),
      ],
    );
  }

  Widget _tile(BuildContext context, SitePermission site) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(
      site.allowed ? Icons.check_circle_outline : Icons.block,
      color: site.allowed
          ? Theme.of(context).colorScheme.primary
          : Theme.of(context).colorScheme.error,
    ),
    title: Text(site.origin),
    subtitle: Text(
      '${site.allowed ? 'Diizinkan' : 'Diblokir'} sejak '
      '${formatDate(site.since)}, sertifikat '
      '${site.fingerprint == SitePermission.anyCertificate ? 'apa pun' : site.subject}',
    ),
    trailing: TextButton(
      onPressed: () =>
          runWithFeedback(context, () => controller.bridge.forgetSite(site)),
      child: Text(site.allowed ? 'Cabut izin' : 'Buka blokir'),
    ),
  );
}
