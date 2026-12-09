# qvac_flutter

Unofficial Flutter integration for [QVAC](https://qvac.tether.io/).

- `connectQvac(server: ...)` checks this device with `QvacSupport` and runs the QVAC worker here when QVAC is measured or documented to run (macOS, Windows, Linux), or uses a `qvac serve --openai` server otherwise, the web included. `startOnDevice()` does the same for chat.
- Controllers keep each feature's state for your widgets, on either route: `QvacChatController` (chat), `QvacVoiceInController` (speech to text, live or from a recording), `QvacVoiceOutController` (text to speech, with a WAV of the result) and `QvacSearchController` (search by meaning over your documents).

```dart
final qvac = await connectQvac(server: Uri.parse('https://qvac.example.com/v1/'));
print(qvac.support.reason); // why it runs here, or why it uses the server

final chat = QvacChatController();
await chat.connect(() async => qvac.chatBackend());
await chat.loadModel(qvac.onDevice ? '/path/to/model.gguf' : 'my-llm');
await chat.send('Hello');

final voice = QvacVoiceInController(qvac);
await voice.loadModel(qvac.onDevice ? 'WHISPER_TINY' : 'whisper'); // fit-checked, then downloaded
await voice.listen(microphonePcm16kMono);                           // voice.transcript grows

final search = QvacSearchController(qvac);
await search.loadModel(qvac.onDevice ? 'EMBEDDINGGEMMA_300M_Q4_0' : 'embeddings');
await search.addDocuments({'1': 'Titan has methane lakes.', '2': 'Bees dance.'});
await search.search('Which moon has lakes?'); // search.results, best first
```

The [example](example) has a tab per feature and a device page. Which devices run QVAC is in [docs/SUPPORT.md](../../docs/SUPPORT.md); see the [repository README](../../README.md).
