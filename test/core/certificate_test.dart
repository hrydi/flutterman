import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutterman/core/json_store.dart';
import 'package:flutterman/core/protocol.dart';
import 'package:flutterman/core/security/certificate.dart';
import 'package:flutterman/core/security/trust_store.dart';

import 'helpers.dart';

void main() {
  late TestIdentity ca;
  late TestIdentity leaf;

  setUpAll(() {
    ca = TestIdentity.selfSigned('CA Uji', ca: true);
    leaf = TestIdentity.issuedBy(ca, 'CA Uji');
  });

  test('menolak PEM rusak, berantai, dan kunci lemah', () {
    final bad = [
      '',
      'halo',
      '-----BEGIN CERTIFICATE-----\nAAAA\n-----END CERTIFICATE-----',
      '${ca.pem}\n${leaf.pem}',
      TestIdentity.weak().pem,
    ];
    for (final pem in bad) {
      expect(
        () => BridgeCertificate.parse(pem),
        throwsA(isA<BridgeException>()),
      );
    }
  });

  test('tanda tangan cacat format dianggap tidak sah', () {
    final certificate = leaf.certificate;
    expect(certificate.verify('a', leaf.sign('a')), isTrue);
    expect(certificate.verify('b', leaf.sign('a')), isFalse);
    expect(certificate.verify('a', '%%%'), isFalse);
    expect(certificate.verify('a', ''), isFalse);
  });

  group('TrustStore', () {
    late Directory folder;
    late TrustStore store;
    late DateTime now;

    setUp(() async {
      now = DateTime.now();
      folder = await Directory.systemTemp.createTemp('flutterman_trust_');
      store = TrustStore(JsonStore(File('${folder.path}/trust.json')));
    });
    tearDown(() => folder.delete(recursive: true));

    test('sertifikat terbitan CA terdaftar dipercaya', () async {
      expect(store.isTrusted(leaf.certificate, now), isFalse);
      await store.add(ca.certificate);
      expect(store.isTrusted(leaf.certificate, now), isTrue);
      expect(
        store.isTrusted(leaf.certificate, now.add(const Duration(days: 60))),
        isFalse,
        reason: 'kedaluwarsa',
      );
    });

    test('nama penerbit sama tetapi kunci berbeda tidak dipercaya', () async {
      await store.add(TestIdentity.selfSigned('CA Uji', ca: true).certificate);
      expect(store.isTrusted(leaf.certificate, now), isFalse);
    });

    test('sertifikat non-CA tidak bisa menerbitkan', () async {
      final site = TestIdentity.selfSigned('Bukan CA');
      await store.add(site.certificate);
      final child = TestIdentity.issuedBy(site, 'Bukan CA');
      expect(store.isTrusted(child.certificate, now), isFalse);
    });
  });

  test('sanitizeText membuang karakter pengecoh', () {
    expect(sanitizeText('a\u202Eb\nc'), 'a b c');
  });
}
