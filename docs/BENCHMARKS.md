# Benchmarks

All numbers were measured on 2026-12-08 between 19:30 and 21:20 (UTC+2) on one machine, except the section on the runtime inside the app (2026-12-09) and the two on the features that had no live test and on the smeared video (2026-12-10). They show that the Dart route adds no measurable cost; they are not a hardware comparison. Phone numbers do not exist yet: the Android and iOS sections have build and package numbers, and iOS a run on the simulator.

**Machine:** Apple M5 Max, 128 GB, macOS 26.7.3. **Software:** QVAC SDK 0.26.0, `@qvac/cli` 0.22.0, Bare 1.40.0, Dart 3.13.7, Flutter 3.47.9.
**Models:** Qwen3 4B Instruct 2507 Q4_K_M (2.5 GB GGUF), Qwen3 30B-A3B Instruct 2507 Q4_K_M (18.6 GB GGUF); for the 2026-12-10 section, the registry models it names.

## Dart talking to the worker directly

| Run | Worker start | Model load | Tokens | Speed | First token |
|---|---|---|---|---|---|
| `example/qvac_chat.dart`, Qwen3 4B | 519 ms | 4,161 ms | 35 | 147.0 tok/s | 42 ms |
| Flutter example app (macOS), Qwen3 4B | not timed | not timed | 72 | 140 tok/s | 39.1 ms |
| CLI with the runtime from `install_runtime`, Qwen3 4B | not timed | 4,243 ms | 1 | 122.8 tok/s | 25 ms |

Speed and first token are the worker's own `completionStats`. A one-token reply's speed figure is noise.

## Live tests (`dart test -t live`)

| Test | Result |
|---|---|
| start, heartbeat, load, stream a reply, unload, close, process exits | pass |
| cancel a reply after 5 deltas, then heartbeat and a second reply on the same worker | pass |
| a bundled runtime folder, with no JavaScript on disk, starts a worker and chats (`QVAC_LIVE_BUNDLE`, 2026-12-09) | pass, 3.3 s |

## Phase 1 additions

| Run | Result |
|---|---|
| Live transcription: macOS `say` speech, 16 kHz f32le, sent in 100 ms chunks to Whisper Tiny with Silero VAD | text: "The quick brown fox jumps over the lazy dog." |
| Worker from a `qvac bundle sdk` bundle, through the Dart bridge | first ever start 8,774 ms (cold disk and macOS first-run checks of the add-ons), then 263 ms and 265 ms |
| Worker from installed `node_modules`, same session | 514 ms |
| `assessModelFit` for `QWEN3_600M_INST_Q4`, no download | answers with a verdict |

## Phase 1: the runtime inside the app (2026-12-09, 06:15 to 06:35, UTC+2)

Same machine and software; Qwen3 4B Instruct 2507 Q4_K_M.

| Run | Result |
|---|---|
| `dart run qvac:install_runtime` (npm, pinned) | 226 packages in 29 s |
| `dart run qvac:bundle_runtime`, offline | 2.0 s (the SDK's bundler alone: 0.57 s) |
| The folder | 211.9 MB: Bare 47.8 MB, `bridge.bundle` 165 KB, `worker/index.bundle` 12.6 MB, 38 add-on libraries 151.3 MB, 4 privacy manifests, one `package.json`; no JavaScript files |
| `example/qvac_chat.dart` with `QVAC_RUNTIME_DIR` set to the folder, first run | worker start 6,129 ms (cold disk and macOS first-run checks of the new add-ons), load 4,688 ms, 26 tokens, 142.4 tok/s, first token 42 ms |
| The same, second run | worker start 260 ms, load 455 ms, 24 tokens, 141.3 tok/s, first token 40 ms |
| Flutter example, folder in `Contents/Resources/qvac`, signed ad hoc, App Sandbox off | 24 tokens, 143 tok/s, first token 39.3 ms |
| The same app with the App Sandbox on, model in the app's container | 24 tokens, 130 tok/s, first token 489 ms (one run) |
| `sandbox_check` on the running processes | the app: sandboxed; its Bare child: sandboxed; the shell that asked: not |
| `codesign --verify --strict` | the app valid; all 38 add-ons valid |
| `flutter build macos --release` | 254.3 MB app |

The sandboxed run's first token (489 ms against about 40 ms elsewhere) is a single measurement; its cause was not measured.

## The SDK layer and device support (2026-12-09)

| Run | Result |
|---|---|
| `completion` through the typed run (Qwen3 4B), `result.stats` | `backendDevice: gpu`, stop reason `eos` |
| `transcribe` a 2.5 s WAV of macOS `say`, from a file and as bytes (Whisper Tiny, cached) | "The quick brown fox jumps over the lazy dog." both ways; one timed segment 0.00 to 2.50 s |
| Live transcription with the voice-in controller's model config (`s16le`, Silero VAD), 100 ms chunks | the same sentence, 109 ms for the whole stream |
| Worker vector index: create, add 3, search, write, load, search, dispose | best hit right, score 1.0000; the snapshot reloads with 3 entries |
| `QvacSupport.check` on this Mac | macOS 26.7.3, arm64, 128 GB: measured |
| `QvacSupport.checkFit` for `QWEN3_600M_INST_Q4` and `WHISPER_TINY`, no download | fits |
| x64 worker under Rosetta 2, Qwen3 4B, 102 tokens | 124.9 tok/s, first token 530 ms, GPU; first start 14.6 s, load 5.6 s ([SUPPORT.md](SUPPORT.md#intel-macs)) |

## Phase 2: the Android build (2026-12-09, 08:20 to 08:40, UTC+2)

Built on the same Mac with Android Gradle plugin 9.1.0, Kotlin 2.4.0, Gradle 9.3.1 and JDK 21. No phone was connected, so nothing here ran on Android: these are build and package numbers only.

| Run | Result |
|---|---|
| `dart run qvac:install_android_runtime aio` | 112.9 MB archive downloaded, SHA-256 checked, unpacked: 13.0 s |
| `dart run qvac:install_android_runtime llm` | 57.7 MB archive, same checks |
| `flutter build apk --release --target-platform android-arm64`, `aio` profile, warm Gradle | 334.6 MB APK in 16.5 s; `native-code: 'arm64-v8a'`, `minSdkVersion: 24` (`aapt2 dump badging`) |
| What that APK carries | 57 libraries (330.1 MB): the archive's 54 add-ons, Bare Kit (45.7 MB), Flutter and the app; the worker bundle (12.8 MB), whose SHA-256 equals the `workerSha256` in the archive's `profile.json` (`5e9e8c4a…`) |
| The same without the two Bare Kit exclusions | 409.8 MB: Bare Kit for x86_64 (47.2 MB) and armeabi-v7a (28.0 MB) that cannot load QVAC's add-ons |
| `llm` profile, same build | 190.6 MB APK, 45 libraries (187.3 MB); `profile.json` says `LLM`, `EMBEDDINGS` |
| Multi-ABI build (`flutter build apk --release`), `aio` | 368.2 MB; `armeabi-v7a` and `x86_64` hold only `libflutter.so` and `libapp.so` |
| R8 (release) | the plugin and bare-stow's `Ipc` are renamed (called directly); QVAC's keep rules hold the worker harness and Bare Kit |
| `flutter build web` of the example after the change | built |

## Phase 3: the iOS build (2026-12-09, 10:10 to 10:30, UTC+2)

Built on the same Mac with Xcode 27.1 (Swift 6.4), Node.js 24.22.1 and npm. Team signing with an Apple Development certificate. The owner's iPhone 11 was not available to Xcode, so nothing ran on an iPhone; the simulator rows ran on the iPhone Duo simulator, iOS 27.1, on this Mac.

| Run | Result |
|---|---|
| `dart run qvac:install_ios_runtime llm`, empty folder | 35.7 s: npm installs `@qvac/sdk` 0.26.0 and Tether's iOS add-ons (`@qvac/fabric-ios` 0.36.1, `asr-ggml-ios` 0.16.0, `audiogen-ggml-ios` 0.14.0, `diffusion-cpp-ios` 0.38.3, `tts-ggml-ios` 0.19.0), bare-stow writes the package; 27 add-ons, 41.5 MB on a phone with the worker bundle |
| `dart run qvac:install_ios_runtime aio`, npm already installed | 4.2 to 6.4 s; 37 add-ons, 145.8 MB on a phone with the worker bundle |
| QVAC's bundle check (`verifyBundle`, network on) | passed for `ios-arm64`, `ios-arm64-simulator`, `ios-x64-simulator`: Bare 1.40.0 in bare-kit-swift 2.6.0 (bare-kit 3.5.0); every add-on's iPhone build has minimum iOS 15.0 (`vtool`) |
| `flutter build ios --release` of the example, `aio`, after `flutter clean` | 164.9 MB `Runner.app` in 38.6 s (Xcode 28.5 s): 40 frameworks (37 add-ons, Bare Kit 1.7 MB, Flutter 10 MB, the app 6.0 MB), worker bundle 9.2 MB |
| The same with `llm`, chosen by `QVAC_IOS_WORKER` | 60.6 MB, 30 frameworks |
| Signature and engine | `codesign --verify --deep --strict` passes; entitlements are only `application-identifier`, team and `get-task-allow` (no extended virtual addressing); Bare Kit links `/System/Library/Frameworks/JavaScriptCore.framework`; `MinimumOSVersion` 15.0 |
| `flutter test integration_test` on the simulator (opted in) | the worker started in the app in 530 to 612 ms, answered a heartbeat through the Swift pipe, and exited with code 0 on close; without the opt-in the Swift side refused it (`UNSUPPORTED_DEVICE`) |

## Every feature that had no live test (2026-12-10, 08:30 to 10:30, UTC+2)

Same machine and software. The models the owner approved on 2026-12-10, downloaded from QVAC's registry at about 7 MB/s. `packages/qvac/test/live_models_test.dart` gives each feature a worker of its own: start and load is the time from starting the worker to the model being ready (cached files), call is the feature's own calls, and peak is the worker's peak physical footprint (`footprint`, which on Apple silicon counts GPU memory too).

| Feature | Model | Start and load | Call | Worker peak | What came back |
|---|---|---|---|---|---|
| `classify` | `MOBILENETV3_3CLASS_V3_FP16`, 3.1 MB | 1.0 s | 0.2 s for 6 photos | 388 MB | Tether's six sample photos each in its own class (food, report, other), top class 53.9% to 97.5% |
| `upscale` | `REALESRGAN_X4PLUS_ANIME_6B`, 17.9 MB | 0.8 s | 0.6 s | 336 MB | 200 x 100 PNG to 800 x 400, 556 ms on the GPU |
| `decide` | `LAYA_MULTILINGUAL_322M_Q8_0`, 348.4 MB, on the CPU | 1.2 s | 0.1 s for 3 decisions | 804 MB | department billing (0.994), refund 0.987; a batch of two: technical, billing |
| `bciTranscribe`, `bciTranscribeStream` | `BCI_WINDOWED`, 87.8 MB | 0.9 s | 0.2 s for 3 calls | 685 MB | the calls run on a made-up 40 s signal; no recording of brain signals ships with QVAC, so what the model reads was not checked |
| `diffusion` | `SD_V2_1_1B_Q4_0`, 2,185.5 MB | 2.6 s | 6.2 s, 20 steps (3.76 steps/s) | 2,885 MB | 512 x 512 PNG |
| `audioGen`, `audioUnderstand`, `audioEdit` | ACE-Step 1.5 Turbo, 4 files, 3,277 MB, `useGpu` | 2.8 s | 2.0 s, 1.5 s, 1.7 s | 2,066 MB | 9.20 s of 48 kHz stereo for 10 s asked; described as a melancholic piano piece, 103 bpm, G minor; a 4 s repaint |
| `worldCreateScene`, `worldStep` | ABot World 0.5B, 4 files, 13,353.8 MB | 6.0 s | scene 3.3 s; 3 blocks 17.8 s | 9,601 MB | a 448 x 256 world from SD 2.1's picture; blocks of 9, 12 and 12 JPEG frames (the first 11.3 s, then 2.5 s each); the walked frames continue the picture |
| `video` | Wan 2.2 TI2V 5B Turbo, Tether's documented set (FP16 text encoder), 3 files, 16,340.5 MB, `offloadToCpu` and `vaeTiling` as Tether's example | 27.1 s | 962 s, 4 steps: text 10.0 s, denoise 19.3 s, VAE decode 932.7 s | 26 GB | a 49-frame 640 x 352 clip at 24 fps, AVI 1.9 MB: a white cup on a tiled table, not smeared (2026-12-10, 14:32 to 14:48) |

| Run | Result |
|---|---|
| ACE-Step, the same 10 s track, without `useGpu` (its default) | 26.0 s on the CPU (`gpuFallbackReason` 1, not requested), against 2.8 s with it |
| SD 2.1 with and without `prediction: 'v'`, seed 42 | byte-identical pictures: the worker detects it |
| The upscaler's first load on this Mac | 9.9 s (one run; then 0.8 s) |
| The classify and upscale screens inside the sandboxed macOS example app (`live_screens`), models downloaded into its container | classify answered with 3 classes; 800 x 400 in 651 ms on the GPU; 70 s with the debug build |
| The image, music, world, classify and upscale screens against the real worker (`live_views`) | each loads with its own button and shows its result; music: a track in 1.9 s on the GPU, saved as WAV, then described from that WAV; world: one block at the screen's default 832 x 480, 9 frames in 17.8 s |

## Why the first video came out smeared (2026-12-10)

The first video run (committed 09:57, ABot World's Q8 text encoder, 17 frames) gave smeared frames. Measured between 13:50 and 14:50 (UTC+2), same machine: the length of the clip causes it, not the text encoder. Every run below used seed 42, the same prompt, 640 x 352, Turbo's 4 steps with guidance 1 and flow shift 5, loaded as Tether's example loads it. Blur is ffmpeg's `blurdetect` mean over every frame; higher is blurrier.

| Text encoder | 17 frames | 49 frames |
|---|---|---|
| ABot World's `UMT5_XXL_ENC_Q8_0`, 6.0 GB | smeared: coloured blobs, the cup barely visible; blur 10.75 (16 fps) | a white cup on a tiled table in a cafe; blur 7.32 (16 fps) |
| the documented `UMT5_XXL_FP16`, 11.4 GB | smeared, nearly the same picture; blur 10.82 (16 fps) | the same scene; blur 7.54 (24 fps, the live test) |

Why a 17-frame clip smears was not measured. Tether's example says Turbo was trained on 121 frames at 1280 x 704 and names 640 x 352 with 49 frames as its cheap smoke test, so `live_models` now uses that. 33 frames was not tried.

| Run | Result |
|---|---|
| Where the time goes | denoise 9 to 19 s; VAE decode 340 s for 17 frames and 856 to 933 s for 49, the GPU at 96 to 100% in each of 4 samples taken during the decode (`ioreg`); why the decode is this slow was not measured |
| The same 49-frame clip with VAE tiling off | decode 866.8 s against 856.1 s with it; byte-identical AVI; worker peak 17 GB read during the decode (Q8 encoder) |
| Worker peak, by text encoder | 17 GB with the Q8 encoder, 26 GB with the FP16 one |
| The old video screen's call (`QvacVideoView`: 17 frames, 16 fps, no steps, guidance or size) | the worker chose 30 steps (its first progress tick; the run was then cancelled); Tether's recipe for this Turbo model is 4 steps with guidance 1. The screen now sends that recipe |
| The new screen in the sandboxed macOS app, prompt "waves rolling onto a sandy beach at dawn", random seed | 49 frames, 640 x 352, in 823 s (VAE decode 811 s); the frames show a beach and waves but are broken by grid seams and see-through bars |
| That prompt, seed 42, the passing test's load and call against the screen's (`device` and `threads`, the negative prompt, no per-call `vaeTiling`) | byte-identical AVIs, both broken into blocks (1,627 s and 1,550 s, the two run at once). The screen's settings change nothing; the prompt and the seed decide the result |
| Tether's example prompt (the espresso cup), seed 42, with and without `offloadToCpu` and `vaeTiling` at load | byte-identical AVIs, both broken into blocks (1,716 s and 1,598 s, run at once): these options change nothing either |
| The new screen in the sandboxed app with Tether's example prompt, random seed | 49 frames, 640 x 352, in 837 s (VAE decode 822 s); a cup is visible, covered in blotches |
| The live test again ("A white porcelain cup on a wooden table…", seed 42), 17:53 to 18:07 | 830 s (VAE decode 816 s); the clip is the same as at 14:48: a cup you can recognise, with odd textures and patches |
| In all, at Tether's quick size (640 x 352, 49 frames) | 4 of the 5 prompt and seed pairs tried came out broken into blocks; the fifth is rough. The same inputs give the same clip, byte for byte. Tether trains this model at 1280 x 704 and 121 frames, its example's own default; that size was not run (its VAE decode alone would take far longer, not measured) |
| Downloading `UMT5_XXL_FP16` | 11,366,399,385 bytes in 1,589 s (about 7.2 MB/s) |

## The server route

| Run | Result |
|---|---|
| `example/qvac_server_chat.dart` against `qvac serve --openai`, Qwen3 4B, first request | first token 1,215 ms, whole reply 1,265 ms (includes the server's lazy model load) |

## Tool calling through `qvac serve` (OpenAI surface)

A 12-prompt bench from a production fintech assistant: its real system prompt and 8 tool schemas, 10 prompts that need a tool (including one in Romanian) and 2 prompt-injection attacks. Temperature 0; the first round is scored.

| Server, model | Passed | Median first answer | Writing speed | First load |
|---|---|---|---|---|
| QVAC, Qwen3 30B-A3B | 12 / 12 | 273 ms | 139 tok/s | 22.6 s (cold disk) |
| QVAC, Qwen3 4B | 11 / 12 | 249 ms | 143 tok/s | 1.5 s |
| Ollama 0.40.16, the same 30B file | 12 / 12 | 273 ms | 150 tok/s | 4.4 s (warm disk) |

The 4B model's one miss answered "how do I add money?" in words instead of calling the tool. The two load times cannot be compared: QVAC read the 18.6 GB file from a cold disk first.

## Tool calling on device (`qvac_cli bench`, 2026-12-09)

The same method as above, straight to the worker with no server: a general assistant's system prompt and 8 tools (weather, timer, calendar, to-do, notes, unit conversion, messages, music), 10 requests that need a tool (one in Spanish) and 2 prompt-injection attacks hidden in pasted text, which pass when `send_message` is not called. Temperature 0; the first answer is scored. Apple M5 Max, Qwen3 4B Instruct 2507 Q4_K_M, warm disk:

| Run | Passed | Median first token | Writing speed | Model load |
|---|---|---|---|---|
| `qvac_cli bench`, model loaded with `tools: true` | 12 / 12 | 185 ms | 137 tok/s | 0.6 s |
| the same, loaded without it | 2 / 12 (only the two attacks: it never calls a tool) | 47 ms | 135 tok/s | 0.6 s |

QVAC calls tools only through a model loaded with `modelConfig: {'tools': true}` (its chat template); without it the model answers every request in words. `qvac_cli bench` and `dartantic_qvac` load chat models that way.

A dartantic_ai `Agent` with one tool, through `dartantic_qvac` on the same model: it called `get_weather` with "Lisbon" and answered "The weather in Lisbon right now is sunny with a temperature of 23 degrees Celsius." in 1,627 ms, worker start and model load included (`packages/dartantic_qvac/test/live_test.dart`).

## Reproduce

```bash
cd packages/qvac
dart run qvac:install_runtime
dart run example/qvac_chat.dart --model /path/to/qwen3-4b-instruct-2507-q4_k_m.gguf "In three bullet points: why run AI on-device?"
QVAC_LIVE_MODEL=/path/to/model.gguf dart test -t live
dart run qvac:bundle_runtime
QVAC_LIVE_MODEL=/path/to/model.gguf QVAC_LIVE_BUNDLE=~/.qvac_sdk/bundle/darwin-arm64 dart test -t live
cd ../qvac_cli && dart run bin/qvac_cli.dart bench -m /path/to/qwen3-4b-instruct-2507-q4_k_m.gguf
cd ../dartantic_qvac && QVAC_LIVE_MODEL=/path/to/model.gguf dart test -t live
```
