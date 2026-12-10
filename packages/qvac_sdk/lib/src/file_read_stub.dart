import 'dart:typed_data';

/// A browser has no file picker here (`QvacFilePicker.isSupported` is false).
Future<Uint8List> readPickedFile(String path) => throw UnsupportedError('A browser cannot read $path');
