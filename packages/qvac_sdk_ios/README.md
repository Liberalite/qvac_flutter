# qvac_sdk_ios

The iOS implementation of [`qvac_sdk`](https://pub.dev/packages/qvac_sdk), the unofficial Flutter SDK for [QVAC](https://qvac.tether.io/), Tether's local AI.

> Unofficial and community-built. Not made or endorsed by Tether.

Apps depend on [`qvac_sdk`](https://pub.dev/packages/qvac_sdk) and use `connectQvac()`; this package comes with it and needs no import.

What it does: a Swift plugin starts the QVAC worker inside the app on Bare Kit with JavaScriptCore (so a free Apple account can sign the app), and moves the worker's bytes to Dart, where the same `bare-rpc` client runs as on every other platform. It refuses iOS 15 and 16 and, unless the app opts in, the iOS Simulator, and `connectQvac` says why. It also shows the Files picker for `QvacFilePicker`, so a model can come from anywhere the user picks.

Tether ships no iOS archive, so the worker is built once per Mac with QVAC's own bundler into a Swift package this plugin links (needs Node.js):

```bash
dart run qvac:install_ios_runtime llm   # or aio
```

It lands in `~/.qvac_sdk/ios/0.26.0` (`QVAC_IOS_WORKER` points elsewhere). The plugin needs Flutter's Swift Package Manager support, on by default. Details: [docs/SUPPORT.md](https://github.com/Liberalite/qvac_sdk/blob/main/docs/SUPPORT.md#ios). The repository: [github.com/Liberalite/qvac_sdk](https://github.com/Liberalite/qvac_sdk).
