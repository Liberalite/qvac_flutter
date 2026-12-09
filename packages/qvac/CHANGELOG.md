# Changelog

## 0.1.0

First release on pub.dev. Speaks QVAC SDK 0.26.0.

- The `bare-rpc` and `bare-stow` wire formats in pure Dart, byte-checked against Holepunch's JavaScript libraries.
- `QvacClient`: every one of the worker's 54 methods, generated from QVAC's contract, with the JS SDK's names and typed results for chat, embeddings, transcription (whole files and live), text to speech, translation, OCR, image generation, fine-tuning, the vector index and the model registry. Long calls return a run: a stream plus a `result`, cancellable at once.
- Chat history carries tool calls and tool results (`ChatMessage.assistant(toolCalls:)`, `ChatMessage.tool`).
- `QvacWorker` (desktop): starts the QVAC worker in Bare from Dart, over a loopback socket with a one-time token.
- `QvacSupport`: whether this device runs QVAC on device, how sure that is, and why, in plain words; `assessModelFit` before any download.
- `QvacServerClient`: an OpenAI-compatible `qvac serve` server, web included, only when the app chooses one.
- Tools: `install_runtime`, `bundle_runtime` (a self-contained runtime folder for macOS, Windows and Linux apps), `install_android_runtime`, `install_ios_runtime`.
- Every error carries a plain-sentence `message` and a stable `code`.
