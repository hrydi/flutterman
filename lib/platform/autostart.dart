import 'dart:io';

import '../core/system_path.dart';

/// Menjalankan aplikasi saat login, untuk pengguna ini saja.
abstract final class Autostart {
  static const hiddenArgument = '--hidden';
  static const hiddenVariable = 'FLUTTERMAN_HIDDEN';

  static const _name = 'Flutterman';
  static const _label = 'id.flutterman.flutterman';
  static const _runKey = r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';

  /// macOS tidak meneruskan argumen ke Dart, jadi dipakai variabel lingkungan.
  static bool startedHidden(List<String> args) =>
      args.contains(hiddenArgument) ||
      Platform.environment[hiddenVariable] == '1';

  static Future<void> set(bool enabled) async {
    if (Platform.isWindows) {
      await _windows(enabled);
    } else {
      await _file(enabled);
    }
  }

  static Future<void> _windows(bool enabled) async {
    final reg = systemPath('reg.exe');
    final command = '"${Platform.resolvedExecutable}" $hiddenArgument';
    if (!enabled) {
      final query = await Process.run(reg, ['query', _runKey, '/v', _name]);
      if (query.exitCode != 0) return;
    }
    final result = await Process.run(
      reg,
      enabled
          ? ['add', _runKey, '/v', _name, '/t', 'REG_SZ', '/d', command, '/f']
          : ['delete', _runKey, '/v', _name, '/f'],
    );
    if (result.exitCode != 0) {
      throw ProcessException('reg', const [], '${result.stderr}'.trim());
    }
  }

  static Future<void> _file(bool enabled) async {
    final home = Platform.environment['HOME']!;
    final executable = Platform.resolvedExecutable;
    final file = File(
      Platform.isMacOS
          ? '$home/Library/LaunchAgents/$_label.plist'
          : '${Platform.environment['XDG_CONFIG_HOME'] ?? '$home/.config'}'
                '/autostart/$_label.desktop',
    );
    if (!enabled) {
      if (await file.exists()) await file.delete();
      return;
    }
    await file.parent.create(recursive: true);
    await file.writeAsString(
      Platform.isMacOS ? _plist(executable) : _desktop(executable),
    );
  }

  static String _plist(String executable) {
    final path = executable
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;');
    return '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$_label</string>
  <key>ProgramArguments</key><array><string>$path</string></array>
  <key>EnvironmentVariables</key>
  <dict><key>$hiddenVariable</key><string>1</string></dict>
  <key>RunAtLoad</key><true/>
</dict>
</plist>
''';
  }

  static String _desktop(String executable) =>
      '''
[Desktop Entry]
Type=Application
Name=$_name
Exec="$executable" $hiddenArgument
Terminal=false
''';
}
