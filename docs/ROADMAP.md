# Roadmap

The goal: one Dart API that runs QVAC on device on macOS, Windows, Linux, Android and iOS, with the same `bare-rpc` client everywhere. On device only: where QVAC cannot run, the app is told why, and nothing switches to a server by itself (owner decision, 2026-12-09). A QVAC server is the app's explicit choice, and the web's only route.

Sizes are rough estimates for one engineer, not measurements. Each phase ends with a test that a reviewer can run.

```mermaid
flowchart LR
  P0["Phase 0<br/>Dart wire client<br/>desktop worker host<br/>server client<br/>Flutter example<br/><b>done</b>"] --> P1["Phase 1<br/>Desktop production<br/>2 to 3 weeks"]
  P1 --> P2["Phase 2<br/>Android<br/><b>built</b>, waiting for a phone"]
  P1 --> P3["Phase 3<br/>iOS<br/><b>built</b>, waiting for the iPhone"]
  P2 --> P5["Phase 5<br/>pub.dev 1.0<br/>1 week"]
  P3 --> P5
  P4["Phase 4<br/>Web in-browser<br/>research"] -.-> P5
```

## The one idea that makes mobile cheap

On Android and iOS the worker runs inside the app through **Bare Kit**, which hands the host an IPC byte stream. If the native side of the plugin does nothing but **pipe those bytes to Dart**, the Dart `bare-rpc` and `bare-stow` code from phase 0 runs unchanged on every platform:

```mermaid
flowchart LR
  subgraph dart["Dart (same code on every platform)"]
    C["QvacClient"] --> R["RpcClient + stow framing"]
  end
  R -- "desktop: loopback socket" --> D["Bare process (bridge.mjs)"]
  R -- "Android: byte pipe over a platform channel" --> A["Kotlin: Bare Kit worklet IPC"]
  R -- "iOS: byte pipe over a platform channel" --> I["Swift: bare-kit-swift worklet IPC"]
  D --> W["QVAC worker"]
  A --> W
  I --> W
```

The native code stays small: start the worklet, move bytes, stop it. Types, streaming, cancellation and errors live once, in Dart.

## Phase 0: done (2026-12-08)

- [x] compact-encoding, bare-rpc and bare-stow in pure Dart, byte-checked against Holepunch's JS libraries
- [x] `QvacWorker`: start the QVAC worker in Bare from Dart, with no Node.js or HTTP
- [x] `QvacClient`: load, complete (streaming, cancel), embed, unload, heartbeat, plus raw access to all 54 methods
- [x] `QvacServerClient` for `qvac serve --openai`, web-safe
- [x] `qvac_flutter`: chat backends, `QvacChatController`, example app that builds for macOS and web
- [x] Pinned runtime installer, contract snapshot with checksums, live tests against the real worker

## Phase 1: desktop production (in progress)

| Step | Status (2026-12-09) |
|---|---|
| Generate typed Dart from `contract/<version>` | **Done.** `tool/generate.dart` writes `QvacApi` (54 methods + 3 progress variants), `QvacMethod`, 26 vocabularies, error codes and 531 `QvacModels`; a test fails on drift. Typed *response* classes are still maps. |
| `loadModel` with progress, registry downloads, `assessModelFit` | **Done.** Fit check verified live; the progress callback verified against a local load and in unit tests; a registry download ran once (Whisper Tiny). |
| Duplex streams (`transcribeStream`, `textToSpeechStream`, ...) | **Done for transcription**, verified live. **Typed `textToSpeechStream` done**, unit-tested against a scripted worker: text goes in as pieces, audio comes back as `SpeechChunk`s (16-bit mono PCM with its sample rate), and a cancel returns at once even while the worker waits for text. Its live test (Supertonic 3 Q4, 85 MB, the spoken audio heard back by Whisper) is written and skipped until that model may be downloaded. |
| Bundle Bare, the worker and its addons inside the app | **Done on macOS.** `dart run qvac:bundle_runtime` writes a self-contained folder (Bare, a 165 KB `bridge.bundle` packed with bare-tcp and bare-env, the worker from the SDK's own bundler, 37 add-ons; 211.9 MB, no JavaScript files) offline in 2.0 s; `QvacRuntime.bundled(dir)` runs it, warm start 260 ms. The example's build phase copies it into `Contents/Resources/qvac` and signs every add-on with the app's identity; the App Sandbox is on and Bare inherits it (checked with the kernel's `sandbox_check`). The sandboxed app chatted with Qwen3 4B at 130 tok/s. Left: Windows and Linux folders, Developer ID signing with the hardened runtime and notarization, a file picker so a sandboxed app can open a model anywhere on disk. |
| Typed SDK layer with the JS SDK's names | **Done.** `completion`, `embed`/`embedBatch`, `transcribe`/`transcribeStream`, `textToSpeech`/`textToSpeechStream`, `translate`, `ocr`, `diffusion`, `finetune`, `createVectorIndex`/`loadVectorIndex` (0.26.0 has no `rag` call; retrieval is embeddings plus this index), the registry and model helpers, and `cancel`, each with typed results; long calls return a run (stream plus `result`). Unit-tested against a scripted worker; completion, transcription, the vector index and the fit check also ran live. Live runs of speech, OCR, NMT translation, embeddings, diffusion and finetuning wait for model downloads. |
| Device support check | **Done.** `QvacSupport` decides from OS, version, CPU and memory, then the worker's fit check; `connectQvac` runs on the device or throws `QvacNotSupportedException` with the reason (on device only since 2026-12-09); a server is the app's explicit choice (`connectQvacServer`). The x64 build ran under Rosetta 2 on the GPU at 125 tok/s ([SUPPORT.md](SUPPORT.md)). |
| Flutter controllers per feature | **Done.** Chat, voice in, voice out and search, each on either route, in the example app's tabs. |
| CI on macOS, Windows and Linux with a tiny model, cached | Not started. |

Exit test: a signed macOS app and a Windows build download a model, chat, transcribe and speak, with no runtime installed beforehand.

## Phase 2: Android (built, waiting for a phone)

| Step | Status (2026-12-09) |
|---|---|
| Does the official AAR expose its IPC stream, or only its Kotlin client? | **It exposes it.** Each `io.tether:qvac-sdk-android*` archive carries the harness bare-stow generated for its worker, a public `start(context, …)` that returns the Bare Kit `Worklet` and a bare-stow `Ipc` (`data` flow, `write`, `terminate`, `wait`). So neither fallback was needed: no hand-made `qvac bundle sdk` worker, no raw JSON through the Kotlin client. The plugin calls that harness, the same start QVAC's own `AndroidBareKitTransport` uses. |
| Start the worker with Bare Kit from a small Kotlin plugin | **Done.** `QvacFlutterPlugin` (one Kotlin file): start, stop, suspend, resume, and the exit report. It refuses below API 29, in a process that is not 64-bit ARM, on an emulator, and after a worker died uncleanly (as QVAC's transport does), before any QVAC or Bare Kit class loads. |
| Pipe the IPC bytes to Dart | **Done.** A `BasicMessageChannel` with the binary codec, both ways; one writer coroutine keeps Dart's frames in order. The bytes are the bare-rpc stream (bare-stow's control frames stay in Kotlin), so Dart's `RpcClient` and `RpcJsonTransport` run unchanged. `QvacAndroidWorker` is the Dart transport; `connectQvac` picks it on Android. Tested against a scripted Kotlin side with real bare-rpc frames. |
| Getting the runtime | **Done.** The archives are not on Maven Central (404). `dart run qvac:install_android_runtime <profile>` downloads one from QVAC's GitHub release, checks its SHA-256 against the release's list and unpacks it into `~/.qvac_flutter/android/0.26.0` (13.0 s for `aio`). The app picks the profile with `qvacAndroidProfile` in `android/gradle.properties`; Bare Kit v0.2.10 and bare-stow host v0.2.3 are held exactly (the archive asks for `v0.2.+`). |
| `abiFilters`, minSdk, model storage, background | **Done.** Bare Kit ships x86_64 and armeabi-v7a builds that cannot load QVAC's arm64-only add-ons (75.2 MB measured); the example excludes those two files instead of filtering every ABI, so 32-bit and x86_64 phones still install the app (and are told QVAC cannot run there). The app keeps minSdk 24: six libraries in the archive declare 29, and the plugin's manifest overrides them. Models live under the app's files folder (`.qvac`). The worker is suspended when the app is hidden (30 s linger) and resumed when shown. |
| Device check | **Done.** `QvacSupport`: Android 10 (API 29) or later, arm64, a real phone is *documented* (on device); older phones, 32-bit, emulators and phones under 4 GB get `QvacNotSupportedException` with the reason; nothing switches to a server. |
| Run on a phone | **Open.** No phone was connected (`adb devices` empty). The arm64 release APK builds (334.6 MB with every capability, 190.6 MB with chat and embeddings only) and carries the worker, its 54 add-ons and Bare Kit; nothing has run on Android yet. |

Exit test: a Pixel-class phone loads a 1B model and streams a chat from the same example app.

## Phase 3: iOS (built, run on the simulator, waiting for the iPhone)

| Step | Status (2026-12-09) |
|---|---|
| Does Tether ship an iOS archive, as it ships the Android ones? | **No.** The `sdk-v0.26.0` release has Android, JVM and Python archives only. So the worker is built the way QVAC's Expo plugin builds it, with the same pinned tools: `dart run qvac:install_ios_runtime <llm\|aio>` installs `@qvac/sdk` and Tether's iOS add-on packages from npm (`@qvac/fabric-ios` and four more), and bare-stow, the SDK's bundler, writes one Swift package: Bare Kit, the worker bundle, every add-on as an xcframework, and the harness bare-stow generates for it. Expo's plugin writes Bare Kit and the add-ons the same way (`ios/QvacBareKit`) and runs its JavaScript harness; this one asks bare-stow for the Swift harness instead. QVAC's own bundle check passes for every iPhone and simulator host (Bare 1.40.0). |
| Embed bare-kit-swift on JavaScriptCore | **Done.** bare-kit-swift 2.6.0 with the `JavaScriptCore` trait, held exactly with bare-stow-host-swift 0.2.2: the newest releases before QVAC 0.26.0 shipped, as on Android. The built app links Apple's JavaScriptCore and carries no extra entitlement, so a free Apple account can sign it. |
| Same byte pipe to Dart over a platform channel | **Done.** `QvacFlutterPlugin.swift` (one file): start, stop, suspend, resume and the exit report, on the same two channels as Android; one writer task keeps Dart's frames in order. `QvacMobileWorker` (was `QvacAndroidWorker`) is the one Dart transport for both phones; on iOS `__init_config` carries the runtime context QVAC's Expo client sends, so the worker applies its phone limits. Run on the iOS Simulator: the real worker started in the app in 530 to 612 ms, answered a heartbeat through the Swift pipe, and exited with code 0 (`example/integration_test`). |
| On device only on iOS 17 or later, real device, about 4 GB | **Done.** `QvacSupport`: iOS 17+ on a real iPhone or iPad is documented (on device); iOS 15 and 16 are not supported; the simulator is untested (QVAC's docs disagree on it), so it runs only when the app opts in; under 4 GB (in GB as devices are sold) is untested and under 2 GB not supported. The Swift side checks the version and the simulator again before Bare Kit starts. The app keeps Flutter's minimum, iOS 15. Models live in `Application Support/qvac`, kept out of iCloud and computer backups. |
| Run on an iPhone | **Open.** The owner's iPhone 11 was not available to Xcode (Developer Mode off or not connected). The signed device build is 164.9 MB with every capability and 60.6 MB with chat and embeddings. |

Exit test: an iPhone runs the example app on device, signed with a free Apple account.

## Phase 4: web, in the browser

QVAC has no browser runtime today; a web app reaches QVAC only through a server it chooses itself. Running in the browser would mean a WebGPU or WebAssembly build of the engines and a worker port to Web Workers. That is a question for the QVAC team rather than for this plugin. A spike would measure one small model's speed in a WebGPU llama.cpp build against the same prompts as [BENCHMARKS.md](BENCHMARKS.md).

## Phase 5: 1.0 on pub.dev

Federated plugin layout (`qvac_flutter`, `_platform_interface`, `_android`, `_ios`, desktop), API docs, an example per capability, versioning that follows the QVAC SDK (a contract change is a minor version here), and a compatibility table per SDK release.

## Later

- QVAC's peer-to-peer offload (`startRpcServer` / `discoverRpcServers`, in the 0.26.0 contract) for phones that can run QVAC but are slow: another machine runs the model, reached peer to peer, as the user's explicit choice.

## Not in scope

Changing QVAC itself, fine-tuning UIs, P2P model sharing (it works inside the worker already; it needs no Dart code).
