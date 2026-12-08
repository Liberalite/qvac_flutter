# qvac_flutter example

A chat app for macOS, Windows, Linux, web, Android and iOS.

```bash
flutter run -d macos
# scripted demo: load a model and send a first message at start
flutter run -d macos --dart-define=QVAC_MODEL=/path/to/model.gguf --dart-define=QVAC_PROMPT="Why run AI on-device?"
```

**On this device** (desktop) needs the QVAC runtime: `cd ../../qvac && dart run qvac:install_runtime`.
**QVAC server** works everywhere: start one with `qvac serve --openai` and enter its URL and a model alias.

The macOS target runs without the App Sandbox (see `macos/Runner/*.entitlements`), because it starts Bare from the runtime folder and reads models from anywhere on disk.
