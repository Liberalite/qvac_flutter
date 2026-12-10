# Roadmap

The goal: one Dart API that runs QVAC on device on macOS, Windows, Linux, Android and iOS, with the same `bare-rpc` client everywhere. On device only: where QVAC cannot run, the app is told why, and nothing switches to a server by itself (owner decision, 2026-12-09). A QVAC server is the app's explicit choice, and the web's only route.

Sizes are rough estimates for one engineer, not measurements. Each phase ends with a test that a reviewer can run.

| Phase | What | Where it stands |
|---|---|---|
| 0 | Dart client, desktop worker host, server client, Flutter example | Done |
| 1 | Desktop production: macOS, Windows, Linux | Runs on every desktop; Apple notarization and model tests in CI are left |
| 2 | Android | Built; not yet run on a real phone |
| 3 | iOS | Built and run on the Simulator; not yet on a real iPhone |
| 4 | Web, inside the browser | Research only: QVAC has no browser engine |
| 5 | 1.0 on pub.dev | Ready (0.1.0); publishing is the owner's call |

Phases 2 and 3 build on phase 1; phase 5 waits for 2 and 3 to run on real phones.

## The one idea that makes mobile cheap

On Android and iOS the worker runs inside the app through **Bare Kit**, which hands the host an IPC byte stream. If the native side of the plugin does nothing but **pipe those bytes to Dart**, the Dart `bare-rpc` and `bare-stow` code from phase 0 runs unchanged on every platform:

```text
                Your app: the same Dart code on every platform
                QvacClient  ->  RpcClient + bare-stow framing
                     |                   |                   |
            macOS / Windows / Linux    Android               iOS
              loopback socket      platform channel    platform channel
                     |                   |                   |
              Bare process          Kotlin: Bare Kit    Swift: bare-kit-swift
              (bridge.mjs)            worklet IPC          worklet IPC
                     \                   |                   /
                          QVAC worker: runs the model on the device
```

The native code stays small: start the worklet, move bytes, stop it. Types, streaming, cancellation and errors live once, in Dart.

## Phase 0: done (2026-12-08)

- [x] compact-encoding, bare-rpc and bare-stow in pure Dart, byte-checked against Holepunch's JS libraries
- [x] `QvacWorker`: start the QVAC worker in Bare from Dart, with no Node.js or HTTP
- [x] `QvacClient`: load, complete (streaming, cancel), embed, unload, heartbeat, plus raw access to all 54 methods
- [x] `QvacServerClient` for `qvac serve --openai`, web-safe
- [x] `qvac_sdk`: chat backends, `QvacChatController`, example app that builds for macOS and web
- [x] Pinned runtime installer, contract snapshot with checksums, live tests against the real worker

## Phase 1: desktop production (in progress)

| Step | Status (2026-12-09) |
|---|---|
| Generate typed Dart from `contract/<version>` | **Done.** `tool/generate.dart` writes `QvacApi` (54 methods + 3 progress variants), `QvacMethod`, 26 vocabularies, error codes and 531 `QvacModels`; a test fails on drift. Every method also has an easy function with typed results (see the SDK layer row). |
| `loadModel` with progress, registry downloads, `assessModelFit` | **Done.** Fit check verified live; the progress callback verified against a local load and in unit tests; a registry download ran once (Whisper Tiny). |
| Duplex streams (`transcribeStream`, `textToSpeechStream`, `bciTranscribeStream`, `completionOrchestrate`) | **Done, all four.** Transcription and streaming speech verified live (2026-12-09: Supertonic 3 Q4 spoke, Whisper heard it back); the worker's tool loop verified live with Qwen3 4B (the Dart handler answered its tool call); the brain-signal stream unit-tested against a scripted worker (its model was not approved for download). A cancel returns at once even while the worker waits for input. |
| Bundle Bare, the worker and its addons inside the app | **Done on macOS, Windows and Linux.** On Windows and Linux the folder is built the same way and the example's CMake copies it to `data/qvac` beside the executable, where `QvacRuntime.locate()` finds it; in CI the example app started the worker from it on Ubuntu 26.04 (615 ms) and Windows 10.0.26100 (1300 ms) ([SUPPORT.md](SUPPORT.md#ci)). On macOS: `dart run qvac:bundle_runtime` writes a self-contained folder (Bare, a 165 KB `bridge.bundle` packed with bare-tcp and bare-env, the worker from the SDK's own bundler, 37 add-ons; 211.9 MB, no JavaScript files) offline in 2.0 s; `QvacRuntime.bundled(dir)` runs it, warm start 260 ms. The example's build phase copies it into `Contents/Resources/qvac` and signs every add-on with the app's identity; the App Sandbox is on and Bare inherits it (checked with the kernel's `sandbox_check`). The sandboxed app chatted with Qwen3 4B at 130 tok/s. Left: Developer ID signing with the hardened runtime and notarization. A file picker for sandboxed apps is built (`QvacFilePicker`, see Phase 5). |
| Typed SDK layer with the JS SDK's names | **Done: 54 of 54 contract methods** (2026-12-09), each with a function named as in `@qvac/sdk` 0.26.0, typed results, progress where the contract streams it, and plain-language errors; long calls return a run (stream plus `result`). [COVERAGE.md](COVERAGE.md) maps each method to its function, unit test, live test and example, and `coverage_test.dart` fails when QVAC adds a method without one. 255 unit tests against a scripted worker; 45 live tests pass with Qwen3 4B on disk and the approved downloads (1.6 GB). Not run live, for want of an approved model (sizes in COVERAGE.md): decisions, reranking, classification, stereo depth, upscaling, image and video generation, worlds, music, brain signals; peer-to-peer discovery leaves the device and was not run; serving compute needs a worker bundled with QVAC's RPC server provider. |
| Device support check | **Done.** `QvacSupport` decides from OS, version, CPU and memory, then the worker's fit check; `connectQvac` runs on the device or throws `QvacNotSupportedException` with the reason (on device only since 2026-12-09); a server is the app's explicit choice (`connectQvacServer`). The x64 build ran under Rosetta 2 on the GPU at 125 tok/s ([SUPPORT.md](SUPPORT.md)). |
| Flutter controllers per feature | **Done for every feature group** (2026-12-09). Chat, voice in, voice out and search on either route; on device: images, upscaling, OCR, classification, translation, music, video, worlds, the worker's status (with pause and resume tied to the app being hidden) and model downloads with the fit check. Each has a controller, a ready-made Material 3 screen, controller tests and widget tests against a scripted worker, and a screen in the example app; [COVERAGE.md](COVERAGE.md) names the controller for each contract method. Not run against a live model in Flutter: the music, video, world, image, upscaling and classification models were not approved for download. |
| CI on macOS, Windows and Linux with a tiny model, cached | **Done without a model.** Every pull request installs the runtime, makes the folder and starts the worker from each on linux-x64, linux-arm64, win32-x64 and darwin-arm64 (heartbeat, system resources, capabilities, exit code 0), and runs the example app's integration test on Linux and Windows ([SUPPORT.md](SUPPORT.md#ci)). Left: a tiny cached model, once the owner OKs its download (name, source, size). |

Exit test: a signed macOS app and a Windows build download a model, chat, transcribe and speak, with no runtime installed beforehand.

## Phase 2: Android (built, waiting for a phone)

| Step | Status (2026-12-09) |
|---|---|
| Does the official AAR expose its IPC stream, or only its Kotlin client? | **It exposes it.** Each `io.tether:qvac-sdk-android*` archive carries the harness bare-stow generated for its worker, a public `start(context, …)` that returns the Bare Kit `Worklet` and a bare-stow `Ipc` (`data` flow, `write`, `terminate`, `wait`). So neither fallback was needed: no hand-made `qvac bundle sdk` worker, no raw JSON through the Kotlin client. The plugin calls that harness, the same start QVAC's own `AndroidBareKitTransport` uses. |
| Start the worker with Bare Kit from a small Kotlin plugin | **Done.** `QvacSdkPlugin` (one Kotlin file): start, stop, suspend, resume, and the exit report. It refuses below API 29, in a process that is not 64-bit ARM, on an emulator, and after a worker died uncleanly (as QVAC's transport does), before any QVAC or Bare Kit class loads. |
| Pipe the IPC bytes to Dart | **Done.** A `BasicMessageChannel` with the binary codec, both ways; one writer coroutine keeps Dart's frames in order. The bytes are the bare-rpc stream (bare-stow's control frames stay in Kotlin), so Dart's `RpcClient` and `RpcJsonTransport` run unchanged. `QvacAndroidWorker` is the Dart transport; `connectQvac` picks it on Android. Tested against a scripted Kotlin side with real bare-rpc frames. |
| Getting the runtime | **Done.** The archives are not on Maven Central (404). `dart run qvac:install_android_runtime <profile>` downloads one from QVAC's GitHub release, checks its SHA-256 against the release's list and unpacks it into `~/.qvac_sdk/android/0.26.0` (13.0 s for `aio`). The app picks the profile with `qvacAndroidProfile` in `android/gradle.properties`; Bare Kit v0.2.10 and bare-stow host v0.2.3 are held exactly (the archive asks for `v0.2.+`). |
| `abiFilters`, minSdk, model storage, background | **Done.** Bare Kit ships x86_64 and armeabi-v7a builds that cannot load QVAC's arm64-only add-ons (75.2 MB measured); the example excludes those two files instead of filtering every ABI, so 32-bit and x86_64 phones still install the app (and are told QVAC cannot run there). The app keeps minSdk 24: six libraries in the archive declare 29, and the plugin's manifest overrides them. Models live under the app's files folder (`.qvac`). The worker is suspended when the app is hidden (30 s linger) and resumed when shown. |
| Device check | **Done.** `QvacSupport`: Android 10 (API 29) or later, arm64, a real phone is *documented* (on device); older phones, 32-bit, emulators and phones under 4 GB get `QvacNotSupportedException` with the reason; nothing switches to a server. |
| Run on a phone | **Open.** No phone was connected (`adb devices` empty). The arm64 release APK builds (334.6 MB with every capability, 190.6 MB with chat and embeddings only) and carries the worker, its 54 add-ons and Bare Kit; nothing has run on Android yet. |

Exit test: a Pixel-class phone loads a 1B model and streams a chat from the same example app.

## Phase 3: iOS (built, run on the simulator, waiting for the iPhone)

| Step | Status (2026-12-09) |
|---|---|
| Does Tether ship an iOS archive, as it ships the Android ones? | **No.** The `sdk-v0.26.0` release has Android, JVM and Python archives only. So the worker is built the way QVAC's Expo plugin builds it, with the same pinned tools: `dart run qvac:install_ios_runtime <llm\|aio>` installs `@qvac/sdk` and Tether's iOS add-on packages from npm (`@qvac/fabric-ios` and four more), and bare-stow, the SDK's bundler, writes one Swift package: Bare Kit, the worker bundle, every add-on as an xcframework, and the harness bare-stow generates for it. Expo's plugin writes Bare Kit and the add-ons the same way (`ios/QvacBareKit`) and runs its JavaScript harness; this one asks bare-stow for the Swift harness instead. QVAC's own bundle check passes for every iPhone and simulator host (Bare 1.40.0). |
| Embed bare-kit-swift on JavaScriptCore | **Done.** bare-kit-swift 2.6.0 with the `JavaScriptCore` trait, held exactly with bare-stow-host-swift 0.2.2: the newest releases before QVAC 0.26.0 shipped, as on Android. The built app links Apple's JavaScriptCore and carries no extra entitlement, so a free Apple account can sign it. |
| Same byte pipe to Dart over a platform channel | **Done.** `QvacSdkPlugin.swift` (one file): start, stop, suspend, resume and the exit report, on the same two channels as Android; one writer task keeps Dart's frames in order. `QvacMobileWorker` (was `QvacAndroidWorker`) is the one Dart transport for both phones; on iOS `__init_config` carries the runtime context QVAC's Expo client sends, so the worker applies its phone limits. Run on the iOS Simulator: the real worker started in the app in 530 to 612 ms, answered a heartbeat through the Swift pipe, and exited with code 0 (`example/integration_test`). |
| On device only on iOS 17 or later, real device, about 4 GB | **Done.** `QvacSupport`: iOS 17+ on a real iPhone or iPad is documented (on device); iOS 15 and 16 are not supported; the simulator is untested (QVAC's docs disagree on it), so it runs only when the app opts in; under 4 GB (in GB as devices are sold) is untested and under 2 GB not supported. The Swift side checks the version and the simulator again before Bare Kit starts. The app keeps Flutter's minimum, iOS 15. Models live in `Application Support/qvac`, kept out of iCloud and computer backups. |
| Run on an iPhone | **Open.** The owner's iPhone 11 was not available to Xcode (Developer Mode off or not connected). The signed device build is 164.9 MB with every capability and 60.6 MB with chat and embeddings. |

Exit test: an iPhone runs the example app on device, signed with a free Apple account.

## Phase 4: web, in the browser

QVAC has no browser runtime today; a web app reaches QVAC only through a server it chooses itself. Running in the browser would mean a WebGPU or WebAssembly build of the engines and a worker port to Web Workers. That is a question for the QVAC team rather than for this plugin. A spike would measure one small model's speed in a WebGPU llama.cpp build against the same prompts as [BENCHMARKS.md](BENCHMARKS.md).

## Phase 5: 1.0 on pub.dev (0.1.0 ready 2026-12-09; publishing is the owner's call)

### 0.1.0: eight packages, ready for pub.dev

| Package | What it is | pana (2026-12-09) | Platforms |
|---|---|---|---|
| `qvac` | the pure-Dart core | **160 / 160** | 6 of 6 |
| `qvac_sdk` | the Flutter SDK apps depend on | 140 / 160 | 5 of 6 (not the web, where a server is the only route) |
| `qvac_sdk_platform_interface` (new) | the contract the platform packages implement | 130 / 160 | 6 of 6 |
| `qvac_sdk_android` (new) | the Kotlin plugin | 130 / 160 | Android |
| `qvac_sdk_ios` (new) | the Swift plugin and the Files picker | 130 / 160 | iOS |
| `qvac_sdk_desktop` (new) | the Bare process host; the macOS Open panel | 130 / 160 | macOS, Windows, Linux |
| `qvac_cli` | the terminal tool: `setup`, `chat`, `transcribe`, `models`, `fit`, `bench` | 140 / 160 | 5 of 6 |
| `dartantic_qvac` | a dartantic_ai provider: `Agent('qvac:...')` | 140 / 160 | 5 of 6 |

The seven that depend on another package here cannot resolve on their own until it is on pub.dev, so pana (0.23.19) scored copies that point at the local packages by path. Every missing point is that measuring setup or not yet on GitHub: 20 for the path dependencies (pana's only analysis findings), and for the four new packages 10 for the repository check, which reads their pubspec from GitHub's `main` (they reach `main` when this branch merges). Every other section scored full. `dart doc --dry-run`: 0 warnings and 0 errors in all eight.

Publishing order (each needs the ones before it on pub.dev; the owner runs these, in each package's folder):

```bash
cd packages/qvac && dart pub publish --dry-run && dart pub publish
cd ../qvac_sdk_platform_interface && dart pub publish --dry-run && dart pub publish
cd ../qvac_sdk_android && dart pub publish --dry-run && dart pub publish
cd ../qvac_sdk_ios && dart pub publish --dry-run && dart pub publish
cd ../qvac_sdk_desktop && dart pub publish --dry-run && dart pub publish
cd ../qvac_sdk && dart pub publish --dry-run && dart pub publish
cd ../qvac_cli && dart pub publish --dry-run && dart pub publish
cd ../dartantic_qvac && dart pub publish --dry-run && dart pub publish
```


### Package layout

**Done (2026-12-09).** Federated, so each platform's native code ships on its own schedule (a Bare Kit update on iOS does not force an Android release), others can add a platform without forking, and pub.dev lists every platform. The split moved files: the Kotlin plugin is unchanged, the iOS Swift plugin only gained the file picker, the app-facing API is the same (`connectQvac`, `QvacMobileWorker`, `QvacSdkDesktop` and the rest still come from `package:qvac_sdk`), and apps depend on `qvac_sdk` alone, which endorses the three platform packages.

| Package | Holds | Comes from |
|---|---|---|
| `qvac` (pure Dart) | wire codec, `QvacClient`, the generated API, the server client, the desktop worker host, the runtime tools | unchanged |
| `qvac_sdk` (what apps depend on) | `connectQvac`, the controllers; endorses the packages below | today's `lib/`, without the channel code |
| `qvac_sdk_platform_interface` | `QvacSdkPlatform`: a worker process (`startProcessWorker`), the byte pipe (start, stop, suspend, resume, write, bytes in and the exit report), the file picker; `MethodChannelQvacSdk` over the three channels | the channel half of `QvacMobileWorker` and of `QvacFilePicker` |
| `qvac_sdk_android` | the Kotlin plugin and the Gradle wiring of Tether's archive | today's `android/` |
| `qvac_sdk_ios` | the Swift package plugin, with the Files picker | today's `ios/` |
| `qvac_sdk_desktop` | macOS, Windows and Linux (`dartPluginClass`): the Bare process host; on macOS a Swift package with the Open panel and security-scoped bookmarks | today's desktop branch of `connectQvac` and `QvacSdkDesktop` |

Each desktop app still copies the runtime folder itself (the example: an Xcode build phase on macOS, CMake on Windows and Linux). Whether Dart's build hooks can ship that folder without those edits was not checked during the split; it stays open.

### Versioning

- Each release supports exactly one QVAC SDK release, named in `supportedSdkVersion` and `contract/<version>`.
- A new QVAC contract is a minor version; a breaking change to the Dart API is a major version; fixes are patches. Until 1.0, the minor version takes the place of the major.
- Every package in this repository releases together, with one version number.
- README carries a compatibility table, one row per release:

| qvac_sdk | QVAC SDK | Bare | `@qvac/fabric` | Bare Kit (Android) | bare-kit-swift (iOS) |
|---|---|---|---|---|---|
| 0.1.0 | 0.26.0 | 1.40.0 | 0.36.1 | v0.2.10 | 2.6.0 |

### 1.0 checklist

| Item | State (2026-12-09) |
|---|---|
| Package names | **Decided** (owner, 2026-12-09): `qvac` for the pure-Dart core and `qvac_sdk` for the Flutter package, matching Tether's own SDK names; both were free on pub.dev on 2026-12-09. The repository becomes github.com/Liberalite/qvac_sdk (the owner renames it on GitHub). Both packages keep saying they are unofficial and not affiliated with Tether. `qvac_flutter` on pub.dev is another unofficial project (github.com/SebastianKumor/qvac_flutter: 0.3.0, published 2026-11-03, with `qvac_flutter_whisper`). |
| API docs | **Done.** `dart doc --dry-run`: 0 warnings in all eight packages (2026-12-09). The 5 in `qvac` came from contract text such as `[0, 1]` read as links; the generator now escapes it. |
| An example per capability | **Done.** `packages/qvac/example`: chat, transcription, speech, translation, OCR, diffusion, fine-tuning, search, registry, device check, server chat; the Flutter example app: a screen for every feature (chat, translation, search, voice in and out, music, images, upscaling, reading text, classification, video, worlds, model downloads, status, device). |
| CI | **Done.** Analyze, unit tests, the web build, contract checksums, the worker started on four desktop hosts, the example app on Linux and Windows, the `qvac_cli` and `dartantic_qvac` tests, and the four platform packages' tests. No model runs in CI yet: that waits for the owner's OK to download one (name, source, size). |
| `publish_to: none`, path dependency, version | **Done.** Removed; all eight packages are 0.1.0 and depend on each other with `^0.1.0`, which the workspace resolves to the local packages. Each has its own README (full links), CHANGELOG, LICENSE and example. |
| Platforms on pub.dev | **Done.** pana: `qvac` 6 of 6 platforms; `qvac_sdk` 5 of 6 (iOS, Android, macOS, Windows, Linux) through its endorsed platform packages; the web route (a server the app chooses) is not a declared plugin platform. |
| Pub points (pana) | **Measured**, in the table above. |
| `dart pub publish --dry-run` | **The owner runs it.** The local guard counts a dry run as a release and opens only on words the owner types. The commands, in publishing order, are under the pana table above. |
| Dependency versions | **Done** (owner decision, 2026-12-09): every published package takes caret ranges (`^3.0.8`, `^1.6.0`, `^2.7.0`, `^4.0.1`, `plugin_platform_interface: ^2.1.8`, and `^0.1.0` for the packages here); dev dependencies and the example app keep exact pins. The lockfile gained only `plugin_platform_interface` 2.1.8. |
| Contract coverage | **Done:** 54 of 54 methods have a typed function; [COVERAGE.md](COVERAGE.md); a test keeps it at 100%. |
| LICENSE, NOTICE | Apache-2.0, present. |
| CHANGELOG | **Done.** One per package at 0.1.0, the four new ones included; the repository CHANGELOG keeps the history. |
| Model file picker for sandboxed apps | **Done on macOS, measured** (2026-12-09, the example's sandboxed release build on the M5 Max). `QvacFilePicker`: the Open panel with read-only security-scoped bookmarks on macOS (`qvac_sdk_desktop`), the Files picker with bookmarks on iOS (`qvac_sdk_ios`). Picking the Qwen3 4B GGUF from another app's container worked with no extra prompt and saved its bookmark. The first load failed: QVAC 0.26.0 checks a local model by listing its folder (`load-model.js`), and the kernel's `sandbox_check` allowed the picked file but denied its folder, for the app and for the worker. The picker now hands out a link to the file in a folder of the app's own, so QVAC lists a folder it may read. Measured with it: after a relaunch, **Open … again** reopened the model from its bookmark with no panel, and the worker mapped the 2,497,280,480-byte file (3.0 GB resident) and loaded it. A worker already running before the reopen may read the file too (`sandbox_check`: allowed). Not measured: a chat reply in this run, and the picker on an iPhone. |
| Open before 1.0 | Android never run on a phone; iOS not yet run on an iPhone (the Files picker with it); Developer ID signing and notarization on macOS. |

## Later

- QVAC's peer-to-peer offload for phones that can run QVAC but are slow: another machine runs the model, reached peer to peer, as the user's explicit choice. The typed calls exist (`startRpcServer`, `stopRpcServer`, `discoverRpcServers`); measured 2026-12-09, SDK 0.26.0's default worker has no RPC server provider, so serving needs `bundle_runtime` to build a worker with `rpcServerProvider: '@qvac/sdk/ggml-rpc-server/provider'`.

## Not in scope

Changing QVAC itself, fine-tuning UIs, P2P model sharing (it works inside the worker already; it needs no Dart code).
