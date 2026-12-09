# qvac_flutter example

A chat app for macOS, Windows, Linux, web, Android and iOS.

```bash
flutter run -d macos
# scripted demo: load a model and send a first message at start
flutter run -d macos --dart-define=QVAC_MODEL=/path/to/model.gguf --dart-define=QVAC_PROMPT="Why run AI on-device?"
```

**On this device** (desktop) needs the QVAC runtime: `cd ../../qvac && dart run qvac:install_runtime`, then, for macOS, `dart run qvac:bundle_runtime`.
**QVAC server** works everywhere: start one with `qvac serve --openai` and enter its URL and a model alias.

The macOS target is sandboxed and carries its own runtime: the build phase `macos/embed_qvac_runtime.sh` copies `~/.qvac_flutter/bundle/darwin-arm64` (or `QVAC_BUNDLE_DIR`) into `Contents/Resources/qvac` and signs it with the app's identity; Bare inherits the sandbox (`macos/Runner/Bare.entitlements`). Put model files inside the app's container, `~/Library/Containers/io.github.liberalite.qvacFlutterExample/Data/`, or load them from the QVAC registry.
