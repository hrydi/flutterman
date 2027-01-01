import 'dart:async';

import 'package:flutter/material.dart';

import '../core/security/access_controller.dart';
import 'widgets.dart';

/// Persetujuan pertama untuk sebuah situs.
class ApprovalView extends StatefulWidget {
  const ApprovalView({
    super.key,
    required this.request,
    required this.onDecision,
  });

  final ApprovalRequest request;
  final void Function(Decision decision) onDecision;

  /// Dialog muncul atas kemauan situs, jadi klik yang sedang berlangsung tidak
  /// boleh langsung menjadi izin. Menolak tetap bisa kapan saja.
  static const allowDelay = Duration(milliseconds: 1500);

  @override
  State<ApprovalView> createState() => _ApprovalViewState();
}

class _ApprovalViewState extends State<ApprovalView> {
  late final Timer _timer;
  bool _canAllow = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(
      ApprovalView.allowDelay,
      () => setState(() => _canAllow = true),
    );
  }

  @override
  void dispose() {
    _timer.cancel();
    super.dispose();
  }

  VoidCallback? _allow(Decision decision) =>
      _canAllow ? () => widget.onDecision(decision) : null;

  @override
  Widget build(BuildContext context) {
    final request = widget.request;
    final onDecision = widget.onDecision;
    final theme = Theme.of(context);
    final certificate = request.certificate;
    final details = [
      Text('Izinkan situs ini mencetak?', style: theme.textTheme.headlineSmall),
      const SizedBox(height: 12),
      SelectableText(
        request.origin,
        style: theme.textTheme.titleLarge?.copyWith(
          color: theme.colorScheme.primary,
          fontWeight: FontWeight.w600,
        ),
      ),
      const SizedBox(height: 12),
      const Text(
        'Situs akan bisa melihat daftar printer dan mencetak langsung '
        'tanpa dialog cetak.',
      ),
      if (!request.trusted)
        const ErrorNote(
          'Sertifikat situs ini belum terdaftar di komputer Anda, jadi '
          'identitas pemiliknya tidak bisa dipastikan. Izin hanya '
          'berlaku untuk koneksi ini.',
        ),
      if (request.insecureOrigin)
        const ErrorNote(
          'Situs ini memakai HTTP. Halamannya bisa diubah pihak lain '
          'di jaringan, jadi izinnya tidak bisa disimpan.',
        ),
      const SizedBox(height: 16),
      _row(context, 'Sertifikat', certificate.subject),
      _row(context, 'Diterbitkan oleh', certificate.issuer),
      _row(context, 'Berlaku sampai', formatDate(certificate.notAfter)),
      _row(
        context,
        'Sidik jari SHA-256',
        formatFingerprint(certificate.fingerprint),
        mono: true,
      ),
    ];
    final actions = Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (request.canRemember)
          FilledButton(
            onPressed: _allow(Decision.allowAlways),
            child: const Text('Selalu izinkan'),
          ),
        OutlinedButton(
          onPressed: _allow(Decision.allowOnce),
          child: const Text('Izinkan sekali'),
        ),
        OutlinedButton(
          onPressed: () => onDecision(Decision.deny),
          child: const Text('Tolak'),
        ),
        TextButton(
          style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
          onPressed: () => onDecision(Decision.block),
          child: const Text('Blokir situs'),
        ),
      ],
    );
    // Tombol selalu terlihat; hanya rincian yang bergulir.
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 644),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(32, 32, 32, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: details,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(32, 16, 32, 32),
              child: actions,
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(
    BuildContext context,
    String label,
    String value, {
    bool mono = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 150,
          child: Text(
            label,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(
          child: SelectableText(
            value,
            style: mono
                ? const TextStyle(
                    fontFamily: 'Consolas',
                    fontFamilyFallback: ['Menlo', 'monospace'],
                  )
                : null,
          ),
        ),
      ],
    ),
  );
}
