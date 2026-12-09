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

```bash
dart run example/qvac_example.dart /path/to/model.gguf
```
