import 'dart:io';
import 'dart:typed_data';

/// Reads a file the user picked.
Future<Uint8List> readPickedFile(String path) => File(path).readAsBytes();
