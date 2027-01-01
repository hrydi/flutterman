import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import '../core/settings.dart';
import 'update_panel.dart';
import 'widgets.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.controller});

  final AppController controller;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late final Settings _initial = widget.controller.settings;
  late final _ports = TextEditingController(text: _initial.ports.join(', '));
  late final _tlsPort = TextEditingController(text: '${_initial.tlsPort}');
  late final _tlsHost = TextEditingController(text: _initial.tlsHost);
  late final _tlsCert = TextEditingController(
    text: _initial.tlsCertificatePath,
  );
  late final _tlsKey = TextEditingController(text: _initial.tlsKeyPath);

  @override
  void dispose() {
    for (final field in [_ports, _tlsPort, _tlsHost, _tlsCert, _tlsKey]) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _saveConnection() async {
    int parsePort(String text) {
      final port = int.tryParse(text.trim());
      if (port == null || !Settings.isValidPort(port)) {
        throw const FormatException('Port harus angka 1024 sampai 65535.');
      }
      return port;
    }

    final cert = _tlsCert.text.trim();
    final key = _tlsKey.text.trim();
    if (cert.isEmpty != key.isEmpty) {
      throw const FormatException('Isi berkas sertifikat dan kunci WSS.');
    }
    await widget.controller.saveSettings(
      widget.controller.settings.copyWith(
        ports: _ports.text.split(',').map(parsePort).toSet().toList(),
        tlsPort: parsePort(_tlsPort.text),
        tlsHost: _tlsHost.text.trim(),
        tlsCertificatePath: cert,
        tlsKeyPath: key,
      ),
      restart: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final settings = controller.settings;
    return PageBody(
      title: 'Pengaturan',
      children: [
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Jalankan saat login'),
          subtitle: const Text('Aplikasi langsung masuk ke system tray.'),
          value: settings.launchAtLogin,
          onChanged: (value) => runWithFeedback(
            context,
            () => controller.setLaunchAtLogin(value),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Hanya sertifikat tepercaya'),
          subtitle: const Text(
            'Situs dengan sertifikat tak terdaftar langsung ditolak, tanpa '
            'bertanya.',
          ),
          value: settings.trustedOnly,
          onChanged: (value) => runWithFeedback(
            context,
            () =>
                controller.saveSettings(settings.copyWith(trustedOnly: value)),
          ),
        ),
        UpdateSettings(controller: controller),
        const SectionTitle('Koneksi'),
        const SizedBox(height: 8),
        TextField(
          controller: _ports,
          decoration: const InputDecoration(
            labelText: 'Port WS, dicoba berurutan',
          ),
        ),
        const SizedBox(height: 20),
        const Text(
          'WSS hanya perlu untuk Safari atau kebijakan jaringan tertentu. '
          'Kosongkan bila tidak dipakai.',
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              flex: 3,
              child: TextField(
                controller: _tlsHost,
                decoration: const InputDecoration(
                  labelText: 'Nama host WSS',
                  hintText: 'localhost',
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: TextField(
                controller: _tlsPort,
                decoration: const InputDecoration(labelText: 'Port WSS'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _tlsCert,
          decoration: const InputDecoration(
            labelText: 'Path berkas sertifikat TLS (PEM)',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _tlsKey,
          decoration: const InputDecoration(
            labelText: 'Path berkas kunci privat TLS (PEM)',
          ),
        ),
        const SizedBox(height: 16),
        Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            onPressed: () => runWithFeedback(
              context,
              _saveConnection,
              success: 'Koneksi disimpan, layanan dimulai ulang.',
            ),
            child: const Text('Simpan koneksi'),
          ),
        ),
        const SectionTitle('Log keamanan'),
        SelectableText(controller.bridge.audit.file.path),
        const SizedBox(height: 4),
        SelectableText(
          'Percobaan yang ditolak: ${controller.bridge.rejected.file.path}',
        ),
      ],
    );
  }
}
