# Scan: what was read to build this

Everything below was read or run on 2026-12-08. If QVAC changes, start here and re-check each line.

## Sources

| Source | Version or commit | Used for |
|---|---|---|
| qvac.tether.io, docs.qvac.tether.io: SDK intro, how it works, platform support, JS/TS SDK (Expo and iOS notes), Kotlin SDK, HTTP server | read 2026-12-08 | platform matrix, worker model, server surface |
| github.com/tetherto/qvac, `packages/sdk`, `sdk-python`, `sdk-kotlin` | tag `sdk-v0.26.0`, commit `852e554` | worker entry and shim, contract exporter, Python transport and payloads |
| github.com/holepunchto/bare-rpc-python | `a05b1c4` | bare-rpc frame layout and stream flags |
| github.com/holepunchto/bare-stow-host-python | `cd8ebcd` | stow framing and control messages |
| github.com/holepunchto/bare-sidecar-python | `d086ca0` | how the official host spawns Bare |
| npm `@qvac/sdk` 0.26.0, `@qvac/cli` 0.22.0 | pinned | the worker, `qvac serve`, the contract export |
| npm `bare-rpc` 2.2.0, `compact-encoding` 3.7.1 | pinned | golden test vectors |
| npm `bare-stow-runtime` 0.1.3, `bare-stow-protocol` 0.1.1, `bare-sidecar` 1.0.0 | pinned | worker-side lifecycle |
| npm `bare-runtime` 1.40.0, `bare-tcp` 2.6.1, `bare-env` 3.0.1 | pinned | the runtime the desktop host starts |

## Findings

1. **The worker is the product.** All three official clients are thin; they drive the same Bare worker with the same JSON contract over `bare-rpc` (command 0) inside `bare-stow` frames. A fourth client needs those two wire formats and nothing else.
2. **The contract is exportable.** `@qvac/sdk` ships `dist/scripts/export-contract.js`. It needs `prettier` at run time, which the npm package does not install. 54 methods (32 request-reply, 18 server-stream, 4 duplex) and 139 types.
3. **Stream replies are newline-delimited JSON** on a `bare-rpc` response stream. Completion frames carry `events` arrays: `contentDelta`, `thinkingDelta`, `toolCall`, `toolError`, `completionStats` (tokens per second, time to first token, token counts), `completionDone`.
4. **Errors travel in-band** as `{"type":"error","name","code","message"}`, not as `bare-rpc` errors.
5. **The worker shim takes any duplex stream** (`runEntry(medium, entryPath)` in `dist/src/worker/shim.js`). This is what makes a Dart host possible without passing descriptors.
6. **`bare-sidecar`'s Bare always opens descriptor 3** as its IPC and exits when it closes. A Dart child has no descriptor 3, so that build exits with code 0 right after the worker reports ready. The standard `bare-runtime` CLI has no such rule.
7. **npm with `--ignore-scripts` leaves `bare-runtime-<host>/bin/bare` without its execute bit.** The installer sets it.
8. **Platform matrix (QVAC docs):** macOS 14+ on Apple silicon (Metal); iOS 17+ through Expo only; Linux (Ubuntu 22+; Vulkan, CUDA, ROCm); Android 10+ arm64, physical devices only, through Expo or Kotlin; Windows 10+ x64 (Vulkan, CUDA). No browser runtime. 4 GB RAM recommended.
9. **The Kotlin SDK is a preview**, shipped as Maven zips in GitHub releases, one per capability profile (`assistant`, `llm`, `speech`, `vision`, `media`, `robotics`), arm64-v8a only. Without `abiFilters` an app carries about 108 MB of unusable libraries.
10. **On iOS the worker runs on JavaScriptCore by default** (bare-kit-swift 2.5.0 or newer), so a free Apple account can sign; V8 needs an extra entitlement.
11. **`qvac serve --openai`** exposes chat, embeddings, RAG, images, video, transcription, speech and fine-tuning in OpenAI shape, defaults to a 1,024-token context (set `ctxSize`), and refuses to bind off loopback without an API key.
12. **Flutter pins `test_api`**, so a workspace that mixes Dart and Flutter packages must use `test` 1.31.1 (not 1.33.0).
13. **Streaming Whisper needs a voice-activity model.** Without `modelConfig.vadModelSrc` the worker answers `VAD_MODEL_REQUIRED`; the registry has `VAD_SILERO_5_1_2` (0.9 MB).
14. **A bundled worker attaches to `Bare.IPC` itself**, and `Bare.IPC` is writable in the standard runtime, so the same bridge runs bundles.
15. **`async*` streams only see a cancel at their next `yield`.** A line splitter written that way hung when a quiet stream was cancelled; it is now a plain controller.
16. **A test's `skip: false` overrides its group's skip** in `package:test`. That is how a download test ran unasked once; each download test now carries its own skip.
17. **`qvac bundle sdk` is the SDK's own `bundleSdk`** (`@qvac/sdk/commands`), so the installed runtime can build a worker bundle with Node and no `@qvac/cli`. Its output folder must sit inside the project, or its check that the JS harness's dependencies resolve fails.
18. **bare-pack's `writeFile` can return the resolution** of an offloaded add-on. The bridge bundle points its add-ons at the worker's `index.bundle.d`, so the same file is never shipped or loaded twice.
19. **A sandboxed app's helper is signed with exactly `app-sandbox` and `inherit`** (Apple's App Sandbox docs: any other sandbox key aborts the child). `inherit` only makes sense under a sandboxed parent, so the build phase reads the app's entitlements and adds it only then; the unsandboxed case with `inherit` was not tried.

## How each finding was checked

| Finding | Check |
|---|---|
| 1, 3, 5 | the Dart host loads a model and streams a reply ([BENCHMARKS.md](BENCHMARKS.md)) |
| 2 | `tool/export_contract.sh` and `contract/0.26.0/SHA256SUMS` |
| Wire format | `tool/golden_vectors.mjs` output equals the vectors in `packages/qvac/test/wire_test.dart` |
| 6 | a traced run: `ready` received, socket reset, process exit code 0 |
| 7 | `Permission denied` on first spawn, fixed by `chmod +x` |
| 12 | `flutter pub get` refused `test` 1.33.0 |
| 17, 18 | `dart run qvac:bundle_runtime` (`network: false`, no npm install), then the bundled live test |
| 19 | the sandboxed example chats; `sandbox_check` reports its Bare child sandboxed |
