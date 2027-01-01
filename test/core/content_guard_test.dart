import 'dart:io';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutterman/core/printing/image_guard.dart';
import 'package:flutterman/core/printing/print_models.dart';
import 'package:flutterman/core/protocol.dart';
import 'package:flutterman/core/security/certificate.dart';
import 'package:image/image.dart' as img;

import 'helpers.dart';

List<int> chunk(String type, List<int> data) => [
  ...(ByteData(4)..setUint32(0, data.length)).buffer.asUint8List(),
  ...type.codeUnits,
  ...data,
  0, 0, 0, 0, // CRC tidak diperiksa oleh penjaga
];

List<int> header(int width, int height) =>
    (ByteData(13)
          ..setUint32(0, width)
          ..setUint32(4, height)
          ..setUint8(8, 8)
          ..setUint8(9, 2))
        .buffer
        .asUint8List();

Uint8List png(List<List<int>> chunks) => Uint8List.fromList([
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, //
  for (final c in chunks) ...c,
]);

void main() {
  final rejected = throwsA(isA<BridgeException>());

  group('gambar', () {
    test('PNG dan JPEG biasa lolos dan masih bisa didekode', () {
      final source = img.Image(width: 30, height: 20);
      final safe = guardImage(img.encodePng(source));
      expect(img.decodePng(safe)!.width, 30);
      final jpeg = img.encodeJpg(source);
      expect(guardImage(jpeg), same(jpeg));
    });

    test('ukuran raksasa, IHDR ganda, dan PNG terpotong ditolak', () {
      final end = chunk('IEND', []);
      expect(
        () => guardImage(png([chunk('IHDR', header(12000, 12000)), end])),
        rejected,
      );
      expect(
        () => guardImage(
          png([
            chunk('IHDR', header(1, 1)),
            chunk('IHDR', header(50000, 50000)),
            end,
          ]),
        ),
        rejected,
      );
      expect(() => guardImage(png([chunk('IHDR', header(1, 1))])), rejected);
    });

    test('data yang mengembang melebihi ukuran gambar ditolak', () {
      final bomb = zlib.encode(Uint8List(20 * 1024 * 1024));
      expect(
        () => guardImage(
          png([
            chunk('IHDR', header(10, 10)),
            chunk('IDAT', bomb),
            chunk('IEND', []),
          ]),
        ),
        rejected,
      );
    });

    test('metadata terkompresi dibuang', () {
      final safe = guardImage(
        png([
          chunk('IHDR', header(1, 1)),
          chunk('iCCP', List.filled(100, 1)),
          chunk('IDAT', zlib.encode([0, 1, 2, 3])),
          chunk('IEND', []),
        ]),
      );
      expect(String.fromCharCodes(safe), isNot(contains('iCCP')));
    });

    test('JPEG dengan ukuran raksasa ditolak', () {
      final jpeg = Uint8List.fromList([
        0xff, 0xd8, 0xff, 0xc0, 0, 17, 8, 0xff, 0xff, 0xff, 0xff, 3, //
        0, 0, 0,
      ]);
      expect(() => guardImage(jpeg), rejected);
    });
  });

  test('data raw dikali salinan dibatasi', () {
    expect(
      () => PrintRequest.parse(
        JsonMap({
          'copies': 100,
          'items': [
            <String, Object?>{'type': 'raw', 'attachment': 0},
          ],
        }),
        [Uint8List(1024 * 1024)],
      ),
      rejected,
    );
  });

  test('eksponen RSA yang tidak wajar ditolak', () {
    final identity = TestIdentity.selfSigned('x');
    for (final exponent in [
      BigInt.from(3),
      (BigInt.one << 2000) + BigInt.one,
    ]) {
      final key = RSAPublicKey(identity.publicKey.modulus!, exponent);
      final csr = X509Utils.generateRsaCsrPem(
        const {'CN': 'x'},
        identity.key,
        key,
      );
      final pem = X509Utils.generateSelfSignedCertificate(
        identity.key,
        csr,
        30,
      );
      expect(() => BridgeCertificate.parse(pem), rejected);
    }
  });
}
