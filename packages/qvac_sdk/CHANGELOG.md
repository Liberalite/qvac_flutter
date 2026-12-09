# Changelog

## 0.1.0

First release on pub.dev. Speaks QVAC SDK 0.26.0 through package `qvac` 0.1.0.

- `connectQvac()` runs QVAC on this device and only here: macOS, Windows and Linux in a Bare process; Android 10+ arm64 phones and iOS 17+ iPhones and iPads inside the app on Bare Kit. Anywhere else it throws `QvacNotSupportedException` with the plain reason; it never switches to a server by itself.
- `connectQvacServer(url)`: a `qvac serve --openai` server, only as the app's explicit choice, and the web's only route.
- Controllers for your widgets on either route: `QvacChatController`, `QvacVoiceInController` (speech to text), `QvacVoiceOutController` (text to speech) and `QvacSearchController` (search by meaning).
- Android and iOS plugin (`QvacSdkPlugin`): starts the worker in the app, pipes its bytes to Dart, suspends it when the app is hidden, and refuses devices QVAC cannot run on before anything loads.
- Every error is a plain sentence with a stable `code`.
