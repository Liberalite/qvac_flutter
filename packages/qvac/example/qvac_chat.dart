// Chat with a local model through the QVAC worker, from plain Dart.
//
//   dart run example/qvac_chat.dart --model /path/to/model.gguf "Your question"
//
// Needs a QVAC runtime: run `dart run qvac:install_runtime` once, or set
// QVAC_RUNTIME_DIR to a folder made by `dart run qvac:bundle_runtime`.
import 'dart:io';

import 'package:qvac/io.dart';

Future<void> main(List<String> args) async {
  final modelIndex = args.indexOf('--model');
  if (modelIndex < 0 || modelIndex + 1 >= args.length) {
    stderr.writeln('usage: dart run example/qvac_chat.dart --model <file.gguf> [prompt]');
    exitCode = 64;
    return;
  }
  final model = args[modelIndex + 1];
  final rest = [...args]..removeRange(modelIndex, modelIndex + 2);
  final prompt = rest.isEmpty ? 'Explain in two sentences what a local AI model is.' : rest.join(' ');
  final verbose = Platform.environment['QVAC_VERBOSE'] == '1';

  final clock = Stopwatch()..start();
  final worker = await QvacWorker.start(onOutput: verbose ? (l) => stderr.writeln('  [worker] $l') : null);
  final client = QvacClient(worker);
  stderr.writeln('worker up in ${clock.elapsedMilliseconds} ms (SDK ${worker.runtime.sdkVersion}, ${worker.runtime})');

  try {
    clock.reset();
    final modelId = await client.loadModel(modelSrc: model, modelType: ModelType.llm, modelConfig: {'ctxSize': 4096});
    stderr.writeln('model loaded in ${clock.elapsedMilliseconds} ms');

    await for (final event in client.completion(modelId: modelId, history: [ChatMessage.user(prompt)])) {
      switch (event.type) {
        case CompletionEventType.contentDelta:
          stdout.write(event.text);
        case CompletionEventType.completionStats:
          final s = event.stats ?? const {};
          stderr.writeln(
            '\n${s['generatedTokens']} tokens, ${(s['tokensPerSecond'] as num?)?.toStringAsFixed(1)} tok/s, '
            'first token ${(s['timeToFirstToken'] as num?)?.round()} ms',
          );
        default:
          break;
      }
    }
    stdout.writeln();
    await client.unloadModel(modelId);
  } finally {
    await client.close();
  }
}
