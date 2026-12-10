# qvac

Unofficial pure-Dart client for [QVAC](https://qvac.tether.io/), Tether's local-AI SDK. It talks to the QVAC worker directly, with no Node.js and no HTTP server, so prompts and data stay on the device.

> Unofficial and community-built. Not made or endorsed by Tether.

- `package:qvac/qvac.dart` runs everywhere, the web included: the `bare-rpc` and `bare-stow` wire codec, `QvacClient` with a typed function, named as in the JS SDK, for every one of the worker's 54 methods (chat, batches, tools, decisions, reranking, embeddings, speech in and out, translation, OCR, images, video, worlds, music, brain signals, fine-tuning, sessions, the runtime and the model registry; [the full list](https://github.com/Liberalite/qvac_sdk/blob/main/docs/COVERAGE.md)), and `QvacServerClient` for a `qvac serve --openai` server.
- `package:qvac/io.dart` adds desktop support (macOS, Windows, Linux): `QvacWorker` starts the QVAC worker in Bare and talks to it, `QvacSupport` says whether this computer can run QVAC and why, and `QvacServerProcess` starts `qvac serve`.

For Flutter apps, including Android and iOS, use [`qvac_sdk`](https://pub.dev/packages/qvac_sdk). For the terminal, [`qvac_cli`](https://pub.dev/packages/qvac_cli).

## Set up once

The worker is QVAC's own runtime, installed from npm at pinned versions (needs Node.js 22.21 or newer, only to download):

```bash
dart run qvac:install_runtime   # into ~/.qvac_sdk/runtime
dart run qvac:bundle_runtime    # optional: one self-contained folder an app can carry
```

## Chat on this computer

```dart
import 'package:qvac/io.dart';

Future<void> main() async {
  final support = QvacSupport.check(detectQvacDevice());
  if (!support.allows()) return print(support.reason); // why QVAC cannot run here

  final client = QvacClient(await QvacWorker.start());
  try {
    final modelId = await client.loadModel(modelSrc: '/path/to/model.gguf', modelType: ModelType.llm);
    final run = client.completion(modelId: modelId, history: [const ChatMessage.user('Why run AI on-device?')]);
    await for (final event in run) {
      if (event.type == CompletionEventType.contentDelta) print(event.text);
    }
    print((await run.result).stats?.tokensPerSecond);
  } finally {
    await client.close();
  }
}
```

A registry model downloads on first use: `client.loadRegistryModel(QvacModels.QWEN3_600M_INST_Q4, onProgress: ...)`, after `client.assessModelFit([...])` says it fits.

Every error has a plain-sentence `message` and a stable `code`. More examples, one per capability, are in [example](https://github.com/Liberalite/qvac_sdk/tree/main/packages/qvac/example). Which devices run QVAC is in [SUPPORT.md](https://github.com/Liberalite/qvac_sdk/blob/main/docs/SUPPORT.md); how it works is in [ARCHITECTURE.md](https://github.com/Liberalite/qvac_sdk/blob/main/docs/ARCHITECTURE.md).

This version speaks QVAC SDK 0.26.0 (`supportedSdkVersion`).
