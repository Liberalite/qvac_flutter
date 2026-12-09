# Changelog

## Unreleased

Roadmap phase 2: QVAC on Android phones, inside the app. Built and tested
against a scripted Kotlin side; not yet run on a phone.

- `qvac_flutter` is now a Flutter plugin with an Android side
  (`QvacFlutterPlugin`, one Kotlin file). It starts the worker from Tether's
  own Android archive (`io.tether:qvac-sdk-android*`, SDK 0.26.0) through the
  harness bare-stow generated for it, and moves the worker's bare-rpc bytes to
  Dart over a binary `BasicMessageChannel`. Nothing else is in Kotlin: the
  same Dart `RpcClient` and contract code run as on desktop.
- `QvacAndroidWorker`: the Dart transport for it, with `suspend` / `resume`
  (done for you when the app is hidden and shown), `lost`, `exitCode` and the
  phone's `runtime` (profile, capabilities, files folder). `connectQvac`
  picks it on Android.
- The plugin refuses to start a worker below Android 10 (API 29), in a
  process that is not 64-bit ARM, on an emulator, or after a worker died
  before its cleanup (`UNSUPPORTED_DEVICE`, `WORKER_UNCLEAN`), before any
  QVAC class loads; `connectQvac` then uses the QVAC server with that reason.
- `QvacSupport`: Android 10+ on an arm64 phone is now documented (on device);
  older phones, 32-bit, x86_64, emulators and phones under 4 GB still go to
  the server.
- `dart run qvac:install_android_runtime [profile] [folder]` downloads one of
  QVAC's Android archives from its GitHub release (they are not on Maven
  Central), checks its SHA-256 and unpacks it into
  `~/.qvac_flutter/android/0.26.0`. Apps pick the profile with
  `qvacAndroidProfile` (default `llm`) in `android/gradle.properties`.
- Apps keep minSdk 24: the plugin's manifest overrides the six libraries that
  declare 29. Bare Kit and bare-stow host are held at v0.2.10 and v0.2.3.
- The example uses the `aio` profile, asks for `INTERNET` in release builds,
  and drops Bare Kit's x86_64 and armeabi-v7a builds (75.2 MB that cannot run
  QVAC) while keeping Flutter's, so every phone installs it.
- `package:qvac` now depends on `crypto` 3.0.8 (the installer's checksum).

Roadmap phase 1: a macOS app that carries its own QVAC runtime, and
streaming speech.

- `dart run qvac:bundle_runtime [folder]` writes a self-contained runtime
  folder from the installed runtime, offline: Bare, `bridge.bundle` (the
  bridge packed with bare-tcp and bare-env by bare-pack) and
  `worker/index.bundle` with its add-ons, made by the SDK's own bundler (what
  `qvac bundle sdk` runs). The bridge loads its three add-ons from the
  worker's folder, so no file is shipped twice.
- `QvacRuntime.bundled(dir)` runs such a folder; nothing is written to disk
  to start a worker. `QvacRuntime.locate()` now checks `QVAC_RUNTIME_DIR` and
  a macOS app's `Contents/Resources/qvac` first, and fails, instead of falling
  back, when `QVAC_RUNTIME_DIR` is incomplete. `sdkDir` and `nodeModulesDir`
  are null for a bundled runtime.
- The macOS example embeds that folder with a build phase
  (`macos/embed_qvac_runtime.sh`), signs every add-on with the app's identity,
  and runs with the App Sandbox on; Bare inherits it
  (`macos/Runner/Bare.entitlements`).
- The on-device chat backend says whether it runs a bundled or an installed
  runtime.
- `QvacClient.textToSpeechStream`: streaming speech, the other direction of
  `transcribeStream`. Text goes in as pieces (a chat model's deltas, with
  `accumulateSentences`), audio comes back as `SpeechChunk`s: 16-bit mono
  samples with their sample rate, and `bytes` as `s16le`. Cancelling stops
  both directions at once, even while the worker waits for more text. Its
  live test downloads `TTS_MULTILINGUAL_SUPERTONIC3_Q4_0` (85 MB) and only
  runs with `QVAC_LIVE_DOWNLOAD=1`.

- The SDK layer: `QvacClient` methods carry the JS SDK's names (`@qvac/sdk`
  0.26.0) and return typed results: `completion` (a `CompletionRun`: the
  event stream plus `result`, the JS `final`, a `CompletionFinal`),
  `embed`/`embedBatch`, `transcribe`, `textToSpeech`, `translate`, `ocr`,
  `diffusion`, `finetune`, `createVectorIndex`/`loadVectorIndex` (a
  `VectorIndex` in the worker), `downloadAsset`, `getModelInfo`,
  `modelRegistryList`/`modelRegistrySearch`/`modelRegistryGetModel` (as
  `QvacModel`) and `cancel`. Long calls return a `QvacRun`: a stream that
  starts the call when listened to, a `result`, and the `requestId`;
  cancelling returns at once. There is no `rag` call in 0.26.0; retrieval is
  embeddings plus the vector index, as in the SDK's own RAG examples.
- Breaking: `embed` now takes one `text` and returns an `EmbedResult`, as in
  the JS SDK; several texts go through `embedBatch`. `completion` still
  streams events, so existing `await for` loops work unchanged.
- `transcribeStream` is cancel-safe: stopping it while the worker waits for
  audio returns at once (it hung before, an `async*` waiting for a frame).
- `QvacSupport`: whether QVAC runs on this device (OS, version, CPU, memory),
  how sure that is (measured, QVAC docs, untested, unsupported) and why, in
  plain words; `checkFit` asks the worker whether models fit before a load.
  `detectQvacDevice()` reads the device. The matrix is `docs/SUPPORT.md`.
- `QvacServerClient.transcriptions` and `speech`, for `qvac serve`'s
  `/v1/audio/transcriptions` and `/v1/audio/speech`.
- Measured: QVAC's Intel macOS build runs under Rosetta 2 on Apple silicon,
  on the GPU, at 125 tok/s with Qwen3 4B.
- `qvac_flutter`: `connectQvac` runs QVAC on the device when `QvacSupport`
  allows it and falls back to a QVAC server otherwise or when the worker
  does not start; `startOnDevice` takes a `fallbackServer`.
  `onDeviceStatus`/`onDeviceSupported` now come from `QvacSupport`.
- `qvac_flutter` controllers for voice in (`QvacVoiceInController`), voice
  out (`QvacVoiceOutController`) and search (`QvacSearchController`), each on
  either route; a registry model that does not fit is refused before it
  downloads. The example app has a tab per feature and a device page.
- Examples, one per feature: `qvac_support`, `qvac_transcribe`, `qvac_speak`,
  `qvac_translate`, `qvac_ocr`, `qvac_search`, `qvac_diffusion`,
  `qvac_finetune`, `qvac_registry`.

## 0.1.0-dev.2 (2026-12-08)

Roadmap phase 1, first slice.

- Generated from `contract/0.26.0` by `packages/qvac/tool/generate.dart`:
  `QvacApi` with typed calls for all 54 methods (plus `WithProgress`
  variants), `QvacMethod`, 26 constant vocabularies, error codes, and
  `QvacModels` with all 531 registry models. A test fails when the
  checked-in files drift from the contract.
- `QvacClient.loadRegistryModel` and `loadModel(onProgress:)` with download
  progress; `assessModelFit` before downloading.
- Duplex streams in `RpcClient` (request stream opens after the peer, honours
  pause and resume) and `QvacTransport.callDuplex`; `transcribeStream` for
  live speech-to-text, verified live with Whisper Tiny.
- `QvacRuntime.workerBundle`: run a worker made by `qvac bundle sdk` instead
  of an installed SDK, the shape a shipped app carries.
- Fix: the newline-JSON splitter no longer uses `async*`, which could not be
  cancelled while the worker was quiet.

## 0.1.0-dev.1 (2026-12-08)

First public preview.

- `package:qvac`: pure-Dart client for the QVAC worker contract (SDK 0.26.0):
  compact-encoding, bare-rpc and bare-stow framing, byte-checked against
  Holepunch's JS libraries; typed `loadModel`, `completion`, `embed`,
  `unloadModel`, `heartbeat`, and raw `call` / `callStream` for the other
  51 methods.
- Desktop worker host (`QvacWorker`): starts the QVAC worker in Bare and talks
  to it directly from Dart, with no Node.js and no HTTP server.
- `QvacServerClient`: streaming client for `qvac serve --openai`, web-safe.
- `package:qvac_flutter`: chat backends, a `QvacChatController`, and an example
  app for macOS, Windows, Linux, web, Android and iOS (server mode on mobile
  and web for now).
- Contract snapshot `contract/0.26.0` with SHA-256 sums, and tools to
  regenerate it and the wire test vectors.
