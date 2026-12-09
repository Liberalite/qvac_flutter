# qvac examples

Each file runs one capability against the QVAC worker on this computer. Set up once with `dart run qvac:install_runtime`; examples that load a registry model download it on first use, after checking it fits.

| Example | What it does |
|---|---|
| [qvac_example.dart](qvac_example.dart) | Chat with a local GGUF model |
| [qvac_chat.dart](qvac_chat.dart) | Chat with a local GGUF model and a prompt of your own, with the worker's stats |
| [qvac_support.dart](qvac_support.dart) | Can this computer run QVAC, and do these models fit? No download |
| [qvac_registry.dart](qvac_registry.dart) | Search the QVAC model registry |
| [qvac_transcribe.dart](qvac_transcribe.dart) | Speech to text from a WAV file |
| [qvac_speak.dart](qvac_speak.dart) | Text to speech, streamed |
| [qvac_translate.dart](qvac_translate.dart) | Translation |
| [qvac_ocr.dart](qvac_ocr.dart) | Text from an image |
| [qvac_search.dart](qvac_search.dart) | Search by meaning: embeddings and the worker's vector index |
| [qvac_diffusion.dart](qvac_diffusion.dart) | Image generation |
| [qvac_finetune.dart](qvac_finetune.dart) | Fine-tuning |
| [qvac_server_chat.dart](qvac_server_chat.dart) | Chat through a `qvac serve --openai` server the app chose |
| [qvac_tools.dart](qvac_tools.dart) | Tools run by the worker (`completionOrchestrate`), token counts, batches, plugin handlers, a named cache |
| [qvac_runtime.dart](qvac_runtime.dart) | No model: system resources, capabilities, the log, pause and resume, a session, the model store, compute sharing |
| [qvac_decide_rerank.dart](qvac_decide_rerank.dart) | Typed decisions about a text (`decide`), and ranking documents (`rerank`, with a local reranker) |
| [qvac_vision.dart](qvac_vision.dart) | Classify a picture, upscale it, or depth from a stereo pair |
| [qvac_video_world.dart](qvac_video_world.dart) | A video from a prompt, and a world to walk from one picture (large models) |
| [qvac_music.dart](qvac_music.dart) | Music: generate, describe and edit with ACE-Step |
| [qvac_bci.dart](qvac_bci.dart) | Text from a recording of brain signals, whole and streamed |

Which example uses which contract method: [docs/COVERAGE.md](https://github.com/Liberalite/qvac_sdk/blob/main/docs/COVERAGE.md).

```bash
dart run example/qvac_example.dart /path/to/model.gguf
```
