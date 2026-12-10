# Adversarial audit: prove qvac_sdk works, or find where it does not

This is a script for an independent auditor: another AI agent (for example a Gemini model) or a person who did not build this repo. The job is to **try to break every claim** the README, `docs/COVERAGE.md`, `docs/SUPPORT.md` and `docs/BENCHMARKS.md` make, and to say whether the eight packages are ready for pub.dev.

## Rules for the auditor

1. **Trust nothing written here or in the docs.** Every verdict needs a command you ran and its real output.
2. **Each check ends in one of three verdicts:** PASS (output shown), FAIL (output shown, with a way to reproduce it) or UNVERIFIED (say what blocked you). A check that timed out or was cut short is UNVERIFIED, never PASS.
3. **Work on a fresh clone,** never the author's folder.
4. **Do not publish to pub.dev, push, merge, or open pull requests.** Report only.
5. **Do not download any model** except the approved set in step 6, unless the owner OKs it first, with the file name, source and size.
6. **Look hardest where a PASS would be easiest to fake:** counts, "all", "100%", "on device", "no network", "plain errors".

## The claims under test

| # | Claim | Where it is made |
|---|---|---|
| C1 | The Dart wire codec is byte-identical to Holepunch's JS `compact-encoding` 3.7.1 and `bare-rpc` 2.2.0 | `packages/qvac/test/wire_test.dart` |
| C2 | All 54 methods of the QVAC 0.26.0 worker contract have a typed Dart function, and a test fails if one goes missing | `docs/COVERAGE.md`, `coverage_test.dart` |
| C3 | The generated code matches the contract snapshot exactly | `packages/qvac/tool/generate.dart` |
| C4 | Desktop apps carry their own QVAC runtime and start the worker on macOS, Windows and Linux with nothing installed | README, CI jobs `runtime` and `app` |
| C5 | Inference is on-device only: no network traffic while a model answers, and no automatic fallback to a server | README, `docs/SUPPORT.md` |
| C6 | Every error a person sees is a plain sentence, with codes kept in `.code` | `plain_errors_test.dart` |
| C7 | The loopback bridge between Dart and the worker accepts only its own worker | `docs/ARCHITECTURE.md`, section 3 |
| C8 | The live tests pass against the real worker | `docs/COVERAGE.md`, `docs/BENCHMARKS.md` |
| C9 | The Flutter apps build and run: macOS (sandboxed), Android arm64, iOS device, web | README, `docs/ROADMAP.md` |
| C10 | All eight packages are ready for pub.dev | `docs/ROADMAP.md`, phase 5 |

## Step by step

### 0. Set up and record the starting point

1. **Machine:** an Apple Silicon Mac covers every check. A Linux x64 or Windows x64 machine is needed only for the desktop rows of C4.
2. **Tools:** Flutter 3.47.9 (pinned in CI; newer Flutter needs a different `test` version), Node.js 22.21+ with npm, Xcode for the iOS build, and the Android SDK and NDK for the APK.
3. Clone and record the commit:
   ```bash
   git clone https://github.com/Liberalite/qvac_sdk.git && cd qvac_sdk && git rev-parse HEAD && flutter --version && dart --version && node --version
   ```
4. Resolve the workspace:
   ```bash
   flutter pub get
   ```

### 1. Static gates (C3, C10)

```bash
dart format --output=none --set-exit-if-changed packages
dart analyze packages/qvac packages/qvac_cli packages/dartantic_qvac
flutter analyze packages
(cd packages/qvac && dart run tool/generate.dart && git diff --exit-code lib/src/generated)
```
- **PASS:** zero issues, and no diff after regenerating.
- **Attack:** change one method name in a copy of `contract/0.26.0/manifest.json`, regenerate, and confirm `coverage_test.dart` fails. A test that cannot fail proves nothing.

### 2. Unit tests in every package (C2, C6)

Run the tests in all nine suites and record each count:
```bash
for p in qvac qvac_cli dartantic_qvac; do (cd packages/$p && dart test -x live); done
for p in qvac_sdk qvac_sdk_platform_interface qvac_sdk_android qvac_sdk_ios qvac_sdk_desktop qvac_sdk/example; do (cd packages/$p && flutter test); done
```
- **PASS:** every suite passes, and the counts match what the docs say. Report any difference.
- **Attack C2:**
  - Count the methods in `contract/0.26.0/manifest.json` (expect 54), the rows in `docs/COVERAGE.md`, and the public functions those rows name.
  - Open three rows at random and confirm the function really sends that method's `type`, and parses the result into the type the row says.
- **Attack C6:** grep every user-facing message in `packages/*/lib` for codes, stack traces or `toString()` leaks, and trigger these by hand to read the real message:
  - a missing model file
  - the wrong model type
  - no runtime installed

### 3. Wire compatibility and robustness (C1)

1. Install Holepunch's libraries fresh:
   ```bash
   mkdir /tmp/qv && cd /tmp/qv && npm i compact-encoding@3.7.1 bare-rpc@2.2.0
   ```
2. Regenerate the vectors and compare them byte for byte with the constants in `wire_test.dart`:
   ```bash
   NODE_PATH=/tmp/qv/node_modules node <repo>/tool/golden_vectors.mjs
   ```
3. **Attack:** write a fuzz test that feeds 10,000 random byte strings, truncated frames, oversized lengths and wrong flags into `RpcClient.receive`.
   - **PASS:** the session fails closed with an `RpcException`. It never hangs, never throws an unhandled error, and never grows memory without bound.

### 4. Desktop runtime and worker lifecycle (C4)

1. Install and build the runtime folder:
   ```bash
   cd packages/qvac && dart run qvac:install_runtime && dart run qvac:bundle_runtime /tmp/qvac-runtime
   ```
2. **Inspect the folder:**
   - It holds Bare, `bridge.bundle`, and the worker with its add-ons.
   - It has no `node_modules` with JavaScript sources.
   - Every native file is for this machine's architecture (`file` / `lipo -info`).
3. **Start the worker from the folder** with nothing else installed: move `~/.qvac_sdk` aside first, then run the live bundle test:
   ```bash
   QVAC_LIVE_BUNDLE=/tmp/qvac-runtime dart test -t live
   ```
   Record the start time.
4. **On Linux and Windows,** repeat steps 1 to 3, or read the latest green CI run's `runtime` and `app` job logs.
   - **PASS:** a heartbeat answered on each.
   - **UNVERIFIED:** any CI job you didn't read.

### 5. Bridge security and process hygiene (C7)

While a worker runs:
1. **Listener:**
   ```bash
   lsof -nP -iTCP -sTCP:LISTEN | grep -i dart
   ```
   **PASS:** the bridge port listens on `127.0.0.1` only, and only until the worker has connected.
2. **Impostor:** start a host and, before the worker connects, connect to the port yourself with a wrong 32-byte token.
   **PASS:** your connection is dropped and the real worker still connects.
3. **Token secrecy:**
   ```bash
   ps -Ao pid,command | grep bridge
   ```
   **PASS:** the token is not in the command line.
4. **Host dies:** run `kill -9` on the Dart host process.
   **PASS:** the Bare worker exits by itself within 10 s. FAIL if it lives on.
5. **Clean-up:** after `close()`, the temporary bridge folder is gone.

### 6. Live tests against the real worker (C5, C8)

1. **Local model:** any chat GGUF already on disk, for example Qwen3 4B:
   ```bash
   cd packages/qvac && QVAC_LIVE_MODEL=/path/to/model.gguf dart test -t live
   ```
2. **The approved download set,** about 1.6 GB, which the owner OK'd on 2026-12-09:
   - `LLAMA_3_2_1B_INST_Q4_0` (773 MB)
   - the desktop set named in the test files: speech, OCR, translation, embeddings, registry chat (about 760 MB)
   - `TTS_MULTILINGUAL_SUPERTONIC3_Q4_0` (85 MB)
   ```bash
   QVAC_LIVE_DOWNLOAD=1 QVAC_LIVE_MODEL=/path/to/model.gguf dart test -t live
   ```
   **PASS:** the pass count matches `docs/COVERAGE.md`, and no test skipped silently.
3. **Attack C5, no network:** turn off Wi-Fi and Ethernet after the models are on disk, then rerun the local chat and transcription tests.
   **PASS:** they still pass.
4. **Attack C5, outbound traffic:** while a chat answers, watch connections with `nettop -m route` or `lsof -i`.
   **PASS:** loopback only.
5. **Attack C5, no silent fallback:** read `connectQvac` and every caller of `QvacServerClient`.
   **PASS:** no code path builds a server client unless the app passed one explicitly. Then fake an unsupported device in a test.
   **PASS:** `QvacNotSupportedException` with a plain reason, and no network call.
6. **Cancel and crash:**
   - Cancel a completion after 5 deltas; the same worker must still answer.
   - Kill the Bare process mid-answer; the app must get a plain error, never a hang.

### 7. Flutter apps (C9)

1. **Build:**
   ```bash
   cd packages/qvac_sdk/example
   flutter build macos --release
   flutter build apk --release --target-platform android-arm64
   flutter build web
   flutter build ios --release
   ```
   Record each size.
2. **macOS sandbox:**
   ```bash
   codesign -d --entitlements - build/macos/Build/Products/Release/*.app
   ```
   **PASS:** `com.apple.security.app-sandbox` is true. Also run `codesign --verify --deep --strict` on the app.
3. **Android:**
   ```bash
   unzip -l build/app/outputs/flutter-apk/app-release.apk | grep '\.so$'
   ```
   **PASS:** QVAC's libraries are present for arm64-v8a only; Flutter's own may cover more.
4. **Run the macOS app and use it,** not just build it:
   - Chat with a local model.
   - Open a model through the file picker with the sandbox on, quit, relaunch, and reopen the same model.
   - Try each of the 15 screens; for features whose model isn't on disk, the screen must say so plainly.
5. **Phones:**
   - **iPhone (iOS 17+, Developer Mode on):**
     ```bash
     flutter test integration_test -d <iphone>
     ```
   - **Android 10+ arm64 phone:** run the same on it.
   - Without the hardware, mark these UNVERIFIED. The Simulator and emulators don't count as phones here.

### 8. Package readiness for pub.dev (C10)

For each of the eight packages, in publishing order (`qvac`, `qvac_sdk_platform_interface`, `qvac_sdk_android`, `qvac_sdk_ios`, `qvac_sdk_desktop`, `qvac_sdk`, `qvac_cli`, `dartantic_qvac`):
1. **Dry run:** `dart pub publish --dry-run`. **PASS:** 0 warnings. Run it only if the owner allows it on this machine.
2. **pana score:**
   ```bash
   dart pub global activate pana && pana --no-warning packages/<name>
   ```
   Record the score and every lost point. Lost points that come only from not being on pub.dev or GitHub `main` yet must be named as such, not waved through.
3. **pubspec:**
   - version 0.1.0
   - caret ranges on every dependency
   - `repository: https://github.com/Liberalite/qvac_sdk`
   - no `publish_to: none`
   - platforms declared
   - a description that says "unofficial"
4. **Docs:** `README.md` with a working example, a `CHANGELOG.md` entry, and `LICENSE` (Apache-2.0).
   - Extract each README's Dart code blocks and run `dart analyze` on them.
   - `dart doc` reports 0 warnings.
5. **Brand:** no Tether logo or artwork anywhere; every README says it is unofficial and not endorsed by Tether; `NOTICE` credits Tether's QVAC and Holepunch.

### 9. Secrets, privacy and CI

1. **Secrets:** scan the full history:
   ```bash
   gitleaks detect --source . --log-opts="--all"
   ```
   **PASS:** no secrets. Also grep for personal paths and emails.
2. **CI:**
   - The latest run on `main` is green in all its jobs.
   - The workflow downloads no models.
   - Note which actions are pinned by tag rather than by commit SHA; that's a hardening suggestion, not a fail.
3. **Docs truth:** take ten numbers from `README.md`, `docs/BENCHMARKS.md` and `docs/SUPPORT.md` and re-measure each, or mark it UNVERIFIED with the reason.

### 10. Features with large models (needs the owner's OK to download)

Their live tests are in `packages/qvac/test/live_models_test.dart`. They download only with `QVAC_LIVE_DOWNLOAD=1`, and a set of 1 GB or more only with `QVAC_LIVE_DOWNLOAD_LARGE=1` too:

| Feature | Model | Size |
|---|---|---|
| Image classification | `MOBILENETV3_3CLASS_V3_FP16` | 3.1 MB |
| Upscaling | `REALESRGAN_X4PLUS_ANIME_6B` | 17.9 MB |
| Brain-signal transcription | `BCI_WINDOWED` | 87.8 MB, plus a neural-signal recording |
| Decisions | `LAYA_MULTILINGUAL_322M_Q8_0` | 348.4 MB |
| Image generation | `SD_V2_1_1B_Q4_0` | 2,185.5 MB |
| Music and audio (3 methods) | the ACE-Step set | 3,277 MB |
| World scenes (2 methods) | the ABot World set | 13,353.8 MB |
| Video | the Wan 2.2 TI2V 5B set | 16,340.5 MB; the test takes about 16 minutes on an M5 Max |
| Reranking, stereo depth | none in QVAC 0.26.0's model list | needs a local model |
| Peer discovery | network, not a model | needs a second device |

With the owner's OK, run them and report each like C8:
```bash
cd packages/qvac && QVAC_LIVE_DOWNLOAD=1 QVAC_LIVE_DOWNLOAD_LARGE=1 dart test -t live test/live_models_test.dart -r expanded
```

## The report

Return one table and one list:

| # | Check | Command | Output (excerpt) | Verdict |
|---|---|---|---|---|

Then, for every FAIL:
- the exact steps to reproduce it
- its severity: **blocker** (wrong results, data leaving the device, a crash, unsafe), **major** (a claim in the docs is false) or **minor**
- the smallest fix you would suggest

End with a single verdict on C10: **ready to publish**, or **not ready**, with the list of blockers.
