# qvac_sdk example

A chat app for macOS, Windows, Linux, web, Android and iOS.

```bash
flutter run -d macos
# scripted demo: load a model and send a first message at start
flutter run -d macos --dart-define=QVAC_MODEL=/path/to/model.gguf --dart-define=QVAC_PROMPT="Why run AI on-device?"
```

**On this device** (desktop) needs the QVAC runtime: `cd ../../qvac && dart run qvac:install_runtime`, then `dart run qvac:bundle_runtime`, which the app build copies in (macOS: `Contents/Resources/qvac`; Windows and Linux: `data/qvac` beside the executable; `QVAC_BUNDLE_DIR` points at another folder).
**QVAC server** works everywhere: start one with `qvac serve --openai` and enter its URL and a model alias.

**On an iPhone** (iOS 17+): `cd ../../qvac && dart run qvac:install_ios_runtime aio` once, then `flutter run --release -d <iPhone>`. The chat field takes a registry source as well as a file, so the scripted demo can load a model straight from QVAC's registry (it downloads on the phone):

```bash
flutter run --release -d <iPhone> --dart-define=QVAC_MODEL=registry://hf/unsloth/Llama-3.2-1B-Instruct-GGUF/blob/b69aef112e9f895e6f98d7ae0949f72ff09aa401/Llama-3.2-1B-Instruct-Q4_0.gguf --dart-define=QVAC_PROMPT="Why run AI on-device?"
```

`flutter test integration_test -d <device>` starts the real worker in the app, sends a heartbeat and stops it, with no model.

The screenshots in the repository's README come from the app itself: on macOS, `flutter test integration_test/on_device_test.dart -d macos --dart-define=QVAC_SHOWCASE=1 --plain-name showcase` opens each screen, loads its model, presses its button and saves a PNG of the result to the app's `tmp/showcase` folder. [`integration_test/showcase.dart`](integration_test/showcase.dart) lists the models and files it uses.

The macOS target is sandboxed and carries its own runtime: the build phase `macos/embed_qvac_runtime.sh` copies `~/.qvac_sdk/bundle/darwin-arm64` (or `QVAC_BUNDLE_DIR`) into `Contents/Resources/qvac` and signs it with the app's identity; Bare inherits the sandbox (`macos/Runner/Bare.entitlements`). Put model files inside the app's container, `~/Library/Containers/io.github.liberalite.qvacSdkExample/Data/`, or load them from the QVAC registry.
