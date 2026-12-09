// Speech to text from a recording (WAV, MP3, ...): `transcribe`.
//
//   dart run example/qvac_transcribe.dart recording.wav [--model WHISPER_TINY] [--segments]
import 'dart:io';

import 'package:qvac/io.dart';

import 'common.dart';

Future<void> main(List<String> args) async {
  final files = positional(args);
  if (files.isEmpty) {
    stderr.writeln('usage: dart run example/qvac_transcribe.dart <audio file> [--model WHISPER_TINY] [--segments]');
    exitCode = 64;
    return;
  }
  final client = await startClient();
  try {
    final id = await loadFor(client, option(args, '--model', 'WHISPER_TINY'), ModelType.whisper);
    final heard = await client.transcribe(
      modelId: id,
      audioChunk: QvacMedia.file(File(files.first).absolute.path),
      metadata: args.contains('--segments'),
    );
    stdout.writeln(heard.text.trim());
    for (final s in heard.segments) {
      stdout.writeln(
        '  ${(s.startMs / 1000).toStringAsFixed(2)}s to ${(s.endMs / 1000).toStringAsFixed(2)}s: ${s.text.trim()}',
      );
    }
  } finally {
    await client.close();
  }
}
