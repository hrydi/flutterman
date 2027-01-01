// Membuat semua ikon dari satu gambar vektor sederhana.
// Jalankan: dart run tool/make_icons.dart
import 'dart:io';

import 'package:image/image.dart';

Image draw(int size, {required Color ink, Color? tile, Color? accent}) {
  const k = 4; // supersampling
  final s = size * k;
  final image = Image(width: s, height: s, numChannels: 4);
  int u(double v) => (v * s).round();
  void box(double x1, double y1, double x2, double y2, double r, Color c) =>
      fillRect(
        image,
        x1: u(x1),
        y1: u(y1),
        x2: u(x2) - 1,
        y2: u(y2) - 1,
        radius: u(r),
        color: c,
        alphaBlend: false,
      );
  final clear = tile ?? ColorRgba8(0, 0, 0, 0);
  if (tile != null) box(0, 0, 1, 1, .2, tile);
  final inset = tile == null ? 0.0 : .16;
  double m(double v) => inset + v * (1 - 2 * inset);
  box(m(.22), m(.02), m(.78), m(.40), .02, ink); // kertas masuk
  box(m(0), m(.30), m(1), m(.78), .07, ink); // badan
  box(m(.17), m(.54), m(.83), m(1), .03, clear); // celah
  box(m(.23), m(.60), m(.77), m(.98), .02, accent ?? ink); // hasil cetak
  box(m(.80), m(.38), m(.88), m(.46), .01, clear); // lampu
  return copyResize(
    image,
    width: size,
    height: size,
    interpolation: Interpolation.average,
  );
}

void main() {
  final white = ColorRgba8(255, 255, 255, 255);
  final blue = ColorRgba8(0x1f, 0x5f, 0x8b, 255);
  final mint = ColorRgba8(0x9f, 0xe3, 0xc0, 255);
  final gray = ColorRgba8(0x80, 0x86, 0x8c, 255);
  final black = ColorRgba8(0, 0, 0, 255);
  final faded = ColorRgba8(0, 0, 0, 110);
  Image app(int s) => draw(s, ink: white, tile: blue, accent: mint);

  void png(String path, Image image) =>
      File(path).writeAsBytesSync(encodePng(image));
  void ico(String path, Image Function(int) make) => File(path)
      .writeAsBytesSync(
        IcoEncoder().encodeImages([
          for (final s in [16, 24, 32, 48, 256]) make(s),
        ]),
      );

  ico('windows/runner/resources/app_icon.ico', app);
  ico('assets/tray_active.ico', app);
  ico('assets/tray_paused.ico', (s) => draw(s, ink: white, tile: gray));
  png('assets/tray_active.png', app(64));
  png('assets/tray_paused.png', draw(64, ink: white, tile: gray));
  png('assets/tray_active_template.png', draw(64, ink: black));
  png('assets/tray_paused_template.png', draw(64, ink: faded));
  for (final s in [16, 32, 64, 128, 256, 512, 1024]) {
    png(
      'macos/Runner/Assets.xcassets/AppIcon.appiconset/app_icon_$s.png',
      app(s),
    );
  }
}
