import 'dart:typed_data';

/// The web has no files to read by path.
Future<Uint8List> readFileBytes(String path) => throw UnsupportedError('A browser cannot read $path by path.');

Future<String> saveTempFile(String name, List<int> bytes) => throw UnsupportedError('A browser cannot save files.');

const bool filesAvailable = false;

Future<String?> readSetting(String name) async => null;

Future<void> writeSetting(String name, String value) async {}
