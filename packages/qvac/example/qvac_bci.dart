// Text from a recording of brain signals (`bciTranscribe`), and the same
// recording streamed in as if live (`bciTranscribeStream`). BCI_WINDOWED
// (87.8 MB) downloads on first use.
//
//   dart run example/qvac_bci.dart signals.bin
import 'dart:io';

import 'package:qvac/io.dart';

import 'common.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('Usage: qvac_bci.dart <neural-signal .bin file>');
    exit(64);
  }
  final client = await startClient();
  try {
    final id = await loadFor(
      client,
      'BCI_WINDOWED',
      QvacModelType.bciWhispercppTranscription,
      config: {
        'whisperConfig': {'language': 'en', 'temperature': 0.0},
        'bciConfig': {'dayIdx': 1},
      },
    );
    final whole = await client.bciTranscribe(modelId: id, neuralData: QvacMedia.file(args.first));
    stdout.writeln('whole file: ${whole.text}');

    stdout.write('streamed: ');
    final live = client.bciTranscribeStream(modelId: id, neuralData: File(args.first).openRead());
    await for (final update in live) {
      stdout.write(update.text);
    }
    stdout.writeln();
  } finally {
    await client.close();
  }
}
