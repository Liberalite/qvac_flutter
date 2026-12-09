// Text to speech into a WAV file: `textToSpeech`.
//
//   dart run example/qvac_speak.dart "Hello from QVAC." [--out speech.wav] [--voice F1]
//     [--model TTS_MULTILINGUAL_SUPERTONIC3_Q4_0]
import 'dart:io';

import 'package:qvac/io.dart';

import 'common.dart';

Future<void> main(List<String> args) async {
  final text = positional(args).join(' ');
  if (text.isEmpty) {
    stderr.writeln('usage: dart run example/qvac_speak.dart "<text>" [--out speech.wav] [--voice F1]');
    exitCode = 64;
    return;
  }
  final client = await startClient();
  try {
    final id = await loadFor(
      client,
      option(args, '--model', 'TTS_MULTILINGUAL_SUPERTONIC3_Q4_0'),
      ModelType.tts,
      config: {'ttsEngine': 'supertonic', 'language': 'en'},
    );
    final run = client.textToSpeech(modelId: id, text: text, voice: option(args, '--voice', 'F1'));
    await for (final chunk in run.chunkStream) {
      stderr.write('\r  ${chunk.samples.length} samples');
    }
    final speech = await run.result;
    final out = File(option(args, '--out', 'speech.wav'))..writeAsBytesSync(speech.toWav());
    stdout.writeln('\n${speech.seconds?.toStringAsFixed(2)} s at ${speech.sampleRate} Hz -> ${out.path}');
  } finally {
    await client.close();
  }
}
