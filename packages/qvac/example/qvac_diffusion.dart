// Image generation: `diffusion`. Any sdcpp-generation model; most need
// companion files in modelConfig (text encoder, VAE), see @qvac/sdk's
// examples/diffusion-*.js for each family.
//
//   dart run example/qvac_diffusion.dart "a red fox in snow" --model /path/model.gguf [--steps 20]
import 'dart:io';

import 'package:qvac/io.dart';

import 'common.dart';

Future<void> main(List<String> args) async {
  final prompt = positional(args).join(' ');
  final model = option(args, '--model', '');
  if (prompt.isEmpty || model.isEmpty) {
    stderr.writeln('usage: dart run example/qvac_diffusion.dart "<prompt>" --model <model> [--steps 20]');
    exitCode = 64;
    return;
  }
  final client = await startClient();
  try {
    final id = await loadFor(client, model, ModelType.diffusion);
    final run = client.diffusion(
      modelId: id,
      prompt: prompt,
      width: 512,
      height: 512,
      steps: int.parse(option(args, '--steps', '20')),
    );
    await for (final tick in run.progressStream) {
      stderr.write('\r  step ${tick.step} of ${tick.totalSteps}');
    }
    final images = await run.outputs;
    for (var i = 0; i < images.length; i++) {
      File('image_$i.png').writeAsBytesSync(images[i]);
      stdout.writeln('\nimage_$i.png');
    }
  } finally {
    await client.close();
  }
}
