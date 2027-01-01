import 'package:flutter/material.dart';

import '../app/app_controller.dart';
import 'approval_view.dart';
import 'certificates_page.dart';
import 'history_page.dart';
import 'settings_page.dart';
import 'sites_page.dart';
import 'status_page.dart';
import 'widgets.dart';

class FlutterManApp extends StatelessWidget {
  const FlutterManApp({super.key, required this.controller});

  final AppController controller;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Flutterman',
    debugShowCheckedModeBanner: false,
    theme: appTheme(Brightness.light),
    darkTheme: appTheme(Brightness.dark),
    home: HomeShell(controller: controller),
  );
}

ThemeData appTheme(Brightness brightness) => ThemeData(
  colorScheme: ColorScheme.fromSeed(
    seedColor: const Color(0xFF1F5F8B),
    brightness: brightness,
  ),
  visualDensity: VisualDensity.compact,
  inputDecorationTheme: const InputDecorationTheme(
    border: OutlineInputBorder(),
    isDense: true,
  ),
);

class HomeShell extends StatefulWidget {
  const HomeShell({super.key, required this.controller});

  final AppController controller;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _index = 0;

  static const _destinations = [
    (Icons.print_outlined, Icons.print, 'Status'),
    (Icons.receipt_long_outlined, Icons.receipt_long, 'Riwayat'),
    (Icons.language_outlined, Icons.language, 'Situs'),
    (Icons.verified_user_outlined, Icons.verified_user, 'Sertifikat'),
    (Icons.settings_outlined, Icons.settings, 'Pengaturan'),
  ];

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    return Scaffold(
      body: ListenableBuilder(
        listenable: controller,
        builder: (context, _) {
          final approval = controller.currentApproval;
          // Dialog izin menggantikan seluruh isi agar tak tertutup layar lain.
          if (approval != null) {
            return ApprovalView(
              key: ObjectKey(approval),
              request: approval.request,
              onDecision: approval.answer,
            );
          }
          return Row(
            children: [
              NavigationRail(
                selectedIndex: _index,
                onDestinationSelected: (i) => setState(() => _index = i),
                labelType: NavigationRailLabelType.all,
                leading: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: StatusDot(
                    active: controller.running,
                    label: controller.statusLabel,
                  ),
                ),
                destinations: [
                  for (final (icon, selected, label) in _destinations)
                    NavigationRailDestination(
                      icon: Icon(icon),
                      selectedIcon: Icon(selected),
                      label: Text(label),
                    ),
                ],
              ),
              const VerticalDivider(width: 1),
              Expanded(
                child: switch (_index) {
                  0 => StatusPage(controller: controller),
                  1 => HistoryPage(controller: controller),
                  2 => SitesPage(controller: controller),
                  3 => CertificatesPage(controller: controller),
                  _ => SettingsPage(controller: controller),
                },
              ),
            ],
          );
        },
      ),
    );
  }
}
