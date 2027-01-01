import 'dart:io';

import 'package:path/path.dart' as p;

import '../system_path.dart';
import 'update_manifest.dart';

/// Letak aplikasi di disk: folder (Windows, Linux) atau bundel .app (macOS).
class InstallLayout {
  const InstallLayout(this.root, this.executable);

  factory InstallLayout.of(String executable) => InstallLayout(
    Platform.isMacOS
        ? p.normalize(p.join(p.dirname(executable), '..', '..'))
        : p.dirname(executable),
    executable,
  );

  static InstallLayout current() =>
      InstallLayout.of(Platform.resolvedExecutable);

  final String root;
  final String executable;

  /// Executable yang sama di dalam [otherRoot].
  String executableIn(String otherRoot) =>
      p.join(otherRoot, p.relative(executable, from: root));

  /// Null bila pembaruan bisa dipasang di sini, atau alasan untuk pengguna.
  Future<String?> whyNotUpdatable() async {
    if (root.contains('/AppTranslocation/')) {
      return 'Pindahkan Flutterman ke folder Applications dulu.';
    }
    final probe = Directory(
      p.join(Platform.isMacOS ? p.dirname(root) : root, '.flutterman-write'),
    );
    try {
      await probe.create();
      await probe.delete();
      return null;
    } on FileSystemException {
      return 'Folder aplikasi tidak bisa ditulis oleh akun Anda.';
    }
  }
}

/// Membongkar paket yang sudah terverifikasi dan mengembalikan folder/bundel
/// aplikasi di dalamnya.
Future<String> extractPackage(File archive, Directory target) async {
  if (await target.exists()) await target.delete(recursive: true);
  await target.create(recursive: true);
  final (tool, arguments) = switch (Platform.operatingSystem) {
    // tar bawaan Windows 10 ke atas juga membaca zip.
    'windows' => (
      systemPath('tar.exe'),
      ['-xf', archive.path, '-C', target.path],
    ),
    'macos' => ('/usr/bin/ditto', ['-x', '-k', archive.path, target.path]),
    _ => ('tar', ['-xzf', archive.path, '-C', target.path]),
  };
  final result = await Process.run(tool, arguments);
  if (result.exitCode != 0) {
    throw const UpdateException('Paket pembaruan tidak bisa dibuka.');
  }
  return switch (Platform.operatingSystem) {
    'windows' => target.path,
    'macos' => p.join(target.path, 'flutterman.app'),
    _ => p.join(target.path, 'flutterman'),
  };
}

/// Mengganti isi [installRoot] dengan [packageRoot]. Bila gagal di tengah jalan,
/// versi lama dikembalikan lalu kesalahannya dilempar.
Future<void> applyPackage(String packageRoot, String installRoot) =>
    Platform.isMacOS
    ? _replaceBundle(packageRoot, installRoot)
    : _replaceFiles(packageRoot, installRoot);

/// Bundel .app diganti utuh supaya symlink dan tanda tangannya tetap benar.
Future<void> _replaceBundle(String packageRoot, String installRoot) async {
  final backup = Directory('$installRoot.backup');
  if (await backup.exists()) await backup.delete(recursive: true);
  await Directory(installRoot).rename(backup.path);
  final result = await Process.run('/usr/bin/ditto', [
    packageRoot,
    installRoot,
  ]);
  if (result.exitCode != 0) {
    final partial = Directory(installRoot);
    if (await partial.exists()) await partial.delete(recursive: true);
    await backup.rename(installRoot);
    throw const UpdateException('Aplikasi tidak bisa diganti.');
  }
  await backup.delete(recursive: true);
}

/// Hanya menyentuh berkas milik paket: folder aplikasi bisa saja berisi berkas
/// pengguna (mis. bila zip diekstrak langsung ke Downloads).
Future<void> _replaceFiles(String packageRoot, String installRoot) async {
  final backup = Directory(p.join(installRoot, '.update-backup'));
  if (await backup.exists()) await backup.delete(recursive: true);

  final files = <String>[
    await for (final entity in Directory(packageRoot).list(recursive: true))
      if (entity is File) p.relative(entity.path, from: packageRoot),
  ];
  final replaced = <String>[];
  final added = <String>[];
  try {
    for (final name in files) {
      final target = File(p.join(installRoot, name));
      if (await target.exists()) {
        final saved = File(p.join(backup.path, name));
        await saved.parent.create(recursive: true);
        await _retry(() => target.rename(saved.path));
        replaced.add(name);
      } else {
        added.add(name);
      }
      await target.parent.create(recursive: true);
      // File.copy mempertahankan izin eksekusi di Linux.
      await File(p.join(packageRoot, name)).copy(target.path);
    }
  } catch (_) {
    for (final name in [...added, ...replaced]) {
      final target = File(p.join(installRoot, name));
      if (await target.exists()) await target.delete();
    }
    for (final name in replaced) {
      await File(p.join(backup.path, name)).rename(p.join(installRoot, name));
    }
    if (await backup.exists()) await backup.delete(recursive: true);
    throw const UpdateException('Aplikasi tidak bisa diganti.');
  }
  try {
    await backup.delete(recursive: true);
  } on FileSystemException {
    // Antivirus bisa menahan berkas sebentar; dibersihkan pembaruan berikutnya.
  }
}

/// Di Windows berkas masih terkunci sesaat setelah proses lama keluar.
Future<void> _retry(Future<void> Function() action) async {
  for (var attempt = 1; ; attempt++) {
    try {
      return await action();
    } on FileSystemException {
      if (attempt == 20) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
  }
}
