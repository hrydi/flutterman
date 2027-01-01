import 'dart:convert';
import 'dart:typed_data';

import 'package:basic_utils/basic_utils.dart';

class UpdateException implements Exception {
  const UpdateException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Versi `a.b.c` yang bisa dibandingkan.
class AppVersion implements Comparable<AppVersion> {
  const AppVersion._(this._parts, this.text);

  static AppVersion? tryParse(String text) {
    final match = RegExp(r'^(\d{1,5})\.(\d{1,5})\.(\d{1,5})$').firstMatch(text);
    if (match == null) return null;
    return AppVersion._([
      for (var i = 1; i <= 3; i++) int.parse(match[i]!),
    ], text);
  }

  final List<int> _parts;
  final String text;

  @override
  int compareTo(AppVersion other) {
    for (var i = 0; i < 3; i++) {
      final order = _parts[i].compareTo(other._parts[i]);
      if (order != 0) return order;
    }
    return 0;
  }
}

/// `update.json` yang tanda tangannya sudah terbukti sah.
class UpdateManifest {
  const UpdateManifest._({
    required this.version,
    required this.fileName,
    required this.size,
    required this.sha256,
  });

  static const maxPackageBytes = 300 * 1024 * 1024;

  final AppVersion version;
  final String fileName;
  final int size;
  final String sha256;

  /// Tidak ada isi yang dibaca sebelum tanda tangan atas [bytes] diperiksa.
  static UpdateManifest verify(
    Uint8List bytes,
    Uint8List signature, {
    required String publicKeyPem,
    required String platform,
  }) {
    var valid = false;
    try {
      valid = CryptoUtils.rsaVerify(
        CryptoUtils.rsaPublicKeyFromPem(publicKeyPem),
        bytes,
        signature,
        algorithm: 'SHA-256/RSA',
      );
    } catch (_) {
      // Tanda tangan cacat format sama dengan tidak sah.
    }
    if (!valid) {
      throw const UpdateException('Tanda tangan pembaruan tidak sah.');
    }

    Object? json;
    try {
      json = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      // Ditolak di bawah.
    }
    if (json case {
      'app': 'flutterman',
      'version': final String versionText,
      'files': final Map<String, Object?> files,
    }) {
      final version = AppVersion.tryParse(versionText);
      if (version != null) {
        if (files[platform]
            case {
              'name': final String name,
              'size': final int size,
              'sha256': final String sha256,
            }
            when RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,99}$').hasMatch(name) &&
                RegExp(r'^[0-9a-f]{64}$').hasMatch(sha256) &&
                size > 0 &&
                size <= maxPackageBytes) {
          return UpdateManifest._(
            version: version,
            fileName: name,
            size: size,
            sha256: sha256,
          );
        }
      }
    }
    throw const UpdateException('Keterangan pembaruan tidak bisa dibaca.');
  }
}
