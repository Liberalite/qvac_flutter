# Changelog

## 0.1.0

First release on pub.dev. Speaks QVAC SDK 0.26.0.

- The `bare-rpc` wire format and `compact-encoding` in pure Dart, byte-checked against Holepunch's JavaScript libraries; the `bare-stow` host side is Tether's own `bare_stow_host` 0.1.0, whose framing names (`StowTag`, `encodeStowFrame`, ...) `package:qvac/io.dart` exports.
- `QvacClient`: a typed function for every one of the worker's 54 methods, with the JS SDK's names and typed results: chat, batches, token counts, the worker's tool loop (`completionOrchestrate`), decisions, reranking, embeddings, transcription (whole files and live), text to speech, translation, OCR, image generation, classification, stereo depth, upscaling, video, walkable worlds, music (generate, edit, describe), brain-signal transcription, fine-tuning, the vector index, the model registry, sessions (`openSession`), the pause cycle, storage and caches, the worker's log, compute sharing (RPC servers) and plugin handlers. `docs/COVERAGE.md` maps each method to its function and tests; a test fails when the contract gains a method without one. Long calls return a run: a stream plus a `result`, cancellable at once.
- Chat history carries tool calls and tool results (`ChatMessage.assistant(toolCalls:)`, `ChatMessage.tool`).
- `QvacWorker` (desktop): starts the QVAC worker in Bare from Dart, over a loopback socket with a one-time token; `bare_stow_host`'s `Ipc` runs the worker's start, errors, exit and shutdown.
- `QvacSupport`: whether this device runs QVAC on device, how sure that is, and why, in plain words; `assessModelFit` before any download.
- `QvacServerClient`: an OpenAI-compatible `qvac serve` server, web included, only when the app chooses one.
- Tools: `install_runtime`, `bundle_runtime` (a self-contained runtime folder for macOS, Windows and Linux apps), `install_android_runtime`, `install_ios_runtime`.
- Every error carries a plain-sentence `message` and a stable `code`.
- `QvacLoad`: the fit check asks about a load as `loadModel` takes it (a model with its config, or a model made of several files); a load QVAC cannot check is untested, not refused. `audioGenSourceFromWav` turns a WAV file's bytes into the samples an AudioGen model takes. Measured on the real models (2026-12-10): every feature ran live except stereo depth and reranking (no registry model) and compute sharing; video ran only with a substitute text encoder, since the documented one did not fit on the disk.
- Dependencies are version ranges (`^`), as pub.dev expects of a library.
