# qvac_sdk_desktop

The macOS, Windows and Linux implementation of [`qvac_sdk`](https://pub.dev/packages/qvac_sdk), the unofficial Flutter SDK for [QVAC](https://qvac.tether.io/), Tether's local AI.

> Unofficial and community-built. Not made or endorsed by Tether.

Apps depend on [`qvac_sdk`](https://pub.dev/packages/qvac_sdk) and use `connectQvac()`; this package comes with it and needs no import.

What it does: starts the QVAC worker in a Bare process from Dart (`QvacWorker` from [`package:qvac`](https://pub.dev/packages/qvac)), from the runtime folder the app carries or the one installed on the machine. That part has no native code. On macOS a small Swift plugin adds the Open panel with security-scoped bookmarks, so a sandboxed app can load a model from anywhere the user picks and open it again on the next launch (`QvacFilePicker` in `qvac_sdk`; the app needs the `com.apple.security.files.user-selected.read-only` and `com.apple.security.files.bookmarks.app-scope` entitlements).

Make the runtime folder an app carries, once per machine and system:

```bash
dart run qvac:install_runtime
dart run qvac:bundle_runtime
```

How a macOS, Windows or Linux app copies that folder in, and the sandbox rules on macOS: [the repository README](https://github.com/Liberalite/qvac_sdk#the-flutter-example) and [docs/ARCHITECTURE.md](https://github.com/Liberalite/qvac_sdk/blob/main/docs/ARCHITECTURE.md). The repository: [github.com/Liberalite/qvac_sdk](https://github.com/Liberalite/qvac_sdk).
