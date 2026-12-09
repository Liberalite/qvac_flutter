// LoRA finetuning of a loaded chat model: `finetune`. The dataset folder
// holds the training files in the format @qvac/sdk's examples/finetune uses.
//
//   dart run example/qvac_finetune.dart --model /path/model.gguf --data ./train --out ./lora [--epochs 1]
import 'dart:io';

import 'package:qvac/io.dart';

import 'common.dart';

Future<void> main(List<String> args) async {
  final model = option(args, '--model', '');
  final data = option(args, '--data', '');
  if (model.isEmpty || data.isEmpty) {
    stderr.writeln('usage: dart run example/qvac_finetune.dart --model <model> --data <dir> --out <dir> [--epochs 1]');
    exitCode = 64;
    return;
  }
  final client = await startClient();
  try {
    final id = await loadFor(client, model, ModelType.llm);
    final run = client.finetune(
      modelId: id,
      options: FinetuneOptions(
        trainDatasetDir: File(data).absolute.path,
        outputParametersDir: File(option(args, '--out', 'lora')).absolute.path,
        validation: FinetuneValidation.split(0.05),
        numberOfEpochs: int.parse(option(args, '--epochs', '1')),
      ),
    );
    await for (final p in run.progressStream) {
      stderr.write('\r  epoch ${p.currentEpoch}, batch ${p.currentBatch}/${p.totalBatches}, loss ${p.loss}');
    }
    stdout.writeln('\n${(await run.result).status}');
  } finally {
    await client.close();
  }
}
