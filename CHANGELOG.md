# Changelog

## 0.1.0-dev.2 (2026-12-08)

Roadmap phase 1, first slice.

- Generated from `contract/0.26.0` by `packages/qvac/tool/generate.dart`:
  `QvacApi` with typed calls for all 54 methods (plus `WithProgress`
  variants), `QvacMethod`, 26 constant vocabularies, error codes, and
  `QvacModels` with all 531 registry models. A test fails when the
  checked-in files drift from the contract.
- `QvacClient.loadRegistryModel` and `loadModel(onProgress:)` with download
  progress; `assessModelFit` before downloading.
- Duplex streams in `RpcClient` (request stream opens after the peer, honours
  pause and resume) and `QvacTransport.callDuplex`; `transcribeStream` for
  live speech-to-text, verified live with Whisper Tiny.
- `QvacRuntime.workerBundle`: run a worker made by `qvac bundle sdk` instead
  of an installed SDK, the shape a shipped app carries.
- Fix: the newline-JSON splitter no longer uses `async*`, which could not be
  cancelled while the worker was quiet.

## 0.1.0-dev.1 (2026-12-08)

First public preview.

- `package:qvac`: pure-Dart client for the QVAC worker contract (SDK 0.26.0):
  compact-encoding, bare-rpc and bare-stow framing, byte-checked against
  Holepunch's JS libraries; typed `loadModel`, `completion`, `embed`,
  `unloadModel`, `heartbeat`, and raw `call` / `callStream` for the other
  51 methods.
- Desktop worker host (`QvacWorker`): starts the QVAC worker in Bare and talks
  to it directly from Dart, with no Node.js and no HTTP server.
- `QvacServerClient`: streaming client for `qvac serve --openai`, web-safe.
- `package:qvac_flutter`: chat backends, a `QvacChatController`, and an example
  app for macOS, Windows, Linux, web, Android and iOS (server mode on mobile
  and web for now).
- Contract snapshot `contract/0.26.0` with SHA-256 sums, and tools to
  regenerate it and the wire test vectors.
