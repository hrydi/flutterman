import 'dart:io';

/// Path penuh ke berkas di System32, agar berkas bernama sama di folder aplikasi
/// (mis. hasil ekstrak di Downloads) tidak ikut terpakai.
String systemPath(String name) =>
    '${Platform.environment['SystemRoot'] ?? r'C:\Windows'}\\System32\\$name';
