import 'dart:io';
import 'dart:typed_data';

/// Reads a file the app may open (in a sandboxed macOS app: inside its container).
Future<Uint8List> readFileBytes(String path) => File(path).readAsBytes();

/// Writes [bytes] to the app's temporary folder and returns the path.
Future<String> saveTempFile(String name, List<int> bytes) async {
  final file = File('${Directory.systemTemp.path}${Platform.pathSeparator}$name');
  await file.writeAsBytes(bytes);
  return file.path;
}

const bool filesAvailable = true;

/// Where the example keeps its two settings: `Library/Application Support`
/// under the app's home, which on macOS and iOS is the app's own container.
File _setting(String name) {
  final home = Platform.environment['HOME'] ?? Directory.systemTemp.path;
  return File('$home/Library/Application Support/qvac_sdk_example/$name');
}

Future<String?> readSetting(String name) async {
  final f = _setting(name);
  return await f.exists() ? f.readAsString() : null;
}

Future<void> writeSetting(String name, String value) async {
  final f = _setting(name);
  await f.parent.create(recursive: true);
  await f.writeAsString(value);
}
