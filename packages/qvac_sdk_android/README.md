# qvac_sdk_android

The Android implementation of [`qvac_sdk`](https://pub.dev/packages/qvac_sdk), the unofficial Flutter SDK for [QVAC](https://qvac.tether.io/), Tether's local AI.

> Unofficial and community-built. Not made or endorsed by Tether.

Apps depend on [`qvac_sdk`](https://pub.dev/packages/qvac_sdk) and use `connectQvac()`; this package comes with it and needs no import.

What it does: a Kotlin plugin starts the QVAC worker inside the app on Bare Kit, from Tether's own Android archive (`io.tether:qvac-sdk-android*`), and moves the worker's bytes to Dart, where the same `bare-rpc` client runs as on every other platform. It refuses, before any QVAC class loads, a phone below Android 10 (API 29), a process that is not 64-bit ARM, and an emulator, and `connectQvac` says why in plain words. The worker is suspended while the app is hidden and resumed when it shows.

Set up a machine once (the archive is not on Maven Central; this downloads it from QVAC's GitHub release and checks its SHA-256):

```bash
dart run qvac:install_android_runtime llm   # or aio, assistant, speech, vision, media, robotics
```

Then choose the profile in the app's `android/gradle.properties` with `qvacAndroidProfile=llm`. Sizes per profile, the device rules and the line that keeps 32-bit phones installable are in [docs/SUPPORT.md](https://github.com/Liberalite/qvac_sdk/blob/main/docs/SUPPORT.md#android). The repository: [github.com/Liberalite/qvac_sdk](https://github.com/Liberalite/qvac_sdk).
