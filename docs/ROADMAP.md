# Roadmap

The goal: one Dart API that runs QVAC on device on macOS, Windows, Linux, Android and iOS, and through a server on the web, with the same `bare-rpc` client everywhere.

Sizes are rough estimates for one engineer, not measurements. Each phase ends with a test that a reviewer can run.

```mermaid
flowchart LR
  P0["Phase 0<br/>Dart wire client<br/>desktop worker host<br/>server client<br/>Flutter example<br/><b>done</b>"] --> P1["Phase 1<br/>Desktop production<br/>2 to 3 weeks"]
  P1 --> P2["Phase 2<br/>Android<br/>2 to 3 weeks"]
  P1 --> P3["Phase 3<br/>iOS<br/>3 to 4 weeks"]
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
| Device support check with server fallback | **Done.** `QvacSupport` decides from OS, version, CPU and memory, then the worker's fit check; `connectQvac` and the controllers run on the device or fall back to a QVAC server. The x64 build ran under Rosetta 2 on the GPU at 125 tok/s ([SUPPORT.md](SUPPORT.md)). |
| Flutter controllers per feature | **Done.** Chat, voice in, voice out and search, each on either route, in the example app's tabs. |
| CI on macOS, Windows and Linux with a tiny model, cached | Not started. |

Exit test: a signed macOS app and a Windows build download a model, chat, transcribe and speak, with no runtime installed beforehand.

## Phase 2: Android

| Step | Notes |
|---|---|
| Start the worker with Bare Kit for Android from a small Kotlin plugin | Tether already ships Bare Kit, the worker and its addons in `io.tether:qvac-sdk-android-*` archives (arm64-v8a, API 29+) |
| Pipe the worklet's IPC bytes to Dart (`BasicMessageChannel` with binary codec, or an FFI ring buffer if throughput needs it) | Dart `RpcClient` and stow framing reused as is |
| First check: does the official AAR expose its IPC stream, or only its Kotlin client? | if only the client: fall back to raw-JSON calls through the Kotlin SDK, still one Dart API |
| `abiFilters` arm64-v8a, model storage under the app's files dir, background and resume (`suspend` / `resume` methods) | QVAC needs a real phone: no emulators |
| Device check: on device only on Android 10 (API 29) or later, arm64, a real phone; the app itself keeps Flutter's minimum, Android 7 (API 24), and older phones, 32-bit phones and emulators use the server | QVAC docs; `QvacSupport` already says so, and names what a phone lacks |

Exit test: a Pixel-class phone loads a 1B model and streams a chat from the same example app.

## Phase 3: iOS

| Step | Notes |
|---|---|
| Embed bare-kit-swift (2.5.0 or newer) and the worker bundle and addons, as QVAC's Expo plugin does (`ios/QvacBareKit`) | JavaScriptCore by default, so any Apple account can sign; V8 needs an extra entitlement |
| Same byte pipe to Dart over a platform channel | |
| On device only on iOS 17 or later (arm64); the app itself keeps Flutter's minimum, iOS 15, and iOS 15 and 16 use the server. Metal, memory limits, model storage outside iCloud backup | QVAC docs; `QvacSupport` already says so |

Exit test: an iPhone runs the example app on device, signed with a free Apple account.

## Phase 4: web, in the browser

QVAC has no browser runtime today; the server route already works. Running in the browser would mean a WebGPU or WebAssembly build of the engines and a worker port to Web Workers. That is a question for the QVAC team rather than for this plugin. A spike would measure one small model's speed in a WebGPU llama.cpp build against the same prompts as [BENCHMARKS.md](BENCHMARKS.md).

## Phase 5: 1.0 on pub.dev

Federated plugin layout (`qvac_flutter`, `_platform_interface`, `_android`, `_ios`, desktop), API docs, an example per capability, versioning that follows the QVAC SDK (a contract change is a minor version here), and a compatibility table per SDK release.

## Not in scope

Changing QVAC itself, fine-tuning UIs, P2P model sharing (it works inside the worker already; it needs no Dart code).
