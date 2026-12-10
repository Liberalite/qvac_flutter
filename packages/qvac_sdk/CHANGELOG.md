# Changelog

## 0.1.0

First release on pub.dev. Speaks QVAC SDK 0.26.0 through package `qvac` 0.1.0.

- `connectQvac()` runs QVAC on this device and only here: macOS, Windows and Linux in a Bare process; Android 10+ arm64 phones and iOS 17+ iPhones and iPads inside the app on Bare Kit. Anywhere else it throws `QvacNotSupportedException` with the plain reason; it never switches to a server by itself.
- `connectQvacServer(url)`: a `qvac serve --openai` server, only as the app's explicit choice, and the web's only route.
- Controllers for your widgets on either route: `QvacChatController`, `QvacVoiceInController` (speech to text), `QvacVoiceOutController` (text to speech) and `QvacSearchController` (search by meaning).
- Controllers on this device for every other feature `package:qvac` covers, each with a ready-made Material 3 screen: `QvacImageController` and `QvacImageView` (images from text), `QvacUpscaleController` and `QvacUpscaleView`, `QvacOcrController` and `QvacOcrView`, `QvacClassifyController` and `QvacClassifyView`, `QvacTranslateController` and `QvacTranslateView`, `QvacMusicController` and `QvacMusicView` (make, edit, describe), `QvacVideoController` and `QvacVideoView`, `QvacWorldController` and `QvacWorldView`, `QvacRuntimeController` and `QvacRuntimeView` (the device as the worker sees it, its capabilities, each loaded model, pause and resume, and pausing while the app is hidden), and `QvacModelsController` and `QvacModelCatalogView` (the registry with the fit check, downloads and loads with progress). `QvacModelLoader` is the model line for any screen.
- A model made of several files (music, video, worlds) is checked for fit as a whole before anything downloads. On a QVAC server, a device-only feature says so in a plain sentence. A controller unloads the model it loaded when it is disposed; `QvacConnection.loadedModels` lists what the controllers loaded.
- `QvacFilePicker`: the system's picker on macOS (Open panel, security-scoped bookmarks) and iOS (Files picker), so a sandboxed app loads a model from anywhere the user picks and reopens it on the next launch.
- Federated: the platform code is in `qvac_sdk_android`, `qvac_sdk_ios` and `qvac_sdk_desktop`, on `qvac_sdk_platform_interface`, all endorsed here, so apps depend on `qvac_sdk` alone.
- Every error is a plain sentence with a stable `code`.
- Measured on the real models (2026-12-10): the upscale, music, video and world screens check the load they make for fit; ACE-Step loads on the GPU; the music screen describes a picked WAV file (`QvacMusicController.describeWav`).
