// Chat with a local GGUF model on this computer, on device. Set up once with
// `dart run qvac:install_runtime`, then:
//
//   dart run example/qvac_example.dart /path/to/model.gguf
//
// More examples, one per capability, sit beside this file (see README.md).
import 'dart:io';

import 'package:qvac/io.dart';

Future<void> main(List<String> args) async {
  final support = QvacSupport.check(detectQvacDevice());
  if (!support.allows()) {
    stderr.writeln(support.reason); // why QVAC cannot run on this computer
    exitCode = 1;
    return;
  }
  if (args.isEmpty) {
    stderr.writeln('Give the path of a .gguf chat model.');
    exitCode = 64;
    return;
  }

  final client = QvacClient(await QvacWorker.start());
  try {
    final modelId = await client.loadModel(modelSrc: args.first, modelType: ModelType.llm);
    final run = client.completion(modelId: modelId, history: [const ChatMessage.user('Why run AI on-device?')]);
    await for (final event in run) {
      if (event.type == CompletionEventType.contentDelta) stdout.write(event.text);
    }
    stdout.writeln('\n${(await run.result).stats?.tokensPerSecond?.toStringAsFixed(0)} tokens per second');
  } on QvacException catch (e) {
    stderr.writeln(e.message);
    exitCode = 1;
  } finally {
    await client.close();
  }
}
