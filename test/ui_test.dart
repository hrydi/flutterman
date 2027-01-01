import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterman/app/app_controller.dart';
import 'package:flutterman/core/security/access_controller.dart';
import 'package:flutterman/ui/app.dart';
import 'package:flutterman/ui/approval_view.dart';

import 'core/helpers.dart';

void main() {
  // Tombol di luar layar harus menggagalkan tes, bukan sekadar peringatan.
  WidgetController.hitTestWarningShouldBeFatal = true;

  late Directory folder;
  late AppController controller;
  late TestIdentity site;

  setUpAll(() => site = TestIdentity.selfSigned('Toko'));
  setUp(() {
    folder = Directory.systemTemp.createTempSync('flutterman_ui_');
    controller = AppController(folder: folder, backend: FakeBackend());
  });
  tearDown(() => folder.deleteSync(recursive: true));

  Future<void> pump(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(FlutterManApp(controller: controller));
  }

  testWidgets('semua halaman terbuka pada ukuran jendela minimum', (
    tester,
  ) async {
    await controller.refreshPrinters();
    await pump(tester, const Size(720, 520));
    expect(find.text('Kasir'), findsOneWidget);
    for (final page in ['Riwayat', 'Situs', 'Sertifikat', 'Pengaturan']) {
      await tester.tap(find.text(page));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('izin permanen hanya ditawarkan untuk sertifikat tepercaya', (
    tester,
  ) async {
    await pump(tester, const Size(720, 520));
    Future<Decision> ask({
      required bool trusted,
      String origin = 'https://toko.test',
    }) => controller.bridge.access.prompt(
      ApprovalRequest(
        origin: origin,
        certificate: site.certificate,
        trusted: trusted,
      ),
      Completer<void>().future,
    );

    var decision = ask(trusted: false);
    await tester.pump();
    expect(find.text('https://toko.test'), findsOneWidget);
    expect(find.text('Selalu izinkan'), findsNothing);
    await tester.pump(ApprovalView.allowDelay);
    await tester.tap(find.text('Izinkan sekali'));
    expect(await decision, Decision.allowOnce);

    decision = ask(trusted: true, origin: 'http://toko.test');
    await tester.pump();
    expect(find.text('Selalu izinkan'), findsNothing, reason: 'HTTP');
    await tester.tap(find.text('Tolak'));
    expect(await decision, Decision.deny);

    decision = ask(trusted: true);
    await tester.pump();
    await tester.pump(ApprovalView.allowDelay);
    await tester.tap(find.text('Selalu izinkan'));
    expect(await decision, Decision.allowAlways);
    await tester.pump();
    expect(find.text('https://toko.test'), findsNothing);
  });

  testWidgets('klik sesaat setelah dialog muncul tidak memberi izin', (
    tester,
  ) async {
    await pump(tester, const Size(720, 520));
    Decision? decision;
    Future<void> ask() => controller.bridge.access
        .prompt(
          ApprovalRequest(
            origin: 'https://jebakan.test',
            certificate: site.certificate,
            trusted: true,
          ),
          Completer<void>().future,
        )
        .then((d) => decision = d);

    unawaited(ask());
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Izinkan sekali'));
    await tester.tap(find.text('Selalu izinkan'));
    await tester.pump();
    expect(decision, isNull);

    // Dialog berikutnya dalam antrean juga memulai jeda dari awal.
    unawaited(ask());
    await tester.pump(const Duration(seconds: 1));
    await tester.tap(find.text('Tolak'));
    await tester.pump();
    expect(decision, Decision.deny);
    decision = null;
    await tester.pump();
    await tester.tap(find.text('Izinkan sekali'));
    await tester.pump();
    expect(decision, isNull);
    await tester.tap(find.text('Tolak'));
    await tester.pump();
  });

  testWidgets('tanpa jawaban dianggap ditolak', (tester) async {
    final decision = controller.bridge.access.prompt(
      ApprovalRequest(
        origin: 'https://toko.test',
        certificate: site.certificate,
        trusted: true,
      ),
      Completer<void>().future,
    );
    await tester.pump(AppController.approvalTimeout);
    expect(await decision, Decision.deny);
  });
}
