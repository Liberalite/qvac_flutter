# Scan: what was read to build this

Everything below was read or run on 2026-12-08. If QVAC changes, start here and re-check each line.

## Sources

| Source | Version or commit | Used for |
|---|---|---|
| qvac.tether.io, docs.qvac.tether.io: SDK intro, how it works, platform support, JS/TS SDK (Expo and iOS notes), Kotlin SDK, HTTP server | read 2026-12-08 | platform matrix, worker model, server surface |
| github.com/tetherto/qvac, `packages/sdk`, `sdk-python`, `sdk-kotlin` | tag `sdk-v0.26.0`, commit `852e554` | worker entry and shim, contract exporter, Python transport and payloads |
| github.com/holepunchto/bare-rpc-python | `a05b1c4` | bare-rpc frame layout and stream flags |
| github.com/holepunchto/bare-stow-host-python | `cd8ebcd` | stow framing and control messages |
| github.com/holepunchto/bare-sidecar-python | `d086ca0` | how the official host spawns Bare |
| npm `@qvac/sdk` 0.26.0, `@qvac/cli` 0.22.0 | pinned | the worker, `qvac serve`, the contract export |
| npm `bare-rpc` 2.2.0, `compact-encoding` 3.7.1 | pinned | golden test vectors |
| npm `bare-stow-runtime` 0.1.3, `bare-stow-protocol` 0.1.1, `bare-sidecar` 1.0.0 | pinned | worker-side lifecycle |
| npm `bare-runtime` 1.40.0, `bare-tcp` 2.6.1, `bare-env` 3.0.1 | pinned | the runtime the desktop host starts |
| GitHub release `sdk-v0.26.0`: `qvac-sdk-android-0.26.0-maven.zip` (`aio`), `-llm-`, and `qvac-sdk-kotlin-0.26.0-SHA256SUMS`; `packages/sdk-kotlin` (`android-barekit`, README, `ANDROID_IMPLEMENTATION.md`) | read 2026-12-09 | the Android worker, its harness and add-ons; how QVAC's Kotlin transport starts it |
| github.com/holepunchto/bare-kit-kotlin, bare-stow-host-kotlin | tags `v0.2.10`, `v0.2.3` (JitPack) | `Worklet` (suspend, resume) and `Ipc` (data, write, terminate, wait) |
| `@qvac/sdk` 0.26.0 `dist/src/expo/plugins` (`withQvacSDK`, `withMobileBundle`, `withBareKit`), `dist/src/commands/bundle` (`link.js`, `ios-engine.js`, `entry-gen.js`); `bare-stow` 0.4.3 (`lib/target/bare-kit.js`, `lib/target/swift.js`, `lib/language/swift.js`); npm `@qvac/fabric-ios` and the other `-ios` packages | read 2026-12-09 | how QVAC builds its iOS worker, and the Swift package bare-stow writes |
| github.com/holepunchto/bare-kit-swift, bare-stow-host-swift | tags `v2.6.0` (2026-12-04), `v0.2.2` (2026-12-01); `v0.2.3` is from 2026-12-07 | `Worklet`, `IPC`, the `JavaScriptCore` trait; `BareStowHost.IPC` |
| docs.qvac.tether.io: platform support, JS/TS SDK, Expo tutorial | read 2026-12-09 | iOS 17+, arm64; simulators; JavaScriptCore by default |
| pub.dev API (`/api/packages/<name>`, `/api/search?q=qvac`); github.com/subosito/flutter-action issue 345 | read 2026-12-09 | package names for 1.0; Flutter on Linux arm64 runners |

## Findings

1. **The worker is the product.** All three official clients are thin; they drive the same Bare worker with the same JSON contract over `bare-rpc` (command 0) inside `bare-stow` frames. A fourth client needs those two wire formats and nothing else.
2. **The contract is exportable.** `@qvac/sdk` ships `dist/scripts/export-contract.js`. It needs `prettier` at run time, which the npm package does not install. 54 methods (32 request-reply, 18 server-stream, 4 duplex) and 139 types.
3. **Stream replies are newline-delimited JSON** on a `bare-rpc` response stream. Completion frames carry `events` arrays: `contentDelta`, `thinkingDelta`, `toolCall`, `toolError`, `completionStats` (tokens per second, time to first token, token counts), `completionDone`.
4. **Errors travel in-band** as `{"type":"error","name","code","message"}`, not as `bare-rpc` errors.
5. **The worker shim takes any duplex stream** (`runEntry(medium, entryPath)` in `dist/src/worker/shim.js`). This is what makes a Dart host possible without passing descriptors.
6. **`bare-sidecar`'s Bare always opens descriptor 3** as its IPC and exits when it closes. A Dart child has no descriptor 3, so that build exits with code 0 right after the worker reports ready. The standard `bare-runtime` CLI has no such rule.
7. **npm with `--ignore-scripts` leaves `bare-runtime-<host>/bin/bare` without its execute bit.** The installer sets it.
8. **Platform matrix (QVAC docs):** macOS 14+ on Apple silicon (Metal); iOS 17+ through Expo only; Linux (Ubuntu 22+; Vulkan, CUDA, ROCm); Android 10+ arm64, physical devices only, through Expo or Kotlin; Windows 10+ x64 (Vulkan, CUDA). No browser runtime. 4 GB RAM recommended.
9. **The Kotlin SDK is a preview**, shipped as Maven zips in GitHub releases, one per capability profile (`assistant`, `llm`, `speech`, `vision`, `media`, `robotics`), arm64-v8a only. Without `abiFilters` an app carries about 108 MB of unusable libraries.
10. **On iOS the worker runs on JavaScriptCore by default** (bare-kit-swift 2.5.0 or newer), so a free Apple account can sign; V8 needs an extra entitlement.
11. **`qvac serve --openai`** exposes chat, embeddings, RAG, images, video, transcription, speech and fine-tuning in OpenAI shape, defaults to a 1,024-token context (set `ctxSize`), and refuses to bind off loopback without an API key.
12. **Flutter pins `test_api`**, so a workspace that mixes Dart and Flutter packages must use `test` 1.31.1 (not 1.33.0).
13. **Streaming Whisper needs a voice-activity model.** Without `modelConfig.vadModelSrc` the worker answers `VAD_MODEL_REQUIRED`; the registry has `VAD_SILERO_5_1_2` (0.9 MB).
14. **A bundled worker attaches to `Bare.IPC` itself**, and `Bare.IPC` is writable in the standard runtime, so the same bridge runs bundles.
15. **`async*` streams only see a cancel at their next `yield`.** A line splitter written that way hung when a quiet stream was cancelled; it is now a plain controller.
16. **A test's `skip: false` overrides its group's skip** in `package:test`. That is how a download test ran unasked once; each download test now carries its own skip.
17. **`qvac bundle sdk` is the SDK's own `bundleSdk`** (`@qvac/sdk/commands`), so the installed runtime can build a worker bundle with Node and no `@qvac/cli`. Its output folder must sit inside the project, or its check that the JS harness's dependencies resolve fails.
18. **bare-pack's `writeFile` can return the resolution** of an offloaded add-on. The bridge bundle points its add-ons at the worker's `index.bundle.d`, so the same file is never shipped or loaded twice.
19. **A sandboxed app's helper is signed with exactly `app-sandbox` and `inherit`** (Apple's App Sandbox docs: any other sandbox key aborts the child). `inherit` only makes sense under a sandboxed parent, so the build phase reads the app's entitlements and adds it only then; the unsandboxed case with `inherit` was not tried.

20. **`@qvac/sdk` 0.26.0 has no `rag` function.** Its `dist/index.d.ts` exports `embed`, `embedBatch`, `createVectorIndex` and `loadVectorIndex`; `examples/rag/*.js` build retrieval from them (TurboVec in the worker, or an outside store). The Dart SDK layer mirrors those names.
21. **SDK 0.26.0 pins `@qvac/fabric` 0.36.1**, whose optional dependencies are darwin-arm64, darwin-x64, linux-x64, linux-arm64 and win32-x64 (android-arm64 and ios are peers). npm has `@qvac/fabric-darwin-x64` up to 0.38.0 and no `@qvac/fabric-win32-arm64` (404); `bare-runtime-win32-arm64` 1.40.0 exists.
22. **Every QVAC and Bare binary for macOS is linked for macOS 13.0** (`vtool -show-build`: `minos 13.0`, arm64 and x64 alike, one x64 add-on 12.0), while QVAC's docs say macOS 14. macOS 12 cannot load them.
23. **The x64 build runs under Rosetta 2 on the GPU.** An x86_64 Bare on Apple silicon is translated (`P_TRANSLATED`), reports `backendDevice: gpu`, and chatted at 125 tok/s with Qwen3 4B; an x86_64 process reads `hw.optional.arm64 = 1` and `sysctl.proc_translated = 1`.
24. **`translate` with `modelType: llm` and Qwen3 4B Instruct 2507 returns one empty token**, through the raw contract call too; QVAC's LLM translation likely expects a translation-tuned model (the registry has SalamandraTA). Not investigated further.
25. **A chat GGUF does not load as an embedding model** (`llamacpp-embedding`: "model initialization returned a null model/context"). The worker's vector index needs no loaded model: it took hand-made vectors.
26. **`transcribe(metadata: true)` sends segments, not text**; the Dart `Transcription.text` joins them. A WAV given as bytes transcribes even when Whisper was loaded with `audioFormat: s16le` for live audio.
27. **`qvac serve --openai` 0.22.0's audio routes:** `/v1/audio/transcriptions` takes multipart `file` and `model` and answers `{text}`; `/v1/audio/speech` with `response_format: pcm` answers raw 16-bit mono PCM with the rate in `X-Audio-Sample-Rate`, and needs `voice` unless the server sets a default (read from `dist/serve/extensions/openai`).
28. **Each Android archive exposes its worker's IPC.** `io.tether:qvac-sdk-android*` 0.26.0 carries the harness bare-stow generated for its worker: a public `start(context, options, timeout, grace)` returning the Bare Kit `Worklet` and a bare-stow `Ipc` whose `data` and `write` carry the bare-rpc stream. QVAC's own `AndroidBareKitTransport` starts the worker the same way.
29. **The archives are not on Maven Central** (`repo1.maven.org` 404 for `io.tether:qvac-sdk-android-llm:0.26.0`); each `sdk-v0.26.0` GitHub release carries one Maven zip per profile and a `SHA256SUMS`. The shared Kotlin modules are byte-identical across profiles. Holepunch's libraries come from JitPack, asked for as `v0.2.+`.
30. **Six libraries declare minSdk 29**: `io.tether.qvac.sdk`, `io.tether.qvac.sdk.barekit`, `to.holepunch.bare.kit`, `to.holepunch.bare.rpc`, `to.holepunch.bare.stow.host`, `to.holepunch.compactEncoding`. A library's `tools:overrideLibrary` covers them at the app's merge.
31. **Bare Kit v0.2.10 ships for arm64-v8a, armeabi-v7a and x86_64**; QVAC's add-ons for arm64-v8a only. `--target-platform android-arm64` does not drop Bare Kit's other two builds (75.2 MB); a packaging exclude does.
32. **QVAC's archive keeps `to.holepunch.bare.kit.**` and `io.tether.qvac.sdk.barekit.**` from R8**; Bare Kit keeps its JNI callbacks.
33. **Tether ships no iOS archive.** The `sdk-v0.26.0` release has Android, JVM and Python archives only. QVAC's Expo plugin builds iOS itself: `bundleSdk` with the `react-native` target for the hosts `ios-arm64`, `ios-arm64-simulator`, `ios-x64-simulator` on JavaScriptCore, then bare-stow's `link` writes `ios/QvacBareKit` (Bare Kit and every add-on as an xcframework).
34. **bare-stow's `bare-kit` target with the Swift language writes a whole Swift package**: `Package.swift` (bare-kit-swift with the `JavaScriptCore` trait, bare-stow-host-swift, each add-on a binary target), the generated `Harness.swift` with `start(options:timeout:grace:)` returning the `Worklet` and a `BareStowHost.IPC`, and the bundle as a resource. `bundleSdk` passes no engine to that target, so it would pick V8; calling bare-stow directly with `targetOptions: {engine: 'javascriptcore'}` selects JavaScriptCore.
35. **The split add-ons' iOS builds are their own npm packages**, named by the base packages' peer dependencies: `@qvac/fabric-ios`, `asr-ggml-ios`, `audiogen-ggml-ios`, `diffusion-cpp-ios`, `tts-ggml-ios`; the other add-ons carry `ios-*` prebuilds themselves. Every iPhone build is linked for iOS 15.0.
36. **QVAC's docs disagree on the simulator**: the platform table says "Devices and simulators", the Expo tutorial says a physical device is required. qvac_sdk marks it untested.
37. **No `SIMULATOR_*` variable reaches a Flutter app on the iOS 27.1 simulator**; `hw.machine` gives the Mac's CPU there and the model (`iPhone12,1`) on a device, and `hw.memsize` the Mac's memory.
38. **The worker's phone limits follow the runtime context**: with `runtime: react-native` (what QVAC's Expo client sends) it caps the automatic prompt cache at 512 MB instead of 4 GB and drops multi-GPU settings; QVAC's Kotlin transport sends no `runtime`.
39. **A local Swift package can be found from a plugin's manifest**: `Context.environment` and `FileManager` work in Xcode's manifest evaluation, so the plugin's `Package.swift` adds `QvacWorker` from `~/.qvac_sdk/ios/<version>` (or `QVAC_IOS_WORKER`) only when it exists.
40. **`qvac_flutter` is taken on pub.dev** by another unofficial project (github.com/SebastianKumor/qvac_flutter: 0.3.0, published 2026-11-03, no verified publisher), with `qvac_flutter_whisper`. `qvac`, `qvac_sdk` and `qvac_dart` are free.
41. **Flutter's setup action cannot install Flutter on Linux arm64 runners** (subosito/flutter-action issue 345: its release list has no Linux arm64 archive); a git clone of the release tag works there.

## How each finding was checked

| Finding | Check |
|---|---|
| 1, 3, 5 | the Dart host loads a model and streams a reply ([BENCHMARKS.md](BENCHMARKS.md)) |
| 2 | `tool/export_contract.sh` and `contract/0.26.0/SHA256SUMS` |
| Wire format | `tool/golden_vectors.mjs` output equals the vectors in `packages/qvac/test/wire_test.dart` |
| 6 | a traced run: `ready` received, socket reset, process exit code 0 |
| 7 | `Permission denied` on first spawn, fixed by `chmod +x` |
| 12 | `flutter pub get` refused `test` 1.33.0 |
| 17, 18 | `dart run qvac:bundle_runtime` (`network: false`, no npm install), then the bundled live test |
| 19 | the sandboxed example chats; `sandbox_check` reports its Bare child sandboxed |
| 20, 21, 27 | read in the installed `@qvac/sdk` 0.26.0 `dist`, `npm view`, and `@qvac/cli` 0.22.0's `dist` |
| 22 | `vtool -show-build` over every `prebuilds/darwin-*/*.bare` and both Bare binaries |
| 23 to 26 | live runs on 2026-12-09 (`test/live_sdk_test.dart`, [SUPPORT.md](SUPPORT.md#intel-macs)) |
| 28 | `javap` and the sources jar of the `llm` archive (`Harness.kt`); the plugin calls it and the APK builds |
| 29 | `curl` of Maven Central; `gh api` of the release; `shasum` across the `llm` and `aio` zips |
| 30 | the manifest merger's errors, then every transformed manifest in the Gradle cache |
| 31, 32 | `unzip -l` of the built APKs; the archives' `proguard.txt`; R8's `mapping.txt` |
| 33, 35 | `gh release view sdk-v0.26.0`; `npm view` of each package; `vtool -show-build` of the `ios-arm64` prebuilds |
| 34, 39 | `dart run qvac:install_ios_runtime`, then `flutter build ios --release` with the default folder and with `QVAC_IOS_WORKER` |
| 36 | the two pages, read 2026-12-09 |
| 37 | `flutter test integration_test` on the simulator, printing the app's environment and `detectQvacDevice()` |
| 38 | `@qvac/inference` 0.26.0 `runtime/state.js` (`isMobile`) and `llamacpp-completion/ops/kv-cache-session.js` |
| 40 | `curl` of the pub.dev API |
| 41 | the CI job `runtime (linux-arm64)` |
