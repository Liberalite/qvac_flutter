# qvac_sdk

Unofficial Flutter SDK for [QVAC](https://qvac.tether.io/), Tether's local AI: the QVAC worker runs on the device, so prompts and data never leave it.

> Unofficial and community-built. Not made or endorsed by Tether.

- `connectQvac()` checks this device with `QvacSupport` and runs the QVAC worker here when QVAC is measured or documented to run (macOS, Windows, Linux, Android 10+ arm64 phones, iOS 17+ iPhones and iPads). Anywhere else it throws `QvacNotSupportedException` with the plain reason: it never sends anything to a server by itself. `startOnDevice()` does the same for chat.
- `connectQvacServer(url)` is the explicit opt-in to a `qvac serve --openai` server (prompts leave the device), and the web's only route.
- Controllers keep each feature's state for your widgets, on either route: `QvacChatController` (chat), `QvacVoiceInController` (speech to text, live or from a recording), `QvacVoiceOutController` (text to speech, with a WAV of the result) and `QvacSearchController` (search by meaning over your documents).

```dart
final QvacConnection qvac;
try {
  qvac = await connectQvac(); // on this device, or not at all
} on QvacNotSupportedException catch (e) {
  print(e.support.reason); // why QVAC cannot run here: hide the AI features, keep the rest
  return;
}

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

On Android and iOS the worker runs inside the app; set up a machine once with `dart run qvac:install_android_runtime` or `dart run qvac:install_ios_runtime` (from package `qvac`). On macOS, Windows and Linux, `dart run qvac:install_runtime` then `dart run qvac:bundle_runtime` makes the folder your app carries, as [docs/SUPPORT.md](https://github.com/Liberalite/qvac_sdk/blob/main/docs/SUPPORT.md) explains.

The [example](https://github.com/Liberalite/qvac_sdk/tree/main/packages/qvac_sdk/example) has a tab per feature and a device page. Which devices run QVAC is in [docs/SUPPORT.md](https://github.com/Liberalite/qvac_sdk/blob/main/docs/SUPPORT.md); see the [repository README](https://github.com/Liberalite/qvac_sdk#readme).
