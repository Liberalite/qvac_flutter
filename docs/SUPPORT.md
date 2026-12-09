# Device support

Where QVAC runs on the device, where it cannot, and how sure each answer is. `QvacSupport.check` encodes this table (`packages/qvac/lib/src/support.dart`); `connectQvac` and `startOnDevice` follow it: they start the worker only where it says on device, and everywhere else throw `QvacNotSupportedException` with the plain reason. Nothing switches to a QVAC server by itself (owner decision, 2026-12-09: QVAC's promise is that no data leaves the device). A server is a separate route an app opts into with `connectQvacServer`; prompts then leave the device. It is the web's only route.

Checked 2026-12-09 with QVAC SDK 0.26.0 (`@qvac/fabric` 0.36.1) and Bare 1.40.0, on an Apple M5 Max with macOS 26.7.3.

## How to read it

| Mark | Meaning | What `connectQvac` does |
|---|---|---|
| **measured** | qvac_flutter ran QVAC there and measured it | starts the worker on the device |
| **QVAC docs** | QVAC's own docs list it; qvac_flutter has not run there | starts the worker on the device |
| **untested** | neither: it may work | throws `QvacNotSupportedException`, unless the app passes `allowUntested: true` |
| **not supported** | below QVAC's minimum, no engine build exists, or qvac_flutter cannot start the worker there yet | throws `QvacNotSupportedException` with the reason |

The app itself keeps Flutter's minimums: Android 7 (API 24), iOS 15, macOS 12. Every device Flutter runs on installs the app; where QVAC cannot run, the app shows the reason and keeps working for everything else.

## The matrix

| OS | Version | CPU | On device | Source |
|---|---|---|---|---|
| macOS | 26 | Apple silicon (arm64) | **on device** | measured: 140 to 147 tok/s with Qwen3 4B ([BENCHMARKS](BENCHMARKS.md)) |
| macOS | 14 to 25 | Apple silicon | **on device** | QVAC docs (macOS 14+, Apple silicon) |
| macOS | 13 | Apple silicon | untested | measured: every QVAC binary is linked for macOS 13.0; QVAC docs say 14 |
| macOS | 12 | any | not supported | measured: the binaries need macOS 13.0 (`vtool -show-build`: `minos 13.0`) |
| macOS | 26 | x64 app under Rosetta 2 on Apple silicon | **on device** | measured: see [Intel Macs](#intel-macs) |
| macOS | 13 to 25 | x64 app under Rosetta 2 | untested | the Rosetta run was on macOS 26 only |
| macOS | 13+ | Intel Mac (x64) | untested | QVAC docs list Apple silicon only; the Intel build was never run on Intel hardware |
| Windows | 10, 11 | x64 | **on device** | QVAC docs (Windows 10+, x64; Vulkan, CUDA); measured: the worker starts and answers on Windows 10.0.26100 x64, also inside the example app ([CI](#ci)); no model run yet |
| Windows | 11 | ARM (x64 app under emulation) | untested | no ARM build; only the x64 build under Windows' x64 emulation, never run |
| Windows | 11 | ARM (arm64 app) | not supported | measured: npm has no `@qvac/fabric-win32-arm64` (404) |
| Linux | Ubuntu 22.04+ | x64, arm64 | **on device** | QVAC docs (Ubuntu 22+; Vulkan, CUDA, ROCm); measured: the worker starts and answers on Ubuntu 26.04 x64 (also inside the example app) and Ubuntu 24.04 arm64 ([CI](#ci)); no model run yet |
| Linux | Ubuntu 20.04 | x64, arm64 | not supported | QVAC docs minimum is Ubuntu 22 |
| Linux | other distributions | x64, arm64 | untested | QVAC documents Ubuntu only |
| Linux | any | 32-bit ARM, others | not supported | measured: `@qvac/fabric` 0.36.1 ships linux-x64 and linux-arm64 only |
| Android | 10+ (API 29+) | arm64, real phone, 4 GB or more | **on device** | QVAC docs (Android 10+, arm64, physical devices); the worker runs in the app on Bare Kit ([Android](#android)); not yet run on a phone |
| Android | 7 to 9 (API 24 to 28) | any | not supported | QVAC docs: Android 10+; the app installs and runs, the plugin refuses the worker |
| Android | any | 32-bit ARM, or x86_64 | not supported | QVAC's add-ons are arm64-v8a only (read from the archive) |
| Android | any | an emulator | not supported | QVAC docs: physical devices only |
| Android | 10+, arm64, under 4 GB | real phone | untested | QVAC recommends 4 GB |
| iOS, iPadOS | 17+ | arm64, real device, 4 GB or more | **on device** | QVAC docs (iOS 17+, arm64, Metal); the worker runs in the app on Bare Kit ([iOS](#ios)); run on the simulator, not yet on an iPhone |
| iOS, iPadOS | 15, 16 | arm64 | not supported | QVAC docs: iOS 17+; the app installs and runs, the plugin refuses the worker |
| iOS | 17+ | the iOS Simulator | untested | QVAC's platform table lists simulators, its Expo guide says physical devices only; measured: the worker starts and answers there when the app opts in |
| iOS | 17+, real device, under 4 GB | arm64 | untested | QVAC recommends 4 GB |
| Web | any browser | any | not supported | a browser has no Bare runtime |

Memory: QVAC's docs say 2 GB minimum, 4 GB recommended. Memory is counted in GB as devices are sold (10⁹ bytes, rounded), because a "4 GB" phone reports less than 4 GiB to apps (an iPhone 11 about 3.98 billion bytes). Below 4 GB a device the table calls on-device becomes untested; below 2 GB it is not supported. Before a registry model loads, `QvacSupport.checkFit` asks the worker whether it fits; the controllers refuse a model that does not, with the worker's reason, before downloading anything.

## CI

Every pull request installs the pinned runtime on four desktop hosts, makes the runtime folder from it, and starts the worker from each: heartbeat, system resources, capabilities, then `close()`. No model is downloaded or loaded, so these numbers say nothing about speed. On Linux and Windows the example app also starts the worker from the folder it carries (`data/qvac`), with no other runtime where it looks. Measured on 2026-12-09, [run 48274614630](https://github.com/Liberalite/qvac_flutter/actions/runs/48274614630):

| Host | Runner image | CPU, memory | Runtime folder | Worker start: installed, folder | In the example app |
|---|---|---|---|---|---|
| linux-x64 | ubuntu-26.04 | Intel Xeon Platinum 8573C, 17 GB | 38 add-ons, 774.8 MB, made in 14.0 s | 1152 ms, 599 ms | 615 ms |
| linux-arm64 | ubuntu-24.04-arm | arm64 (no name reported), 17 GB | 37 add-ons, 489.1 MB, 2.8 s | 1382 ms, 536 ms | not run |
| win32-x64 | windows-2025-vs2026 (10.0.26100) | AMD EPYC 9V45, not read | 37 add-ons, 630.8 MB, 10.7 s | 1502 ms, 783 ms | 1300 ms |
| darwin-arm64 | macos-26-arm64 (26.7.2) | Apple M1 (Virtual), 8 GB | 37 add-ons, 211.9 MB, 3.6 s | 1883 ms, 854 ms | not run in CI; 409 ms on the M5 Max |

Every worker exited with code 0. The runners have no real GPU: the worker reports an unnamed device on Linux and "Microsoft Basic Render Driver" on Windows, with Vulkan present on both.

## Intel Macs

QVAC's docs list Apple silicon only, yet SDK 0.26.0 depends on `@qvac/fabric` 0.36.1, whose optional dependencies include `@qvac/fabric-darwin-x64` (npm also has 0.37.0 and 0.38.0 of it). Measured on 2026-12-09 on the M5 Max:

| Step | Result |
|---|---|
| `npm install --cpu x64 --os darwin` of the pinned runtime | 226 packages in 31 s; Bare 1.40.0 x86_64, `@qvac/fabric-darwin-x64` 0.36.1; 55 of 56 x64 add-ons linked for macOS 13.0, one for 12.0 |
| The x64 Bare process | translated by Rosetta 2 (`ps` flags show `P_TRANSLATED`) |
| Worker start, first run | 14.6 s (Rosetta translates the binaries once) |
| Load Qwen3 4B Q4 (2.5 GB) | 5.6 s |
| Chat, 102 tokens | 124.9 tok/s, first token 530 ms, `backendDevice: gpu` (Metal works under Rosetta 2) |
| Same prompt, native arm64, for comparison | 140 to 147 tok/s, first token 39 to 42 ms (BENCHMARKS, 2026-12-08) |

So an x64-only macOS app on Apple silicon can run QVAC on the GPU. A real Intel Mac is a different machine: Intel or AMD graphics, no Apple GPU. It stays untested until someone runs it there.

Reproduce:

```bash
mkdir -p ~/.qvac_flutter/runtime-darwin-x64 && cd ~/.qvac_flutter/runtime-darwin-x64
echo '{"private":true}' > package.json
npm install --cpu x64 --os darwin --save-exact --ignore-scripts @qvac/sdk@0.26.0 bare-runtime@1.40.0 bare-tcp@2.6.1 bare-env@3.0.1
chmod +x node_modules/bare-runtime-darwin-x64/bin/bare
```

```bash
cd packages/qvac && QVAC_SDK_DIR=~/.qvac_flutter/runtime-darwin-x64/node_modules/@qvac/sdk QVAC_BARE_PATH=~/.qvac_flutter/runtime-darwin-x64/node_modules/bare-runtime-darwin-x64/bin/bare dart run example/qvac_chat.dart --model /path/to/qwen3-4b-instruct-2507-q4_k_m.gguf "In three bullet points: why run AI on-device?"
```

## Android

The app keeps Flutter's minimum, Android 7 (API 24), so every phone installs it. The QVAC worker starts only where all of these hold, checked twice: by `QvacSupport` in Dart, then by the plugin in Kotlin from `Build` before any QVAC or Bare Kit class loads:

| Check | Fails on | What `connectQvac` does |
|---|---|---|
| API 29 (Android 10) or later | Android 7 to 9 | not supported (the reason) |
| a 64-bit ARM process (`Process.is64Bit()`, `arm64-v8a` in `SUPPORTED_64_BIT_ABIS`) | 32-bit phones, x86_64 | not supported (the reason) |
| a physical phone (`Build.HARDWARE` not goldfish, ranchu or vbox86; fingerprint not `generic`) | emulators | not supported (the reason) |
| no earlier worker in this process died before its cleanup | a crash in the same app session | the worker's error (`WORKER_UNCLEAN`) until the app restarts |

What an app carries (measured 2026-12-09 from `flutter build apk --release --target-platform android-arm64` of the example):

| Profile (`qvacAndroidProfile`) | Capabilities | APK |
|---|---|---|
| `llm` (the default) | chat, embeddings | 190.6 MB, 45 libraries |
| `aio` (the example) | all 17 | 334.6 MB, 57 libraries |

A multi-ABI build (`flutter build apk --release`) of the `aio` example is 368.2 MB: `arm64-v8a` with QVAC, and `armeabi-v7a` and `x86_64` with only Flutter's own two libraries, so those phones install the app, and `connectQvac` says QVAC cannot run there.

Set up an app once:

```bash
cd packages/qvac && dart run qvac:install_android_runtime llm
```

then in its `android/app/build.gradle.kts`, inside `android { }`, drop Bare Kit's builds that cannot run QVAC (75.2 MB):

```kotlin
packaging { jniLibs { excludes += setOf("lib/armeabi-v7a/libbare-kit.so", "lib/x86/libbare-kit.so", "lib/x86_64/libbare-kit.so") } }
```

## iOS

The app keeps Flutter's minimum, iOS 15, so every iPhone Flutter supports installs it. The QVAC worker starts only where all of these hold. `QvacSupport` checks them in Dart; the plugin checks the version and the simulator again in Swift before Bare Kit starts:

| Check | Fails on | What `connectQvac` does |
|---|---|---|
| iOS 17 or later | iOS 15 and 16 | not supported (the reason) |
| a real device: `hw.machine` names an iPhone, iPad or iPod (a simulator gives the Mac's `arm64` or `x86_64`) | the iOS Simulator | untested: starts only with `allowUntested: true` |
| about 4 GB of memory (`hw.memsize`) | iPhones sold with 3 GB or less | untested under 4 GB, not supported under 2 GB |
| no earlier worker in this process died before its cleanup | a crash in the same app session | the worker's error (`WORKER_UNCLEAN`) until the app restarts |

What an app carries (measured 2026-12-09 from `flutter build ios --release` of the example, signed for a device):

| Profile (`install_ios_runtime`) | Capabilities | App |
|---|---|---|
| `llm` (the default) | chat, embeddings | 60.6 MB: 27 add-ons |
| `aio` (the example) | all 17 | 164.9 MB: 37 add-ons, Bare Kit 1.7 MB, worker bundle 9.2 MB |

Set up a Mac once (needs Node.js; Xcode fetches Bare Kit on the first build):

```bash
cd packages/qvac && dart run qvac:install_ios_runtime llm
```

That writes the `QvacWorker` Swift package to `~/.qvac_flutter/ios/0.26.0`, where the plugin's `Package.swift` finds it; `QVAC_IOS_WORKER` points at another one. One profile per folder: run it again with `aio` to switch, then `flutter clean`. The plugin needs Flutter's Swift Package Manager support (on by default); there is no CocoaPods spec, because Bare Kit ships as a Swift package. An app built without the runtime still builds and runs, and `connectQvac` says the runtime is missing (`RUNTIME_NOT_FOUND`).

Models live in `Library/Application Support/qvac/.qvac`, kept across launches and excluded from iCloud and computer backups. The worker is suspended when the app is hidden (30 s linger) and resumed when shown.

## Windows on ARM

npm has `bare-runtime-win32-arm64` (Bare itself runs there) but no `@qvac/fabric-win32-arm64`: QVAC's engine has no Windows ARM build. An x64 build of a Flutter app runs on Windows 11 on ARM under Microsoft's x64 emulation, and could then load the x64 engine. That path was not run. `detectQvacDevice` reads the machine's CPU from `PROCESSOR_IDENTIFIER` to tell an emulated x64 process from a real x64 PC; that reading was not checked on ARM hardware either.

## How the device is read

`detectQvacDevice()` (`packages/qvac/lib/src/io/device.dart`), read once per process:

| Field | Source | Checked |
|---|---|---|
| CPU of this process | `Abi.current()` from `dart:ffi` | macOS arm64 |
| macOS version, memory, machine CPU | `Platform.operatingSystemVersion`; `sysctl hw.memsize`, `hw.optional.arm64` | macOS 26 arm64; an x86_64 process under Rosetta reads `hw.optional.arm64 = 1` |
| Linux distribution, version, memory | `/etc/os-release`, `/proc/meminfo` | Ubuntu 26.04 x64 and 24.04 arm64 (CI): read as ubuntu 26.04 and 24.04, 17 GB |
| Android API level, emulator, memory | `getprop ro.build.version.sdk`, `ro.kernel.qemu`, `ro.hardware`; `/proc/meminfo` | not run; the plugin checks again from `Build` before it starts a worker |
| Windows version, machine CPU | `Platform.operatingSystemVersion`, `PROCESSOR_IDENTIFIER` | Windows 10.0.26100 x64 (CI): read as windows 10.0.26100, x64; memory is not read on Windows |
| iOS version, memory, simulator | `Platform.operatingSystemVersion`; `sysctlbyname` through `dart:ffi` for `hw.memsize` and `hw.machine` (an app cannot start `sysctl`) | iOS 27.1 simulator: read as a simulator with the Mac's 137 GB; no `SIMULATOR_*` variable reaches the app, so that check alone missed it |

A probe that fails leaves its field unknown. An unknown macOS version or Linux distribution is untested; on Windows an unknown version is still 10 or later, since Flutter runs on nothing older.
