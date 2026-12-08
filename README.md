# qvac_flutter

**Run [QVAC](https://qvac.tether.io/) local AI from Dart and Flutter.**
On desktop the app talks to the QVAC worker directly, with no Node.js and no HTTP server. On every other platform, the web included, it talks to a `qvac serve` server.

> Unofficial and community-built. Not made or endorsed by Tether. Preview quality: APIs will change.

![The example app on macOS: Qwen3 4B answering on-device through the QVAC worker, 140 tokens per second](docs/images/example-macos-on-device.png)

*The example app on an M5 Max: Qwen3 4B running in the QVAC worker on this Mac, driven from Flutter. 72 tokens at 140 tok/s, first token in 39 ms, as reported by the worker. The local file path is blurred.*

## What works today

| Platform | On-device (QVAC worker) | Through a QVAC server |
|---|---|---|
| macOS (Apple silicon) | **Works.** Tested here, including the Flutter app. | **Works.** Tested here. |
| Linux, Windows | Same code path as macOS. Not yet run on those systems. | Same code as macOS. |
| Android | Planned: Bare Kit behind a byte pipe ([roadmap](docs/ROADMAP.md#phase-2-android)) | Works (HTTP) |
| iOS | Planned: bare-kit-swift behind the same pipe ([roadmap](docs/ROADMAP.md#phase-3-ios)) | Works (HTTP) |
| Web | Not possible: a browser has no Bare runtime | Works (HTTP); the example builds for web |

Measured on 2026-12-08 on an Apple M5 Max (128 GB, macOS 26.7.3) with QVAC SDK 0.26.0 and Bare 1.40.0. Details are in [docs/BENCHMARKS.md](docs/BENCHMARKS.md).

| | Result |
|---|---|
| Worker start, from Dart | 519 ms |
| Load Qwen3 4B Q4 (2.5 GB GGUF) | 4.2 s |
| Generation, Qwen3 4B | 140 to 147 tok/s; first token 39 to 42 ms |
| Unit tests | 48 (`packages/qvac`) + 4 (`qvac_flutter`) + 2 (example) pass |
| Live tests against the real worker | 2 of 2 pass, including cancelling mid-reply and reusing the worker |

## How it works

QVAC runs its models in a **worker** on the [Bare](https://bare.pears.com/) runtime. The official JS, Python and Kotlin clients reach the worker over `bare-rpc`, framed by `bare-stow`, carrying the contract's JSON. This package ports those three wire formats to Dart, byte for byte, and checks them against vectors encoded by Holepunch's own JS libraries.

```mermaid
flowchart LR
  subgraph app["Your Flutter or Dart app"]
    UI["Widgets / QvacChatController"] --> C["QvacClient<br/>(54-method contract)"]
    C --> RPC["bare-rpc + bare-stow<br/>(pure Dart)"]
    C2["QvacServerClient<br/>(OpenAI API)"]
  end
  RPC -- "loopback socket<br/>one-time token" --> B["bridge.mjs<br/>(Bare)"]
  B --> W["QVAC worker<br/>@qvac/sdk 0.26.0"]
  W --> E["llama.cpp, Whisper,<br/>TTS, OCR, diffusion"]
  E --> G["Metal / Vulkan / CUDA"]
  C2 -- "HTTPS" --> S["qvac serve --openai<br/>(any machine)"]
  S --> W2["QVAC worker"]
```

The official clients hand the worker an inherited socket. Dart's `Process` cannot pass one, so the desktop host starts a short bridge script in Bare that dials back to a loopback port, proves itself with a one-time 32-byte token, and runs the SDK's own worker shim over that connection. From there on the bytes are identical to every other client's. The full design, and why the `bare-sidecar` build of Bare cannot be used, is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Quick start

### Desktop, on-device

```bash
# once: download the pinned QVAC runtime into ~/.qvac_flutter/runtime (needs npm)
cd packages/qvac && dart run qvac:install_runtime

# chat from plain Dart with any local GGUF model
dart run example/qvac_chat.dart --model /path/to/model.gguf "Why run AI on-device?"
```

```dart
import 'package:qvac/io.dart';

final client = QvacClient(await QvacWorker.start());
final modelId = await client.loadModel(modelSrc: '/path/to/model.gguf', modelType: ModelType.llm);
await for (final e in client.completion(modelId: modelId, history: [ChatMessage.user('Hello')])) {
  if (e.type == CompletionEventType.contentDelta) stdout.write(e.text);
}
await client.close(); // stops the worker
```

### Any platform, through a QVAC server

```dart
import 'package:qvac/qvac.dart';

final server = QvacServerClient(Uri.parse('http://127.0.0.1:11435/v1/'));
await for (final d in server.chatStream(model: 'my-llm', messages: [ChatMessage.user('Hello')])) {
  stdout.write(d.text);
}
```

### The Flutter example

```bash
cd packages/qvac_flutter/example
flutter run -d macos   # or windows, linux, chrome, an Android or iOS device
```

Pick **On this device** and give it a `.gguf` path, or **QVAC server** and a server URL and model alias. For a scripted demo: `--dart-define=QVAC_MODEL=/path/model.gguf --dart-define=QVAC_PROMPT="..."`. The macOS example runs without the App Sandbox, because it starts Bare from your runtime folder and reads models anywhere on disk; a shipped app bundles both instead ([roadmap, phase 1](docs/ROADMAP.md#phase-1-desktop-production)).

## Repository

```
packages/qvac/            pure Dart: wire codec, bare-rpc client, typed client, server client,
                          desktop worker host (io.dart), runtime installer, examples, tests
packages/qvac_flutter/    Flutter: chat backends, QvacChatController, on-device/web switch
  example/                chat app for macOS, Windows, Linux, web, Android, iOS
contract/0.26.0/          the QVAC worker contract (54 methods, 139 types, model catalog) + SHA256SUMS
tool/                     export_contract.sh, golden_vectors.mjs
docs/                     ARCHITECTURE, ROADMAP, SCAN, BENCHMARKS
```

## Tests

```bash
dart pub get
(cd packages/qvac && dart test -x live)                 # 48 unit tests, no runtime needed
(cd packages/qvac_flutter && flutter test)              # controller tests
(cd packages/qvac_flutter/example && flutter test)      # widget tests
# against the real worker (needs the runtime and a local GGUF):
(cd packages/qvac && QVAC_LIVE_MODEL=/path/model.gguf dart test -t live)
```

## Roadmap

1. **Desktop production:** typed Dart generated from the contract, the runtime bundled inside the app (signed, sandbox-friendly), model download progress, the streaming audio methods.
2. **Android:** Bare Kit runs the worker; Kotlin only pipes bytes, so the same Dart `bare-rpc` client runs on every platform.
3. **iOS:** bare-kit-swift behind the same byte pipe.
4. **Web:** server route today; an in-browser WebGPU engine is a research question for the QVAC team.

Each phase has its steps, size estimate and exit test in [docs/ROADMAP.md](docs/ROADMAP.md). What was read to build this, with versions and commits, is in [docs/SCAN.md](docs/SCAN.md).

## License

Apache-2.0, like QVAC itself. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
