import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;

import '../protocol.dart';
import 'release_key.dart';
import 'update_manifest.dart';

/// Mengambil pembaruan dari GitHub Releases. Tidak mengirim data pengguna.
class UpdateClient {
  UpdateClient({
    this.baseUrl = defaultBaseUrl,
    this.publicKeyPem = releasePublicKey,
    AppVersion? current,
    String? platform,
  }) : current = current ?? AppVersion.tryParse(Protocol.appVersion)!,
       platform = platform ?? Platform.operatingSystem;

  /// Hanya bisa diganti saat build, untuk menguji alur pembaruan.
  static const defaultBaseUrl = String.fromEnvironment(
    'UPDATE_BASE_URL',
    defaultValue: 'https://github.com/hrydi/flutterman/releases',
  );

  static const releasePage =
      'https://github.com/hrydi/flutterman/releases/latest';

  final String baseUrl;
  final String publicKeyPem;
  final AppVersion current;
  final String platform;

  /// Pembaruan yang lebih baru dari versi ini, atau null. Versi lama yang
  /// bertanda tangan sah tetap diabaikan, jadi pengguna tidak bisa diturunkan ke
  /// rilis yang punya celah.
  Future<UpdateManifest?> check() => _withClient((client) async {
    final manifest = await _small(client, 'latest/download/update.json');
    // Rilis lama belum membawa update.json.
    if (manifest == null) return null;
    final signature = await _small(client, 'latest/download/update.json.sig');
    if (signature == null) {
      throw const UpdateException('Tanda tangan pembaruan tidak ada.');
    }
    final update = UpdateManifest.verify(
      manifest,
      signature,
      publicKeyPem: publicKeyPem,
      platform: platform,
    );
    return update.version.compareTo(current) > 0 ? update : null;
  });

  /// Mengunduh ke [folder]; berkas dihapus bila ukuran atau hash tidak cocok.
  Future<File> download(
    UpdateManifest update,
    Directory folder, {
    void Function(double progress)? onProgress,
  }) => _withClient((client) async {
    await folder.create(recursive: true);
    final file = File('${folder.path}/${update.fileName}');
    final response = await _get(
      client,
      'download/v${update.version.text}/${update.fileName}',
    );
    if (response.statusCode != HttpStatus.ok) {
      throw UpdateException('Unduhan gagal (HTTP ${response.statusCode}).');
    }
    final digest = _DigestSink();
    final hasher = crypto.sha256.startChunkedConversion(digest);
    final output = await file.open(mode: FileMode.write);
    var received = 0;
    var complete = false;
    try {
      await for (final chunk in response.timeout(const Duration(seconds: 60))) {
        received += chunk.length;
        if (received > update.size) break;
        hasher.add(chunk);
        await output.writeFrom(chunk);
        onProgress?.call(received / update.size);
      }
      hasher.close();
      complete =
          received == update.size && digest.value.toString() == update.sha256;
    } finally {
      await output.close();
      if (!complete) await file.delete();
    }
    if (!complete) {
      throw const UpdateException(
        'Berkas pembaruan rusak atau tidak sesuai tanda tangannya.',
      );
    }
    return file;
  });

  Future<T> _withClient<T>(Future<T> Function(HttpClient client) action) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20)
      ..userAgent = 'Flutterman';
    try {
      return await action(client);
    } on UpdateException {
      rethrow;
    } on TimeoutException {
      throw const UpdateException('Server pembaruan tidak merespons.');
    } on IOException {
      throw const UpdateException(
        'Tidak bisa menghubungi server pembaruan. Periksa koneksi internet.',
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<HttpClientResponse> _get(HttpClient client, String path) async {
    final request = await client.getUrl(Uri.parse('$baseUrl/$path'));
    return request.close().timeout(const Duration(seconds: 30));
  }

  Future<Uint8List?> _small(HttpClient client, String path) async {
    final response = await _get(client, path);
    if (response.statusCode == HttpStatus.notFound) return null;
    if (response.statusCode != HttpStatus.ok) {
      throw UpdateException(
        'Server pembaruan bermasalah (HTTP ${response.statusCode}).',
      );
    }
    final data = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(const Duration(seconds: 30))) {
      data.add(chunk);
      if (data.length > 64 * 1024) {
        throw const UpdateException('Keterangan pembaruan terlalu besar.');
      }
    }
    return data.takeBytes();
  }
}

class _DigestSink implements Sink<crypto.Digest> {
  late crypto.Digest value;
  @override
  void add(crypto.Digest data) => value = data;
  @override
  void close() {}
}
