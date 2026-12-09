# qvac (Dart)

Unofficial pure-Dart client for [QVAC](https://qvac.tether.io/), Tether's local-AI SDK.

- `package:qvac/qvac.dart` runs everywhere, the web included: the `bare-rpc` and `bare-stow` wire codec, `QvacClient` for the worker contract, and `QvacServerClient` for `qvac serve --openai`.
- `package:qvac/io.dart` adds desktop support: `QvacWorker` starts the QVAC worker in Bare and talks to it directly, and `QvacServerProcess` starts `qvac serve`.

```bash
dart run qvac:install_runtime          # pinned QVAC runtime into ~/.qvac_flutter/runtime
dart run qvac:bundle_runtime           # self-contained folder for apps: QvacRuntime.bundled(...)
dart run example/qvac_chat.dart --model /path/to/model.gguf "Hello"
dart test -x live                      # unit tests
QVAC_LIVE_MODEL=/path/to/model.gguf dart test -t live
```

See the [repository README](../../README.md) and [docs/ARCHITECTURE.md](../../docs/ARCHITECTURE.md).
