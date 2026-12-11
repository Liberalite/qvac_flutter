# Architecture

How `qvac_sdk` reaches a QVAC worker, layer by layer, and why each choice was made. Facts about QVAC come from its 0.26.0 source and docs, listed in [SCAN.md](SCAN.md).

## 1. What QVAC is underneath

Every QVAC client, whether JS/TS, Python or Kotlin, drives one **worker**: a JavaScript program on the [Bare](https://bare.pears.com/) runtime that loads models into native engines (llama.cpp, Whisper, Parakeet, TTS, OCR, diffusion) and runs them on Metal, Vulkan, CUDA or the CPU. The clients differ only in how they reach that worker.

```text
  Official clients                                         This repo
  JS/TS              Python               Kotlin              Dart
  (Node, Bare,       (bare-sidecar +      (Bare Kit on        (bare-rpc ported to Dart,
   Expo)              bare-stow-host)      Android, JVM)       Tether's bare_stow_host)
     |                   |                    |                   |
     +-------------------+---- bare-rpc over bare-stow -----------+
                                    |
             QVAC worker on Bare (@qvac/sdk dist/src/worker/index.js)
                                    |
             Engines: llama.cpp, whisper.cpp, sd.cpp, ONNX
```

The worker contract is language-neutral. `@qvac/sdk` ships an exporter that writes it as JSON Schema; this repo snapshots it in [`contract/0.26.0`](../contract/0.26.0):

| File | Holds |
|---|---|
| `manifest.json` | 54 methods: 32 request-reply, 18 server-stream, 4 duplex |
| `schema.json` | 139 request and response types (JSON Schema 2020-12) |
| `models.json` | every model constant in the QVAC registry |
| `error-codes.json`, `numeric-constants.json`, `model-type-maps.json`, `legacy-keys.json` | vocabularies a generated client needs |

## 2. The wire, bottom up

```text
  Contract JSON       {type: completionStream, ...}
        | goes inside
  bare-rpc frame      uint32 length + compact-encoded header + payload
        | goes inside
  bare-stow frame     uint32 length + tag (0 control, 1 user)
        | is sent over
  byte stream         the socket
```

| Layer | File | Mirrors |
|---|---|---|
| compact-encoding (uint, int, bool, buffer, utf8) | [`codec/compact_encoding.dart`](../packages/qvac/lib/src/codec/compact_encoding.dart) | `compact-encoding` 3.7.1 |
| bare-rpc frames (request, response, stream, cancel) | [`rpc/frames.dart`](../packages/qvac/lib/src/rpc/frames.dart) | `bare-rpc` 2.2.0 `lib/messages.js`, `bare-rpc-python` |
| bare-rpc calling side (unary and response streams, cancel by destroy) | [`rpc/rpc_client.dart`](../packages/qvac/lib/src/rpc/rpc_client.dart) | `bare-rpc-python` `RPC.request`, `request_with_response_stream` |
| bare-stow host side (`configure`, `ready`, `error`, `exit`, `terminate`, grace and kill) | Tether's [`bare_stow_host`](https://pub.dev/packages/bare_stow_host) 0.1.0, used as is; [`io/stow.dart`](../packages/qvac/lib/src/io/stow.dart) keeps this package's names for its framing | `bare-stow-host`, `bare-stow-protocol` |
| Contract JSON over RPC (command 0, newline-delimited stream replies) | [`transport.dart`](../packages/qvac/lib/src/transport.dart) | `qvac_sdk/bare_rpc_transport.py` |

Byte compatibility is tested, not assumed: [`tool/golden_vectors.mjs`](../tool/golden_vectors.mjs) encodes every frame type with Holepunch's JS libraries, and [`test/wire_test.dart`](../packages/qvac/test/wire_test.dart) checks the Dart encoder and decoder against those exact bytes, and the bare-stow frames against the JS `bare-stow-protocol` bytes that `bare_stow_host`'s own tests quote.

### Tether's Dart packages

Tether publishes Dart packages for these layers on pub.dev (verified publisher `tether.io`, Apache-2.0, 2026-11-02 to 11-25). This repo uses each one where it does the same job; where it does not, the reason was measured on 2026-12-11 (M5 Max, Flutter 3.47.9):

| Package | Used | Why |
|---|---|---|
| `compact_encoding` 0.0.0 | no | A name placeholder: its library has no code, and its GitHub repo holds only a README. Its README says the first release is 0.1.0. |
| `bare_rpc` 0.0.0 | no | The same: a placeholder, a README-only repo, first release to be 0.1.0. |
| `bare_stow_host` 0.1.0 | yes, by `QvacWorker` | Same bytes as our port (3 of 3 JS vectors, 2,000 of 2,000 randomly split streams decoded alike). Its `Ipc` now runs the desktop worker's whole bare-stow lifecycle. It imports `dart:io` and pub.dev lists no web support for it, so it sits behind `package:qvac/io.dart`, and `package:qvac/qvac.dart` stays web-safe. Its decoder took 454 to 490 ms for one 16 MB frame in 64 KB chunks, against 220 to 225 ms for ours (both copy the pending bytes on every chunk). |
| `bare_kit` 0.1.0 | no | It runs the QVAC 0.26.0 worker bundle in-process on macOS: stow `ready` in 1.0 s, Qwen3 0.6B on the GPU at 78 tokens/s, exit code 0. It is a different host: a thread inside the app, where an uncaught worker error ends the app (its README says so), against this repo's separate Bare process. It carries Bare 1.38.0; the desktop runtime is Bare 1.40.0. |
| `bare_kit_flutter` 0.1.0 | no | It needs Android API 29 and iOS 15.0, as this repo does, but cannot sit beside QVAC's own phone packaging. Android: Tether's `qvac-sdk-android` archive pulls `bare-kit-kotlin` 0.2.10, whose `libbare-kit.so` has the same path as `bare_kit`'s; an app with both builds, and its arm64 `libbare-kit.so` is `bare_kit`'s, with 0 of the 19 JNI functions the Kotlin host calls. iOS: `bare_kit`'s library embeds V8 (jitless), while QVAC's bundler pins `bare-kit-swift` 2.6.0 on JavaScriptCore (see 3d). Using it means leaving QVAC's own archive and bundler. |

A session runs like this (Dart is `QvacWorker`; Bare is the bridge with the worker in it):

| # | From, to | What |
|---|---|---|
| 1 | Dart | listens on `127.0.0.1:0` and makes a 32-byte token |
| 2 | Dart to Bare | spawns `bare bridge.mjs <port> <worker entry>`, the token in its environment |
| 3 | Bare to Dart | connects and sends the token |
| 4 | Dart to Bare | stow control `{"type":"configure","grace":10000}` |
| 5 | Bare to Dart | stow control `{"type":"ready"}` |
| 6 | Dart to Bare | rpc request `{"type":"__init_config", homeDir, runtimeContext, config}` |
| 7 | Bare to Dart | rpc response `{"success":true}` |
| 8 | Dart to Bare | rpc request `{"type":"loadModel", modelSrc, modelType, requestId}` |
| 9 | Bare to Dart | rpc response `{"type":"loadModel","success":true,"modelId":"..."}` |
| 10 | Dart to Bare | rpc request `{"type":"completionStream", ...}`, and opens a response stream |
| 11 | Bare to Dart | stream data `{"events":[{"type":"contentDelta","text":"..."}]}\n`, once per piece of the reply |
| 12 | Bare to Dart | stream end |
| 13 | Dart to Bare | stow control `{"type":"terminate"}` |
| 14 | Bare to Dart | stow control `{"type":"exit"}`; the process exits |

## 3. The desktop host, and why it uses a bridge

The Python client starts the worker with `bare-sidecar`, which opens a socket pair and passes one end to the child as an inherited descriptor; Bare reads it as `Bare.IPC`. Dart's `Process.start` can only give a child stdin, stdout and stderr, so that route is closed.

Two things learned while building this, each found by running it:

1. **The `bare-sidecar` build of Bare always opens descriptor 3** as `Bare.IPC` and exits the moment it closes ([`bare-sidecar/lib/runtime.js`](https://github.com/holepunchto/bare-sidecar)). Started from Dart, where no descriptor 3 exists, it exits with code 0 just after the worker signals ready. The host therefore uses the standard Bare CLI from `bare-runtime`, which QVAC's own `qvac doctor` also points to.
2. **The worker does not care what carries its bytes.** `@qvac/sdk`'s `dist/src/worker/shim.js` exports `runEntry(medium, entryPath)`, which runs the worker over any duplex stream.

So [`QvacWorker`](../packages/qvac/lib/src/io/worker.dart) writes a short bridge script, [`bridgeScript()`](../packages/qvac/lib/src/io/worker.dart), that imports `bare-tcp`, `bare-env` and the SDK shim by absolute file URL, connects to a loopback port the Dart host listens on, writes the token, and calls `runEntry(socket, workerEntry)`.

Security of that hop:

- The host binds `127.0.0.1` only, on a random port, and accepts exactly one connection that opens with the 32-byte token (compared in constant time). Anything else is dropped, and the listener closes as soon as the worker is in.
- The token travels in the child's environment, not its arguments, so other users cannot read it from a process list.
- The worker lives and dies with the connection: `bare-stow-runtime` shuts down when the socket ends, and `close()` has `bare_stow_host`'s `Ipc` send `terminate`, wait the grace period, then kill. Measured: the worker exited 2 s after the Flutter app was closed.

## 3b. Duplex calls and the bundled worker

Four methods stream in both directions (`transcribeStream`, `textToSpeechStream`, `bciTranscribeStream`, `completionOrchestrate`). The request opens with its stream flag set; nothing is written until the worker opens its end, writes stop while it pauses the stream, and the first chunk is the JSON payload, followed by raw audio or text:

| # | From, to | What |
|---|---|---|
| 1 | Dart to worker | `REQUEST` (stream=OPEN) and `STREAM response\|OPEN` |
| 2 | Worker to Dart | `STREAM request\|OPEN` |
| 3 | Dart to worker | `STREAM request\|DATA` `{"type":"transcribeStream","modelId":...}` |
| 4 | Dart to worker | `STREAM request\|DATA` raw f32le samples; steps 4 and 5 repeat for every 100 ms of audio |
| 5 | Worker to Dart | `STREAM response\|DATA` `{"text":" The quick"}\n` |
| 6 | Dart to worker | `STREAM request\|END` |
| 7 | Worker to Dart | `{"done":true}\n`, then `STREAM response\|END` |

A worker made by `qvac bundle sdk` starts with `runtime.attach(Bare.IPC)`. In the standard Bare runtime `Bare.IPC` is writable, so the bridge sets it to its socket and imports the bundle.

## 3c. The runtime a shipped app carries

`dart run qvac:bundle_runtime` turns the installed runtime into one folder with no `node_modules` and no JavaScript files:

```
bare                          the Bare CLI
bridge.bundle                 the bridge, packed by bare-pack with bare-tcp and bare-env
worker/index.bundle           the worker, from the SDK's own bundler (@qvac/sdk/commands)
worker/index.bundle.d/        every native add-on, the bridge's three included
worker/package.json           the SDK version it was built from
```

The bridge's add-ons (bare-tcp, bare-dns, bare-os) resolve to the worker's own copies, which the tool checks are byte-identical, so each library ships and loads once. `QvacRuntime.bundled(dir)` starts it as `bare bridge.bundle <port> <worker bundle URL>`, with nothing written to disk.

The tool builds for the computer it runs on (darwin-arm64, darwin-x64, win32-x64, linux-x64, linux-arm64), since Flutter builds desktop apps only there too. On Windows and Linux the example's CMake copies the folder to `data/qvac` beside the app's executable, where `QvacRuntime.locate()` finds it (next to `data/flutter_assets`). On macOS the example's build phase copies the folder into `Contents/Resources/qvac`, where `QvacRuntime.locate()` looks first, and signs every add-on with the app's identity. The app runs in the App Sandbox; `bare` is signed with exactly `app-sandbox` and `inherit`, so it runs inside the app's sandbox: loopback networking, the app's container as home, and no files outside it.

## 3d. The phones: Bare Kit behind a byte pipe

On Android and iOS the worker runs inside the app on Bare Kit, started by the harness bare-stow generated for it: Tether's own archive on Android, and on iOS the `QvacWorker` Swift package that `install_ios_runtime` builds with QVAC's bundler (Tether ships no iOS archive). The harness also speaks bare-stow's control frames (`configure`, `ready`, `terminate`, `exit`), so the native side hands Dart the bare-rpc stream itself. Kotlin (`QvacSdkPlugin.kt`) and Swift (`QvacSdkPlugin.swift`) do the same four things on the same two channels: start and stop the worklet, move bytes on a binary `BasicMessageChannel` (one writer keeps Dart's frames in order), suspend and resume it with the app, and report its exit. Dart's [`QvacMobileWorker`](../packages/qvac_sdk/lib/src/mobile_worker.dart) is the transport for both, with the same `RpcClient` as on desktop. The plugins live in their own packages, [`qvac_sdk_android`](../packages/qvac_sdk_android) and [`qvac_sdk_ios`](../packages/qvac_sdk_ios), and reach Dart through [`qvac_sdk_platform_interface`](../packages/qvac_sdk_platform_interface).

Dart is `QvacMobileWorker`, the plugin is the Swift or Kotlin side, and the worklet is Bare Kit with the QVAC worker in it:

| # | From, to | What |
|---|---|---|
| 1 | Dart to plugin | start `{startTimeoutMs, graceMs, allowSimulator}` |
| 2 | Plugin | checks the device again (iOS 17, simulator; Android 10, arm64, emulator) |
| 3 | Plugin to worklet | harness start: `configure`, then waits for `ready` |
| 4 | Plugin to Dart | `{platform, homeDir, deviceModel, profile}` |
| 5 | Dart to worklet | bytes: rpc `__init_config` `{homeDir, runtimeContext, config}` |
| 6 | Worklet to Dart | bytes: rpc replies and streams |
| 7 | Dart to plugin | stop |
| 8 | Plugin to worklet | `terminate` (killed after the grace period) |
| 9 | Plugin to Dart | the exit code |

On iOS Bare Kit runs on JavaScriptCore, so the app needs no extra entitlement and a free Apple account can sign it (V8 would need extended virtual addressing). `__init_config` carries the runtime context QVAC's own clients send: its Kotlin transport's on Android, its Expo client's on iOS (`runtime: react-native`, which turns on the worker's phone limits).

## 4. The server route

`qvac serve --openai` (from `@qvac/cli`) wraps the same SDK in an OpenAI-compatible HTTP API. [`QvacServerClient`](../packages/qvac/lib/src/server/server_client.dart) uses `package:http`, so it compiles for the web, and parses the server-sent events of `/v1/chat/completions`. It is the web's only route and, anywhere else, an app's explicit choice through `connectQvacServer`: nothing in qvac_sdk switches to it, since prompts then leave the device. Bind the server off loopback only with `--api-key-file` and `--allowed-host` set.

## 5. The SDK layer and the Flutter layer

`QvacClient` has a function for every one of the contract's 54 methods, named as in the JS SDK (`completion`, `batchCompletion`, `completionOrchestrate`, `transcribe`, `audioGen`, `worldStep`, `openSession`, ...; [COVERAGE.md](COVERAGE.md) has them all), built on the generated `QvacApi`. They live in mixins by area (`lib/src/calls/`: text, audio, vision, runtime); a `QvacSession` is a `QvacClient` over a transport that stamps the session's id on every request. A long call returns a [`QvacRun`](../packages/qvac/lib/src/run.dart): the stream of what arrives (events, tokens, audio, blocks, progress) and a `result` future, the Dart shape of the JS handles' stream-plus-promises. One implementation folds every call's frames, so starting, buffering, cancelling and errors behave the same for all of them; it is built on a `StreamController`, so a cancel returns at once even while the worker sends nothing.

```text
  Your widgets, or the ready-made screens (QvacImageView, QvacRuntimeView, ...)
        |
  Controllers: chat, voice in and out, search on either route;
               images, upscale, OCR, classify, translate, music, video,
               worlds, runtime status, model downloads on device
        |
  QvacConnection (one per app)
        |
        +-- OnDeviceConnection: QvacClient over QvacWorker
        |
        +-- ServerConnection: QvacServerClient (every platform)
```

| Connection | Made by | When |
|---|---|---|
| `OnDeviceConnection` | `connectQvac()` | `QvacSupport.check(detectQvacDevice())` finds QVAC measured or documented to run on this device (OS, version, CPU, memory) |
| none: `QvacNotSupportedException` with the reason | `connectQvac()` | any other device |
| `ServerConnection` | `connectQvacServer(url)` | only as the app's explicit choice |

On device, `QvacSupport.checkFit` (the worker's `assessModelFit`) runs before a registry model loads.

[`connectQvac`](../packages/qvac_sdk/lib/src/on_device_io.dart) asks [`QvacSupport`](../packages/qvac/lib/src/support.dart) first and starts the worker only where QVAC is measured or documented to run ([SUPPORT.md](SUPPORT.md)); every other device gets `QvacNotSupportedException` with the reason, and a worker that fails to start throws its own error. Nothing switches to a server by itself: QVAC's promise is that no data leaves the device, so a server is only the app's explicit choice (`connectQvacServer`). Each controller switches on the sealed connection, so one controller serves both routes: on device it uses the worker's streaming calls, on a server the OpenAI routes (`/v1/audio/transcriptions`, `/v1/audio/speech`, `/v1/embeddings`). The controllers never close the connection; whoever made it does. The on-device-only controllers (images, upscaling, OCR, classification, translation, music, video, worlds, the runtime's status, model downloads) share one base, `QvacFeatureController`: a load checks a registry model's fit before anything downloads (all files of a multi-file model together), a long call runs as a `QvacRun` whose stream feeds the UI and whose cancel is `stop()`, a server connection gets a plain sentence instead of a request, and a disposed controller unloads its model. Each has a ready-made Material 3 screen over it, so an app can use the screen, or only the controller under its own widgets.

`qvac_sdk` is federated. Apps depend on it alone; it endorses `qvac_sdk_android` (the Kotlin plugin), `qvac_sdk_ios` (the Swift plugin) and `qvac_sdk_desktop` (the Bare process host on macOS, Windows and Linux), all built on `qvac_sdk_platform_interface`. `QvacSdkPlatform` there has three parts: `startProcessWorker` (desktop), the byte pipe (`startPipe`, `writePipe`, `setPipeHandlers`, `suspendPipe`, `resumePipe`, `stopPipe`; Android and iOS, used by `QvacMobileWorker`), and the file picker. A new platform implements those, and the rest of the SDK runs unchanged.

`QvacFilePicker` is that picker: the Open panel on macOS, with a security-scoped bookmark the app keeps to reopen the file on a later launch, and the Files picker on iOS. On iOS the worker runs inside the app, so what the app may read, the worker may read. On macOS the worker is a Bare process that inherits the app's sandbox, and the kernel lets it read what the user picked, even when it started before the pick (measured with `sandbox_check`). QVAC itself checks a local model by listing its folder, which the sandbox does not grant, so the picker hands out a link to the file in a folder of the app's own (`Application Support/<bundle id>/qvac_sdk/picked/`), with `originalPath` for people; measured in [ROADMAP.md](ROADMAP.md) (the file picker row).

`connectQvac` and `startOnDevice` come from a conditional import: on the web `connectQvac` throws `QvacNotSupportedException` (a browser has no runtime for the worker), so a web build never pulls in `dart:io`. Stats in the UI say who measured them: the worker's own counters on device, or the app's clock over HTTP.

## 6. Error model

Every error's `message` is a plain sentence for people: what happened, then what to do next, with no codes in it ("On-device AI needs Android 10 or newer on a 64-bit phone. This phone runs Android 8."). Apps branch on `code`; the raw data (the worker's own words, an HTTP status, the folders searched, an exit code) is in `details`, and `toString()` keeps code and raw words for logs. One table in [`errors.dart`](../packages/qvac/lib/src/errors.dart) words every code; `QvacSupport` words every device; the Android plugin sends the facts it read and Dart words them through `QvacSupport`, so each sentence has one source. `plainError(e)` in qvac_sdk turns anything else into a sentence too.

| Where it fails | What the app gets |
|---|---|
| No runtime installed | `QvacWorkerException(RUNTIME_NOT_FOUND)`; `details['searched']` lists every folder |
| Bare cannot start, errs, exits early, or misses the deadline | `QvacWorkerException(WORKER_SPAWN_FAILED / WORKER_ERROR / WORKER_EXITED / WORKER_KILLED / WORKER_TIMEOUT)` with the worker's last 200 output lines |
| The worker reports an error envelope | `QvacException`: `code` is the contract name for the worker's number (`MODEL_LOAD_FAILED` for 52200), `message` its plain sentence, `details` the whole envelope with the worker's own message |
| QVAC cannot run on this device, or the Android or iOS plugin refuses it (`UNSUPPORTED_DEVICE`) | `QvacNotSupportedException` (`UNSUPPORTED_PLATFORM`) carrying `QvacSupport` and its reason; nothing switches to a server |
| A registry model does not fit (controllers) | the controller's `error` says so in plain words, with the worker's numbers; nothing is downloaded (`MODEL_DOES_NOT_FIT`) |
| A run is cancelled | its `result` fails with `CANCELLED`; controllers do not show it as an error |
| The connection drops mid-call | `RpcException(CHANNEL_CLOSED / WORKER_CRASHED)`, `message` plain and `detail` technical; every pending call fails at once. On desktop a worker that dies gives `WORKER_CRASHED` with its exit code, since `Ipc` waits for the exit before ending the connection |
| A QVAC server answers with an error, or cannot be reached | `QvacException` worded by HTTP status (401: the API key; 429: busy; 5xx: the server failed), or `SERVER_UNREACHABLE`; the server's own words in `details` |
| A garbage or oversized frame | the session fails closed (`INVALID_MESSAGE`, `FRAME_TOO_LARGE`) |
