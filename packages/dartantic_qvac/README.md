# dartantic_qvac

Unofficial [dartantic_ai](https://pub.dev/packages/dartantic_ai) provider for [QVAC](https://qvac.tether.io/), Tether's local AI. Your `Agent`'s chat, tool calls, typed output and embeddings run in the QVAC worker on the device: no cloud, no API key, nothing leaves the machine.

> Unofficial and community-built. Not made or endorsed by Tether or by the dartantic authors.

## Switch an agent to QVAC

```dart
import 'package:dartantic_ai/dartantic_ai.dart';
import 'package:dartantic_qvac/dartantic_qvac.dart';

Agent.providerFactories['qvac'] = QvacProvider.new; // once, at startup

final agent = Agent('qvac:QWEN3_1_7B_INST_Q4'); // was Agent('openai:gpt-4o')
final reply = await agent.send('Why run AI on-device?');
```

Model names are QVAC registry names (`QvacModels` in package `qvac`). A registry model downloads on first use, after the worker says it fits in this device's memory; until then nothing is downloaded. Every agent shares one worker and keeps loaded models for the next request; `QvacSession.shared.close()` stops it.

## Where it runs

- **macOS, Windows, Linux**: set up once with `dart run qvac:install_runtime` (package [`qvac`](https://pub.dev/packages/qvac)). `QvacSession.shared` starts the worker on first use, or says in a plain sentence why this computer cannot run QVAC.
- **Flutter apps, Android and iOS too**: connect through [`qvac_sdk`](https://pub.dev/packages/qvac_sdk):

  ```dart
  final session = QvacSession(connect: () async => (await connectQvac()).client);
  Agent.providerFactories['qvac'] = () => QvacProvider(session: session);
  ```

- **A local model file**: a model string cannot carry a path, so name the provider directly: `Agent.forProvider(QvacProvider(), chatModelName: '/path/to/model.gguf')`.

## What works

| dartantic feature | QVAC |
|---|---|
| Streaming chat (`sendStream`, `send`) | yes |
| Tools: calls, results, multi-round | yes |
| Typed output (`sendFor`, an output schema) | yes, without tools in the same request |
| Thinking (`enableThinking`) | yes, for models that think |
| Embeddings (`embedQuery`, `embedDocuments`) | yes |
| Usage (prompt and reply tokens) | yes, from the worker's counters |
| Images in messages, media generation | not yet: use `QvacClient` from package `qvac` |

`QvacChatOptions` sets the context size (`contextSize`, applied when the model loads), the reply limit (`maxTokens`) and any other of the worker's generation parameters.

Errors are plain sentences: a model name that is not in the registry, a model that does not fit in memory, a device QVAC cannot run on.

The [example](https://github.com/Liberalite/qvac_sdk/blob/main/packages/dartantic_qvac/example/dartantic_qvac_example.dart) runs an agent with a tool on this computer. Tested against dartantic_ai 3.4.2 and dartantic_interface 4.0.1, with QVAC SDK 0.26.0.
