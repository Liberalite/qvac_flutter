# Changelog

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
