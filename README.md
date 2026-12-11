# qvac_sdk

**Run [QVAC](https://qvac.tether.io/) local AI from Dart and Flutter.**
On the device (desktop, and Android 10+ phones) the app talks to the QVAC worker directly, with no Node.js and no HTTP server, and nothing leaves the device. Where QVAC cannot run, `connectQvac` says so with the plain reason. A `qvac serve` server is only ever the app's explicit choice (`connectQvacServer`), and the web's only route.

> Unofficial and community-built. Not made or endorsed by Tether. Preview quality: APIs will change.

Credit where it is due: [`qvac_flutter`](https://pub.dev/packages/qvac_flutter) by SebastianKumor is an earlier community package that brought QVAC to Flutter, with Whisper speech to text as its model package; this one talks to the QVAC worker from pure Dart, covers its whole contract (chat, embeddings, speech in and out, translation, OCR, images and more), and its core, `qvac`, also works without Flutter.

![The example app on macOS: Qwen3 4B answering on-device through the QVAC worker, 140 tokens per second](docs/images/example-macos-on-device.png)

*The example app on an M5 Max: Qwen3 4B running in the QVAC worker on this Mac, driven from Flutter. 72 tokens at 140 tok/s, first token in 39 ms, as reported by the worker. The local file path is blurred.*

## Every screen of the example app

Each picture is the macOS example app showing a result the QVAC worker made on an Apple M5 Max (128 GB), on 2026-12-11. A test drove the app the way a person would (pick the screen, Run on this device, Load, press the screen's button) and saved the screen: `--dart-define=QVAC_SHOWCASE=1` in [`integration_test/showcase.dart`](packages/qvac_sdk/example/integration_test/showcase.dart). Times are from that run, with the model already on disk; the chat speed and first token are the worker's own figures. Click a picture for the full size.

| Screen | What it did | Model | Time |
|---|---|---|---|
| [<img src="docs/images/screen-chat.png" width="280" alt="Chat screen: Qwen3 4B answers in three sentences">](docs/images/screen-chat.png) | **Chat.** Answered "Why run AI on the user's own device?" in three sentences. | Qwen3 4B Instruct 2507 Q4_K_M, a 2.5 GB file | 55 tokens at 146 tok/s, first token 38 ms |
| [<img src="docs/images/screen-translate.png" width="280" alt="Translate screen: English to Spanish">](docs/images/screen-translate.png) | **Translate.** "Running AI on the device keeps your words on it." into Spanish. | `BERGAMOT_EN_ES`, 31.6 MB | 0.2 s |
| [<img src="docs/images/screen-search.png" width="280" alt="Search screen: the Titan sentence ranks first">](docs/images/screen-search.png) | **Search.** Indexed 4 sentences, then "Which moon has methane lakes?" ranked the Titan sentence first (score 0.703). | `EMBEDDINGGEMMA_300M_Q4_0`, 280.5 MB | 0.3 s for both |
| [<img src="docs/images/screen-voice-in.png" width="280" alt="Voice in screen: the transcript">](docs/images/screen-voice-in.png) | **Voice in.** Heard the Voice out screen's speech, word for word: "Hello, this voice was made on this device by QVAC." | `WHISPER_TINY`, 77.7 MB, with Silero VAD | 0.1 s |
| [<img src="docs/images/screen-voice-out.png" width="280" alt="Voice out screen: 4.41 s of speech">](docs/images/screen-voice-out.png) | **Voice out.** Spoke one sentence: 4.41 s of audio at 44.1 kHz, voice F1. | `TTS_MULTILINGUAL_SUPERTONIC3_Q4_0`, 84.7 MB | 0.3 s |
| [<img src="docs/images/screen-music.png" width="280" alt="Music screen: a track and its description">](docs/images/screen-music.png) | **Music.** Made 9.8 s of 48 kHz music, then described that track (143 bpm, G minor). The description says synth, not the piano asked for. | ACE-Step 1.5 Turbo, 4 files, 3.3 GB | made in 3.3 s, described in 4.0 s |
| [<img src="docs/images/screen-images.png" width="280" alt="Images screen: a lighthouse at sunset">](docs/images/screen-images.png) | **Images.** "A lighthouse on a cliff at sunset, oil painting", 512 x 512, 20 steps. | `SD_V2_1_1B_Q4_0`, 2.2 GB | 9.8 s |
| [<img src="docs/images/screen-upscale.png" width="280" alt="Upscale screen: the lighthouse at 2048 px">](docs/images/screen-upscale.png) | **Upscale.** Enlarged the Images picture 4 times, to 2048 x 2048, on the GPU. | `REALESRGAN_X4PLUS_ANIME_6B`, 17.9 MB | 12.7 s |
| [<img src="docs/images/screen-read-text.png" width="280" alt="Read text screen: four blocks of text">](docs/images/screen-read-text.png) | **Read text.** Read a card of three printed lines the test drew, as 4 blocks (the last line split in two), each with its confidence. | `OCR_LATIN` | 3.5 s |
| [<img src="docs/images/screen-classify.png" width="280" alt="Classify screen: food 70.8%">](docs/images/screen-classify.png) | **Classify.** QVAC's own test photo of a meal: food 70.8%, other 22.4%, report 6.8%. | `MOBILENETV3_3CLASS_V3_FP16`, 3.1 MB | 0.1 s |
| [<img src="docs/images/screen-models.png" width="280" alt="Models screen: the registry search">](docs/images/screen-models.png) | **Models.** Searched the registry for "whisper tiny" (21 matches); `WHISPER_TINY` shows Loaded and that it fits. | the QVAC registry, 531 models | |
| [<img src="docs/images/screen-status.png" width="280" alt="Status screen: device, capabilities, loaded models">](docs/images/screen-status.png) | **Status.** The worker's view of this Mac, its 19 capabilities and the 9 models loaded so far. | | |
| [<img src="docs/images/screen-device.png" width="280" alt="Device screen: runs QVAC, measured">](docs/images/screen-device.png) | **Device.** What `QvacSupport` says about this Mac: runs QVAC, measured. | | |

Not pictured: **Video**, because one clip takes about 14 minutes and at the screen's quick size most come out broken into blocks ([BENCHMARKS.md](docs/BENCHMARKS.md)); **World**, because ABot World's 13.4 GB of files were not on this Mac. Both screens are in the app.

## Run it yourself on a Mac

Needs an Apple silicon Mac with Flutter 3.47.9 and Xcode, and Node.js 22.21 or newer (only to download QVAC's runtime once). Each step says what you see when it worked.

1. Get the code.
   ```bash
   git clone https://github.com/Liberalite/qvac_sdk.git
   ```
   ```bash
   cd qvac_sdk && flutter pub get
   ```
   You see: `Got dependencies!`

2. Install QVAC's runtime, pinned (once, about 30 s).
   ```bash
   cd packages/qvac && dart run qvac:install_runtime
   ```
   You see: `Ready: QVAC 0.26.0 in /Users/<you>/.qvac_sdk/runtime.`

3. First chat, in the terminal, with `qvac_cli`. The first time, it downloads Llama 3.2 1B (773 MB) from QVAC's registry into `~/.qvac/models`.
   ```bash
   cd ../qvac_cli && dart run qvac_cli chat -m LLAMA_3_2_1B_INST_Q4_0 "Why run AI on the user's own device? One sentence."
   ```
   You see: a one-sentence answer, then a line such as `(31 tokens, 57 per second, first token in 283 ms)`.

4. The same model from plain Dart.
   ```bash
   cd ../qvac && dart run example/qvac_chat.dart --model ~/.qvac/models/*_Llama-3.2-1B-Instruct-Q4_0.gguf "Why run AI on the user's own device? One sentence."
   ```
   You see: `worker up in ... ms`, `model loaded in ... ms`, the answer, then a line such as `31 tokens, 283.4 tok/s, first token 13 ms`.

5. Pack the runtime the app carries (once, about 2 s, downloads nothing).
   ```bash
   dart run qvac:bundle_runtime
   ```
   You see: `Done in ... ms: /Users/<you>/.qvac_sdk/bundle/darwin-arm64`

6. Start the example app.
   ```bash
   cd ../qvac_sdk/example && flutter run -d macos
   ```
   You see: the app's window, on the Chat screen.

7. Chat in the app: press **Choose a file**, press Cmd+Shift+G, type `~/.qvac/models`, pick the file ending in `_Llama-3.2-1B-Instruct-Q4_0.gguf`, press **Load**, then type a message and press Enter.
   You see: the answer streaming in, with tokens per second under it.

Every other screen works the same way: pick it in the side menu, press **Run on this device**, then **Load**. Each loads its model from QVAC's registry and downloads it on first use; the button or the suggestion under the field shows its size.

## Packages

| Package | For | What it gives you |
|---|---|---|
| [`qvac`](packages/qvac) | any Dart program | a typed function for each of the 54 worker methods ([coverage](docs/COVERAGE.md)), the wire client, the desktop worker host, the device check, the runtime tools |
| [`qvac_sdk`](packages/qvac_sdk) | Flutter apps | `connectQvac` on macOS, Windows, Linux, Android and iOS; a controller and a ready-made screen for every feature (chat, voice, search, images, upscaling, OCR, classification, translation, music, video, worlds, the worker's status, model downloads); `QvacFilePicker` for sandboxed apps |
| [`qvac_sdk_platform_interface`](packages/qvac_sdk_platform_interface), [`qvac_sdk_android`](packages/qvac_sdk_android), [`qvac_sdk_ios`](packages/qvac_sdk_ios), [`qvac_sdk_desktop`](packages/qvac_sdk_desktop) | come with `qvac_sdk` | each platform's code, federated: apps depend on `qvac_sdk` alone |
| [`qvac_cli`](packages/qvac_cli) | the terminal | `qvac_cli setup`, `chat`, `transcribe`, `models`, `fit` and a tool-calling `bench` |
| [`dartantic_qvac`](packages/dartantic_qvac) | dartantic_ai apps | `Agent('qvac:QWEN3_1_7B_INST_Q4')`: chat, tools, typed output and embeddings on device |

All eight are version 0.1.0 and ready for pub.dev; publishing is the owner's call.

## What works today

| Platform | On-device (QVAC worker) | Through a QVAC server (only if the app chooses one) |
|---|---|---|
| macOS (Apple silicon) | **Works.** Tested here, including the Flutter app. | **Works.** Tested here. |
| macOS, x64 app under Rosetta 2 | **Works**, on the GPU: 125 tok/s, measured here | Works |
| Intel Mac | Untested: QVAC documents Apple silicon only ([SUPPORT.md](docs/SUPPORT.md#intel-macs)) | Works |
| Linux, Windows | **The worker starts and answers** on Ubuntu (x64, arm64) and Windows x64, also inside the example app, in CI on every pull request ([SUPPORT.md](docs/SUPPORT.md#ci)). No model run there yet. | Same code as macOS. |
| Android 10+, arm64 phone | **Built, not yet run on a phone:** the worker runs in the app on Bare Kit behind a byte pipe; the arm64 APK builds and carries it ([SUPPORT.md](docs/SUPPORT.md#android)). Older and 32-bit phones and emulators: not supported, with the reason. | Works (HTTP) |
| iOS 17+, iPhone and iPad | **Built, run on the simulator, not yet on an iPhone:** the worker runs in the app on Bare Kit (JavaScriptCore, so a free Apple account can sign) behind the same byte pipe; the signed device build carries it ([SUPPORT.md](docs/SUPPORT.md#ios)). iOS 15 and 16: not supported, with the reason. | Works (HTTP) |
| Web | Not possible: a browser has no Bare runtime | Works (HTTP); the example builds for web |

Every OS, version and CPU, each marked measured or from QVAC's docs, is in [docs/SUPPORT.md](docs/SUPPORT.md). `QvacSupport` applies that table at run time. `connectQvac` runs QVAC on the device only: where it cannot run, it throws `QvacNotSupportedException` with the plain reason, and it never switches to a server by itself (owner decision, 2026-12-09: QVAC's promise is that no data leaves the device).

Measured on 2026-12-08 on an Apple M5 Max (128 GB, macOS 26.7.3) with QVAC SDK 0.26.0 and Bare 1.40.0. Details are in [docs/BENCHMARKS.md](docs/BENCHMARKS.md).

| | Result |
|---|---|
| Worker start, from Dart | 519 ms |
| Load Qwen3 4B Q4 (2.5 GB GGUF) | 4.2 s |
| Generation, Qwen3 4B | 140 to 147 tok/s; first token 39 to 42 ms |
| Live transcription (Whisper Tiny, streamed in 100 ms chunks) | heard "The quick brown fox jumps over the lazy dog." word for word |
| Bundled worker (`qvac bundle sdk`) start, warm | 263 ms |
| Self-contained runtime folder (Bare, bridge, worker, 37 add-ons, no JavaScript files) | 211.9 MB, built in 2.0 s; warm start 260 ms |
| macOS example with that folder inside the `.app`, signed | chats: 143 tok/s without the App Sandbox, 130 tok/s with it (one run each); its Bare runs in the app's sandbox |
| Unit tests (2026-12-09) | 255 (`packages/qvac`) + 82 (`qvac_sdk`) + 6 (example) + 6 (`qvac_sdk_platform_interface`) + 4 (`qvac_sdk_android`) + 4 (`qvac_sdk_ios`) + 2 (`qvac_sdk_desktop`) + 12 (`qvac_cli`) + 8 (`dartantic_qvac`) pass |
| Live tests against the real worker (2026-12-09) | 45 of 45 pass with a local Qwen3 4B and the approved downloads (`QVAC_LIVE_DOWNLOAD=1`, 1.6 GB); the methods whose models were not approved are listed with their sizes in [docs/COVERAGE.md](docs/COVERAGE.md) |

## How it works

QVAC runs its models in a **worker** on the [Bare](https://bare.pears.com/) runtime. The official JS, Python and Kotlin clients reach the worker over `bare-rpc`, framed by `bare-stow`, carrying the contract's JSON. This package ports `bare-rpc` and `compact-encoding` to Dart, byte for byte, and checks them against vectors encoded by Holepunch's own JS libraries; the `bare-stow` side is Tether's own Dart package, [`bare_stow_host`](https://pub.dev/packages/bare_stow_host).

```text
  Your Flutter or Dart app
  ----------------------------------------------------------------------
  Widgets / QvacChatController
            |
  QvacClient (54-method contract)            QvacServerClient (OpenAI API)
            |                                          |
  bare-rpc (Dart) + bare_stow_host (Tether)            |
  ----------|------------------------------------------|----------------
            | loopback socket, one-time token          | HTTPS
            |                                          |
  bridge.mjs (Bare)                          qvac serve --openai (any machine)
            |                                          |
  QVAC worker (@qvac/sdk 0.26.0)             QVAC worker
            |
  llama.cpp, Whisper, TTS, OCR, diffusion
            |
  Metal / Vulkan / CUDA
```

The official clients hand the worker an inherited socket. Dart's `Process` cannot pass one, so the desktop host starts a short bridge script in Bare that dials back to a loopback port, proves itself with a one-time 32-byte token, and runs the SDK's own worker shim over that connection. From there on the bytes are identical to every other client's. The full design, and why the `bare-sidecar` build of Bare cannot be used, is in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md).

## Quick start

### Desktop, on-device

```bash
# once: download the pinned QVAC runtime into ~/.qvac_sdk/runtime (needs npm)
cd packages/qvac && dart run qvac:install_runtime

# chat from plain Dart with any local GGUF model
dart run example/qvac_chat.dart --model /path/to/model.gguf "Why run AI on-device?"

# the folder a shipped app carries (Bare + packed bridge + bundled worker, no node_modules),
# written to ~/.qvac_sdk/bundle/<host>; needs Node.js, downloads nothing
dart run qvac:bundle_runtime
QVAC_RUNTIME_DIR=~/.qvac_sdk/bundle/darwin-arm64 dart run example/qvac_chat.dart --model /path/to/model.gguf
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

### Registry models, typed calls, live transcription

```dart
// 531 registry models, named as in the JS, Python and Kotlin SDKs.
final fit = await client.assessModelFit([QvacModels.QWEN3_600M_INST_Q4]);
final chatId = await client.loadRegistryModel(QvacModels.QWEN3_600M_INST_Q4,
    onProgress: (p) => print('${p.percentage.toStringAsFixed(0)}%'));

// The raw layer: all 54 contract methods, typed by request, returning the worker's JSON.
final raw = await client.api.getSystemResources();

// Live speech-to-text: stream raw 16 kHz f32le audio in, text comes out.
final whisperId = await client.loadRegistryModel(QvacModels.WHISPER_TINY,
    modelConfig: {'audioFormat': 'f32le', 'vadModelSrc': QvacModels.VAD_SILERO_5_1_2.src});
await for (final text in client.transcribeStream(modelId: whisperId, audio: microphone)) {
  stdout.write(text);
}
```

### The JS SDK's calls, typed

```dart
// Each method has the @qvac/sdk 0.26.0 name; long calls return a run:
// a stream of what arrives plus a `result` (the JS handle's promises).
final run = client.completion(modelId: chatId, history: [ChatMessage.user('Hi')]);
await for (final e in run.events) { /* contentDelta, toolCall, completionStats, ... */ }
final done = await run.result;            // CompletionFinal: contentText, toolCalls, stats, stopReason

final heard = await client.transcribe(modelId: whisperId, audioChunk: QvacMedia.file('memo.wav'));
final speech = await client.textToSpeech(modelId: ttsId, text: 'Hello.', voice: 'F1').result;  // .toWav()
final es = await client.translate(modelId: nmtId, modelType: 'nmt', text: 'Good morning.', to: 'es').text;
final blocks = await client.ocr(modelId: ocrId, image: QvacMedia.file('page.png')).blocks;
final images = await client.diffusion(modelId: sdId, prompt: 'a red fox in snow').outputs;
final vectors = (await client.embedBatch(modelId: embedId, inputs: docs)).embedding;
final index = await client.createVectorIndex(dim: vectors.first.length);  // retrieval: 0.26.0 has no `rag` call
await client.cancel(requestId: run.requestId);

// Every other contract method too, named as in the JS SDK (docs/COVERAGE.md):
final tokens = await client.calcTokens(modelId: chatId, history: [ChatMessage.user('Hi')]);
final answer = await client.completionOrchestrate(modelId: chatId,       // the worker runs the tool loop
    history: [ChatMessage.user('Weather in Tokyo?')], tools: [weatherToolSchema],
    toolHandlers: {'get_weather': (args) => {'temperatureC': 21}}).result;
final session = client.openSession(name: 'background-job');                  // own leases, closed together
final device = await client.getSystemResources(sample: true);

// Can this device run it? Measured, documented by QVAC, untested or unsupported, and why.
final support = QvacSupport.check(detectQvacDevice());
```

Runnable examples are in [`packages/qvac/example`](packages/qvac/example): `qvac_chat`, `qvac_transcribe`, `qvac_speak`, `qvac_translate`, `qvac_ocr`, `qvac_search`, `qvac_diffusion`, `qvac_finetune`, `qvac_registry`, `qvac_support`, `qvac_tools`, `qvac_runtime`, `qvac_decide_rerank`, `qvac_vision`, `qvac_video_world`, `qvac_music`, `qvac_bci`.

### A QVAC server, only by explicit choice

Prompts go to that machine, so qvac_sdk never picks this route for you. It is the web's only route.

```dart
import 'package:qvac/qvac.dart';

final server = QvacServerClient(Uri.parse('http://127.0.0.1:11435/v1/'));
await for (final d in server.chatStream(model: 'my-llm', messages: [ChatMessage.user('Hello')])) {
  stdout.write(d.text);
}
```

### The Flutter example

```bash
cd packages/qvac_sdk/example
flutter run -d macos   # or windows, linux, chrome, an Android or iOS device
```

Pick **On this device** and give it a `.gguf` path (on macOS and iOS, **Choose a file** opens the system's picker, and the app reopens that model on the next launch), or **QVAC server** and a server URL and model alias. The side menu has a screen for every other feature (translation, search, voice in and out, music, images, upscaling, reading text, classification, video, worlds, model downloads, the worker's status), all on one connection: **Run on this device** (`connectQvac`), or **Use this server** when the user picks one (`connectQvacServer`), and **Device** shows what `QvacSupport` says about this machine. For a scripted demo: `--dart-define=QVAC_MODEL=/path/model.gguf --dart-define=QVAC_PROMPT="..."`.

On Windows and Linux the example carries its own runtime too: run `dart run qvac:bundle_runtime` once before building, and its CMake ([Windows](packages/qvac_sdk/example/windows/CMakeLists.txt), [Linux](packages/qvac_sdk/example/linux/CMakeLists.txt)) copies that folder to `data/qvac` beside the executable.

On macOS the example is a sandboxed app that carries its own runtime: run `dart run qvac:bundle_runtime` once before building, and a build phase ([`embed_qvac_runtime.sh`](packages/qvac_sdk/example/macos/embed_qvac_runtime.sh)) copies that folder into `Contents/Resources/qvac` and signs every add-on with the app's identity. Bare inherits the App Sandbox, so a model comes from the QVAC registry, from the app's container (`~/Library/Containers/io.github.liberalite.qvacSdkExample/Data/`), or from wherever the user picks it with `QvacFilePicker`.

## Repository

```
packages/qvac/            pure Dart: wire codec, bare-rpc client, typed client, server client,
                          desktop worker host (io.dart), runtime installer, examples, tests
packages/qvac_sdk/        Flutter: connectQvac, a controller and a screen per feature, QvacFilePicker
  example/                a screen per feature, for macOS, Windows, Linux, web, Android, iOS
packages/qvac_sdk_platform_interface/  the contract the platform packages implement
packages/qvac_sdk_android/  the Kotlin plugin (Bare Kit, Tether's Android archive)
packages/qvac_sdk_ios/      the Swift plugin (Bare Kit on JavaScriptCore) and the Files picker
packages/qvac_sdk_desktop/  macOS, Windows, Linux: the Bare process host; the macOS Open panel
packages/qvac_cli/        terminal tool: setup, chat, transcribe, models, fit, bench
packages/dartantic_qvac/  dartantic_ai provider: an Agent on QVAC by changing one line
contract/0.26.0/          the QVAC worker contract (54 methods, 139 types, model catalog) + SHA256SUMS
                          (packages/qvac/tool/generate.dart turns it into lib/src/generated/)
tool/                     export_contract.sh, golden_vectors.mjs
docs/                     ARCHITECTURE, ROADMAP, SCAN, BENCHMARKS
```

## Tests

```bash
dart pub get
(cd packages/qvac && dart test -x live)                 # unit tests, no runtime needed
(cd packages/qvac_sdk && flutter test)              # controllers, screens and the file picker
(cd packages/qvac_sdk/example && flutter test)      # the example's widget tests
for p in qvac_sdk_platform_interface qvac_sdk_android qvac_sdk_ios qvac_sdk_desktop; do (cd packages/$p && flutter test); done
(cd packages/qvac_cli && dart test -x live)             # every command against a scripted worker
(cd packages/dartantic_qvac && dart test -x live)       # an Agent round trip against a scripted worker
# against the real worker (needs the runtime and a local GGUF):
(cd packages/qvac && QVAC_LIVE_MODEL=/path/model.gguf dart test -t live)
# add QVAC_LIVE_DOWNLOAD=1 to also download the approved test models (1.6 GB): LLAMA_3_2_1B_INST_Q4_0,
# QWEN3_600M_INST_Q4, WHISPER_TINY, VAD_SILERO_5_1_2, OCR_LATIN, BERGAMOT_EN_ES, EMBEDDINGGEMMA_300M_Q4_0,
# TTS_MULTILINGUAL_SUPERTONIC3_Q4_0; QVAC_LIVE_OCR_IMAGE names an image with printed text
```

## Roadmap

1. **Desktop production (in progress):** done: typed Dart generated from the contract, registry models with download progress, the fit check, duplex streams with live transcription, and a signed, sandboxed macOS app that carries Bare and the bundled worker. Left: speech output helpers, the Windows and Linux app folders, CI on three systems.
2. **Android (built, waiting for a phone):** Bare Kit runs Tether's own Android worker; Kotlin only pipes bytes, so the same Dart `bare-rpc` client runs on every platform. Left: the run on a phone.
3. **iOS (built, waiting for the iPhone):** QVAC's iOS worker and add-ons, built with QVAC's own bundler into a Swift package, run on Bare Kit; Swift only pipes bytes. Left: the run on an iPhone.
4. **Web:** a server the app chooses is the only route today; an in-browser WebGPU engine is a research question for the QVAC team.
5. **Later:** QVAC's peer-to-peer offload for phones that can run QVAC but are slow. The calls are there (`startRpcServer`, `discoverRpcServers`); serving needs a worker bundled with QVAC's RPC server provider, which `bundle_runtime` cannot add yet.

Each phase has its steps, size estimate and exit test in [docs/ROADMAP.md](docs/ROADMAP.md). What was read to build this, with versions and commits, is in [docs/SCAN.md](docs/SCAN.md).

## License

Apache-2.0, like QVAC itself. See [LICENSE](LICENSE) and [NOTICE](NOTICE).
