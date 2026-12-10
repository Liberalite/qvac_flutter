# qvac_sdk

Unofficial Flutter SDK for [QVAC](https://qvac.tether.io/), Tether's local AI: the QVAC worker runs on the device, so prompts and data never leave it.

> Unofficial and community-built. Not made or endorsed by Tether.

- `connectQvac()` checks this device with `QvacSupport` and runs the QVAC worker here when QVAC is measured or documented to run (macOS, Windows, Linux, Android 10+ arm64 phones, iOS 17+ iPhones and iPads). Anywhere else it throws `QvacNotSupportedException` with the plain reason: it never sends anything to a server by itself. `startOnDevice()` does the same for chat.
- `connectQvacServer(url)` is the explicit opt-in to a `qvac serve --openai` server (prompts leave the device), and the web's only route.
- A controller per feature keeps its state for your widgets, and a ready-made Material 3 screen shows it:

| Feature | Controller | Screen | Route |
|---|---|---|---|
| Chat | `QvacChatController` | (the example's chat page) | device or server |
| Speech to text, live or from a recording | `QvacVoiceInController` | (the example) | device or server |
| Text to speech | `QvacVoiceOutController` | (the example) | device or server |
| Search by meaning | `QvacSearchController` | (the example) | device or server |
| Images from text | `QvacImageController` | `QvacImageView` | device |
| Enlarging images | `QvacUpscaleController` | `QvacUpscaleView` | device |
| Reading text in images | `QvacOcrController` | `QvacOcrView` | device |
| What an image shows | `QvacClassifyController` | `QvacClassifyView` | device |
| Translation | `QvacTranslateController` | `QvacTranslateView` | device |
| Music: make, edit, describe | `QvacMusicController` | `QvacMusicView` | device |
| Video | `QvacVideoController` | `QvacVideoView` | device |
| Walkable worlds | `QvacWorldController` | `QvacWorldView` | device |
| The worker's status, pause and resume | `QvacRuntimeController` | `QvacRuntimeView` | device |
| Model downloads with the fit check | `QvacModelsController` | `QvacModelCatalogView` | device |

`QvacModelLoader` is the model line any screen can start with: a `QvacModels` name or a file, the fit check before anything downloads, the download in percent. On a QVAC server the device-only controllers say so in a plain sentence. Controllers never close the connection, and unload the model they loaded when disposed.

```dart
final QvacConnection qvac;
try {
  qvac = await connectQvac(); // on this device, or not at all
} on QvacNotSupportedException catch (e) {
  print(e.support.reason); // why QVAC cannot run here: hide the AI features, keep the rest
  return;
}

final chat = QvacChatController();
await chat.connect(() async => qvac.chatBackend());
await chat.loadModel('/path/to/model.gguf');
await chat.send('Hello');

final ocr = QvacOcrController(qvac);
await ocr.loadModel('OCR_LATIN'); // fit-checked, then downloaded (15.4 MB)
await ocr.read(pngBytes);         // ocr.blocks fill in as they are found

// Or a whole screen:
Widget build(BuildContext context) => QvacTranslateView(controller: QvacTranslateController(qvac, from: 'en', to: 'es'));
```

## A model from anywhere, in a sandboxed app

`QvacFilePicker` shows the system's picker (the Open panel on macOS, the Files picker on iOS) and keeps a security-scoped bookmark, so a sandboxed app can load a model from any folder the user picks and open it again on the next launch without asking:

```dart
final file = await QvacFilePicker.pick(extensions: QvacFilePicker.modelExtensions);
if (file != null) {
  await saveSetting(file.bookmark);            // keep it with your settings
  await chat.loadModel(file.path);
}
// next launch:
final again = await QvacFilePicker.reopen(savedBookmark);
```

`file.path` is a link to the picked file in a folder of the app's own, since QVAC checks a model by listing its folder and the sandbox grants the file alone; `file.originalPath` is where it really is. A sandboxed macOS app needs `com.apple.security.files.user-selected.read-only` and `com.apple.security.files.bookmarks.app-scope`. On Android, Windows and Linux `QvacFilePicker.isSupported` is false: take a path there.

## Set up

On Android and iOS the worker runs inside the app; set up a machine once with `dart run qvac:install_android_runtime` or `dart run qvac:install_ios_runtime` (from package `qvac`). On macOS, Windows and Linux, `dart run qvac:install_runtime` then `dart run qvac:bundle_runtime` makes the folder your app carries, as [docs/SUPPORT.md](https://github.com/Liberalite/qvac_sdk/blob/main/docs/SUPPORT.md) explains.

Each platform's code is a package of its own, endorsed here, so you depend on `qvac_sdk` alone: [`qvac_sdk_android`](https://pub.dev/packages/qvac_sdk_android), [`qvac_sdk_ios`](https://pub.dev/packages/qvac_sdk_ios), [`qvac_sdk_desktop`](https://pub.dev/packages/qvac_sdk_desktop), on [`qvac_sdk_platform_interface`](https://pub.dev/packages/qvac_sdk_platform_interface).

The [example](https://github.com/Liberalite/qvac_sdk/tree/main/packages/qvac_sdk/example) has a screen per feature and a device page. Which devices run QVAC is in [docs/SUPPORT.md](https://github.com/Liberalite/qvac_sdk/blob/main/docs/SUPPORT.md); see the [repository README](https://github.com/Liberalite/qvac_sdk#readme).
