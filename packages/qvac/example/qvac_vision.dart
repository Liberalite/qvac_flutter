// What is in a picture (`classify`), a bigger picture (`upscale`), and depth
// from a stereo pair (`estimateDisparity`).
//
//   dart run example/qvac_vision.dart classify photo.jpg      (MOBILENETV3_3CLASS_V3_FP16, 3.1 MB)
//   dart run example/qvac_vision.dart upscale small.png       (REALESRGAN_X4PLUS_ANIME_6B, 17.9 MB)
//   dart run example/qvac_vision.dart depth left.png right.png --model /path/stereo-depth.gguf
import 'dart:io';

import 'package:qvac/io.dart';

import 'common.dart';

Future<void> main(List<String> args) async {
  final words = positional(args);
  if (words.length < 2) {
    stderr.writeln('Usage: qvac_vision.dart classify|upscale <image> | depth <left> <right> --model <gguf>');
    exit(64);
  }
  final client = await startClient();
  try {
    switch (words.first) {
      case 'classify':
        final id = await loadFor(client, 'MOBILENETV3_3CLASS_V3_FP16', QvacModelType.ggmlClassification);
        for (final c in await client.classify(modelId: id, image: File(words[1]).readAsBytesSync(), topK: 3)) {
          stdout.writeln('${c.label}: ${(c.confidence * 100).toStringAsFixed(1)}%');
        }
      case 'upscale':
        final id = await loadFor(
          client,
          'REALESRGAN_X4PLUS_ANIME_6B',
          ModelType.diffusion,
          config: {
            'mode': 'upscale',
            'upscaler': {'tileSize': 128},
          },
        );
        final run = client.upscale(modelId: id, image: File(words[1]).readAsBytesSync());
        File('upscaled.png').writeAsBytesSync((await run.outputs).first);
        final stats = await run.stats;
        stdout.writeln('upscaled.png: ${stats?.width} x ${stats?.height}, ${stats?.upscaleMs} ms');
      case 'depth':
        final model = option(args, '--model', '');
        if (model.isEmpty) {
          throw ArgumentError('depth needs --model: QVAC 0.26.0 has no stereo-depth model to download');
        }
        final id = await loadFor(client, model, QvacModelType.ggmlStereoDepth);
        final map = await client.estimateDisparity(
          modelId: id,
          left: File(words[1]).readAsBytesSync(),
          right: File(words[2]).readAsBytesSync(),
        );
        final values = map.disparity;
        final max = values.reduce((a, b) => a > b ? a : b);
        stdout.writeln('${map.width} x ${map.height} disparity map; nearest point moved $max pixels');
      default:
        stderr.writeln('Unknown command ${words.first}');
    }
  } finally {
    await client.close();
  }
}
