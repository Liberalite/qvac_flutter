# Changelog

## 0.1.0

First release, split out of `qvac_sdk` 0.1.0 so each platform ships on its own.

- `QvacSdkPlatform`: a worker process (`startProcessWorker`), the byte pipe to a worker inside the app (`startPipe`, `writePipe`, `setPipeHandlers`, `suspendPipe`, `resumePipe`, `stopPipe`), and the file picker (`pickFile`, `reopenFile`, `releaseFile`).
- `MethodChannelQvacSdk`: the same over the platform channels `qvac_sdk/worker`, `qvac_sdk/ipc` and `qvac_sdk/files`.
