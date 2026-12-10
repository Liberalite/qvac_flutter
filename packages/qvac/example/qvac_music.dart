// Music with ACE-Step: make a track from a caption (`audioGen`), describe a
// recording (`audioUnderstand`) and repaint part of it (`audioEdit`). The four
// ACE-Step files (text encoder, LM, DiT, VAE; 3.3 GB) download on first use.
//
//   dart run example/qvac_music.dart generate "warm ambient piano" [--seconds 10]
//   dart run example/qvac_music.dart understand song.wav
//   dart run example/qvac_music.dart edit song.wav "a bright synth solo" --from 10 --to 20
import 'dart:io';

import 'package:qvac/io.dart';

import 'common.dart';

Future<void> main(List<String> args) async {
  final words = positional(args);
  if (words.length < 2) {
    stderr.writeln('Usage: qvac_music.dart generate <caption> | understand <wav> | edit <wav> <caption>');
    exit(64);
  }
  final client = await startClient();
  try {
    // An AudioGen model is several files, named in its config.
    final id = await client.loadModel(
      modelType: QvacModelType.audiogenGgml,
      modelConfig: {
        'textEncModelSrc': QvacModels.AUDIOGEN_QWEN3_EMBEDDING_0_6B_Q8_0.src,
        'lmModelSrc': QvacModels.AUDIOGEN_ACESTEP_5HZ_LM_0_6B_Q8_0.src,
        'ditModelSrc': QvacModels.AUDIOGEN_ACESTEP_V15_TURBO_Q4_K_M.src,
        'vaeModelSrc': QvacModels.AUDIOGEN_VAE_BF16.src,
        // ACE-Step runs on the CPU unless asked: about 9 times slower here.
        'useGpu': true,
      },
      onProgress: (p) => stderr.write('\r${p.percentage.toStringAsFixed(0)}%'),
    );
    stderr.writeln();
    switch (words.first) {
      case 'generate':
        final run = client.audioGen(
          modelId: id,
          caption: words.skip(1).join(' '),
          duration: double.parse(option(args, '--seconds', '10')),
        );
        await for (final p in run.progressStream) {
          stderr.write('\r$p   ');
        }
        File('track.wav').writeAsBytesSync((await run.audio).toWav());
        stdout.writeln('\ntrack.wav, seed ${(await run.stats)?.metadata?.seed}');
      case 'understand':
        final d = await client.audioUnderstand(modelId: id, sourceAudio: QvacMedia.file(words[1])).description;
        stdout.writeln('${d.caption}\n${d.bpm} bpm, ${d.keyScale}, ${d.timeSignature}, ${d.vocalLanguage}');
      case 'edit':
        final run = client.audioEdit(
          modelId: id,
          sourceAudio: QvacMedia.file(words[1]),
          operations: [
            AudioEditOperation.repaint(
              caption: words.skip(2).join(' '),
              start: double.parse(option(args, '--from', '10')),
              end: double.parse(option(args, '--to', '20')),
            ),
          ],
        );
        File('edited.wav').writeAsBytesSync((await run.audio).toWav());
        stdout.writeln('edited.wav');
      default:
        stderr.writeln('Unknown command ${words.first}');
    }
  } finally {
    await client.close();
  }
}
