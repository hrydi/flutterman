import 'json_store.dart';
import 'protocol.dart';

class Settings {
  const Settings({
    this.ports = Protocol.defaultPorts,
    this.trustedOnly = false,
    this.checkUpdates = true,
    this.launchAtLogin = false,
    this.defaultPrinter,
    this.tlsPort = 28443,
    this.tlsHost = '',
    this.tlsCertificatePath = '',
    this.tlsKeyPath = '',
  });

  factory Settings.fromJson(Map<String, Object?> json) {
    final ports = (json['ports'] as List?)
        ?.whereType<int>()
        .where(isValidPort)
        .toList();
    final tlsPort = json['tlsPort'];
    return Settings(
      ports: ports == null || ports.isEmpty ? Protocol.defaultPorts : ports,
      trustedOnly: json['trustedOnly'] == true,
      checkUpdates: json['checkUpdates'] != false,
      launchAtLogin: json['launchAtLogin'] == true,
      defaultPrinter: json['defaultPrinter'] as String?,
      tlsPort: tlsPort is int && isValidPort(tlsPort) ? tlsPort : 28443,
      tlsHost: json['tlsHost'] as String? ?? '',
      tlsCertificatePath: json['tlsCertificatePath'] as String? ?? '',
      tlsKeyPath: json['tlsKeyPath'] as String? ?? '',
    );
  }

  /// Port dicoba berurutan; yang pertama bebas dipakai.
  final List<int> ports;

  /// Tolak sertifikat tak dikenal tanpa bertanya ke pengguna.
  final bool trustedOnly;

  /// Tanyakan versi baru ke GitHub tiap hari.
  final bool checkUpdates;
  final bool launchAtLogin;
  final String? defaultPrinter;

  final int tlsPort;
  final String tlsHost;
  final String tlsCertificatePath;
  final String tlsKeyPath;

  bool get tlsEnabled => tlsCertificatePath.isNotEmpty && tlsKeyPath.isNotEmpty;

  static bool isValidPort(int port) => port >= 1024 && port <= 65535;

  Map<String, Object?> toJson() => {
    'ports': ports,
    'trustedOnly': trustedOnly,
    'checkUpdates': checkUpdates,
    'launchAtLogin': launchAtLogin,
    'defaultPrinter': defaultPrinter,
    'tlsPort': tlsPort,
    'tlsHost': tlsHost,
    'tlsCertificatePath': tlsCertificatePath,
    'tlsKeyPath': tlsKeyPath,
  };

  Settings copyWith({
    List<int>? ports,
    bool? trustedOnly,
    bool? checkUpdates,
    bool? launchAtLogin,
    String? Function()? defaultPrinter,
    int? tlsPort,
    String? tlsHost,
    String? tlsCertificatePath,
    String? tlsKeyPath,
  }) => Settings(
    ports: ports ?? this.ports,
    trustedOnly: trustedOnly ?? this.trustedOnly,
    checkUpdates: checkUpdates ?? this.checkUpdates,
    launchAtLogin: launchAtLogin ?? this.launchAtLogin,
    defaultPrinter: defaultPrinter == null
        ? this.defaultPrinter
        : defaultPrinter(),
    tlsPort: tlsPort ?? this.tlsPort,
    tlsHost: tlsHost ?? this.tlsHost,
    tlsCertificatePath: tlsCertificatePath ?? this.tlsCertificatePath,
    tlsKeyPath: tlsKeyPath ?? this.tlsKeyPath,
  );
}

class SettingsStore {
  SettingsStore(this._store) : _value = Settings.fromJson(_store.readSync());

  final JsonStore _store;
  Settings _value;

  Settings get value => _value;

  Future<void> save(Settings settings) {
    _value = settings;
    return _store.write(settings.toJson());
  }
}
