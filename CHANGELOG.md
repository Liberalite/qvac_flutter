# Changelog

## Unreleased

Roadmap phase 1: a macOS app that carries its own QVAC runtime.

- `dart run qvac:bundle_runtime [folder]` writes a self-contained runtime
  folder from the installed runtime, offline: Bare, `bridge.bundle` (the
  bridge packed with bare-tcp and bare-env by bare-pack) and
  `worker/index.bundle` with its add-ons, made by the SDK's own bundler (what
  `qvac bundle sdk` runs). The bridge loads its three add-ons from the
  worker's folder, so no file is shipped twice.
- `QvacRuntime.bundled(dir)` runs such a folder; nothing is written to disk
  to start a worker. `QvacRuntime.locate()` now checks `QVAC_RUNTIME_DIR` and
  a macOS app's `Contents/Resources/qvac` first, and fails, instead of falling
  back, when `QVAC_RUNTIME_DIR` is incomplete. `sdkDir` and `nodeModulesDir`
  are null for a bundled runtime.
- The macOS example embeds that folder with a build phase
  (`macos/embed_qvac_runtime.sh`), signs every add-on with the app's identity,
  and runs with the App Sandbox on; Bare inherits it
  (`macos/Runner/Bare.entitlements`).
- The on-device chat backend says whether it runs a bundled or an installed
  runtime.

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
