import 'dart:io';

import '../core/audit_log.dart';
import '../core/json_store.dart';
import '../core/printing/print_service.dart';
import '../core/printing/printer_backend.dart';
import '../core/security/access_controller.dart';
import '../core/security/certificate.dart';
import '../core/security/trust_store.dart';
import '../core/server/bridge_server.dart';
import '../core/server/session.dart';
import '../core/settings.dart';

/// Merangkai seluruh inti aplikasi. Bebas Flutter agar bisa dijalankan dari
/// tes dan dari `tool/dev_bridge.dart`.
class Bridge {
  Bridge({
    required Directory folder,
    required PrinterBackend backend,
    required ApprovalPrompt prompt,
    required this.onChanged,
    SessionLimits limits = const SessionLimits(),
  }) : settings = SettingsStore(
         JsonStore(File('${folder.path}/settings.json')),
       ),
       trustStore = TrustStore(JsonStore(File('${folder.path}/trust.json'))),
       audit = AuditLog(File('${folder.path}/audit.jsonl')),
       rejected = AuditLog(
         File('${folder.path}/rejected.jsonl'),
         maxBytes: 1024 * 1024,
       ) {
    access = AccessController(
      trustStore: trustStore,
      store: JsonStore(File('${folder.path}/sites.json')),
      prompt: prompt,
      trustedOnly: () => settings.value.trustedOnly,
    );
    printService = PrintService(
      backend: backend,
      audit: audit,
      preferredPrinter: () => settings.value.defaultPrinter,
      onChanged: () => onChanged(),
    );
    server = BridgeServer(
      access: access,
      printService: printService,
      audit: audit,
      rejected: rejected,
      limits: limits,
      onChanged: () => onChanged(),
    );
  }

  final void Function() onChanged;
  final SettingsStore settings;
  final TrustStore trustStore;
  final AuditLog audit;

  /// Percobaan dari situs yang belum diizinkan.
  final AuditLog rejected;
  late final AccessController access;
  late final PrintService printService;
  late final BridgeServer server;

  Future<void> start() => server.start(settings.value);
  Future<void> stop() => server.stop();

  Future<void> flushLogs() => Future.wait([audit.flush(), rejected.flush()]);

  /// Menyalakan mode ketat langsung memutus sesi yang tidak memenuhinya.
  Future<void> saveSettings(Settings value) async {
    await settings.save(value);
    if (value.trustedOnly) {
      final now = DateTime.now();
      await server.closeSessions(
        (s) =>
            s.certificate != null && !trustStore.isTrusted(s.certificate!, now),
        reason: 'Hanya sertifikat tepercaya',
      );
    }
    onChanged();
  }

  Future<void> trust(BridgeCertificate certificate) async {
    await trustStore.add(certificate);
    audit.record('trust.added', {'fingerprint': certificate.fingerprint});
    onChanged();
  }

  /// Sesi yang kehilangan dasar kepercayaannya langsung diputus.
  Future<void> distrust(String fingerprint) async {
    final now = DateTime.now();
    final affected = {
      for (final s in server.sessions)
        if (trustStore.isTrusted(s.certificate!, now)) s,
    };
    await trustStore.remove(fingerprint);
    audit.record('trust.removed', {'fingerprint': fingerprint});
    await server.closeSessions(
      (s) => affected.contains(s) && !trustStore.isTrusted(s.certificate!, now),
    );
    onChanged();
  }

  Future<void> forgetSite(SitePermission permission) async {
    await access.forget(permission);
    audit.record('site.forgotten', {'origin': permission.origin});
    if (permission.allowed) {
      await server.closeSessions(
        (s) =>
            s.origin == permission.origin &&
            s.certificate?.fingerprint == permission.fingerprint,
      );
    }
    onChanged();
  }
}
