// A short video from a prompt (`video`), and a world to walk from one picture
// (`worldCreateScene`, `worldStep`). Both need large models: Wan 2.2 TI2V 5B
// with its text encoder and VAE (16.3 GB), and ABot World 0.5B with its
// encoder and VAEs (13.4 GB). They download on first use.
//
//   dart run example/qvac_video_world.dart video "a sailboat on a calm bay"
//   dart run example/qvac_video_world.dart world first-frame.jpg "a forest path"
import 'dart:io';

import 'package:qvac/io.dart';

import 'common.dart';

Future<void> main(List<String> args) async {
  final words = positional(args);
  if (words.length < 2) {
    stderr.writeln('Usage: qvac_video_world.dart video <prompt> | world <image> <prompt>');
    exit(64);
  }
  final client = await startClient();
  try {
    if (words.first == 'video') {
      final id = await client.loadRegistryModel(
        QvacModels.WAN2_2_TI2V_5B_Q5_K_S,
        modelConfig: {
          'mode': 'video',
          't5XxlModelSrc': QvacModels.UMT5_XXL_FP16.src,
          'vaeModelSrc': QvacModels.WAN_2_2_COMFYUI_REPACKAGED_VAE.src,
        },
        onProgress: (p) => stderr.write('\r${p.percentage.toStringAsFixed(0)}%'),
      );
      final run = client.video(modelId: id, prompt: words.skip(1).join(' '), videoFrames: 17, fps: 16);
      await for (final tick in run.progressStream) {
        stderr.write('\r$tick');
      }
      File('video.avi').writeAsBytesSync((await run.outputs).first);
      stdout.writeln('\nvideo.avi: ${(await run.stats)?.videoFrames} frames');
    } else {
      final id = await client.loadRegistryModel(
        QvacModels.ABOT_WORLD_0_5B_Q8_0,
        modelConfig: {
          'mode': 'world',
          'taehvModelSrc': QvacModels.ABOT_WORLD_0_5B_LF_TAEHV_VAE.src,
          't5XxlModelSrc': QvacModels.UMT5_XXL_ENC_Q8_0.src,
          'vaeModelSrc': QvacModels.ABOT_WORLD_0_5B_LF_WAN_VAE.src,
        },
        onProgress: (p) => stderr.write('\r${p.percentage.toStringAsFixed(0)}%'),
      );
      final scene = await client.worldCreateScene(
        modelId: id,
        prompt: words.skip(2).join(' '),
        image: File(words[1]).readAsBytesSync(),
      );
      stdout.writeln('\nworld ready in ${scene.stats?.sceneCreateMs} ms');
      // Walk forward for one block, then turn left for one.
      for (final keys in [
        {WalkKey.w},
        {WalkKey.w, WalkKey.a},
      ]) {
        final frames = await client.worldStep(modelId: id, keys: keys).frames;
        for (final (i, f) in frames.indexed) {
          File('world_${keys.map((k) => k.wire).join()}_$i.png').writeAsBytesSync(f);
        }
        stdout.writeln('${keys.map((k) => k.wire).join('+')}: ${frames.length} frames');
      }
    }
  } finally {
    await client.close();
  }
}
