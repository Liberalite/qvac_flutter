# qvac_sdk_platform_interface

The platform interface of [`qvac_sdk`](https://pub.dev/packages/qvac_sdk), the unofficial Flutter SDK for [QVAC](https://qvac.tether.io/), Tether's local AI.

> Unofficial and community-built. Not made or endorsed by Tether.

Apps depend on [`qvac_sdk`](https://pub.dev/packages/qvac_sdk), not on this package. It is for whoever adds a platform: extend `QvacSdkPlatform` (never implement it) and set `QvacSdkPlatform.instance` from your package's `registerWith`.

`QvacSdkPlatform` has three parts:

| Part | Methods | Who implements it |
|---|---|---|
| A worker process | `startProcessWorker` returns the transport of a QVAC worker running as a process of its own, or null | [`qvac_sdk_desktop`](https://pub.dev/packages/qvac_sdk_desktop): a Bare process on macOS, Windows and Linux |
| The byte pipe | `startPipe`, `writePipe`, `setPipeHandlers` (bytes in, exit report), `suspendPipe`, `resumePipe`, `stopPipe` | [`qvac_sdk_android`](https://pub.dev/packages/qvac_sdk_android) and [`qvac_sdk_ios`](https://pub.dev/packages/qvac_sdk_ios): the worker inside the app on Bare Kit |
| Files | `pickFile`, `reopenFile`, `releaseFile` | macOS (Open panel, security-scoped bookmarks) and iOS (Files picker) |

The native side moves bytes only: the `bare-rpc` session, the QVAC worker contract and every call run in Dart ([`package:qvac`](https://pub.dev/packages/qvac)), the same code on every platform. `MethodChannelQvacSdk` is the platform-channel implementation the native packages share, on the channels `qvac_sdk/worker`, `qvac_sdk/ipc` and `qvac_sdk/files`.

How the pieces fit: [docs/ARCHITECTURE.md](https://github.com/Liberalite/qvac_sdk/blob/main/docs/ARCHITECTURE.md). The repository: [github.com/Liberalite/qvac_sdk](https://github.com/Liberalite/qvac_sdk).
