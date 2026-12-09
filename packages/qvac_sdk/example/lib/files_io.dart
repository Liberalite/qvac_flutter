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
