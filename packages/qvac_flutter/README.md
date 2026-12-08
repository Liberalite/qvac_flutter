# qvac_flutter

Unofficial Flutter integration for [QVAC](https://qvac.tether.io/).

- `startOnDevice()` runs the QVAC worker on macOS, Windows and Linux.
- `ServerChatBackend` talks to a `qvac serve --openai` server from any platform, the web included.
- `QvacChatController` keeps a chat's state for your widgets: turns, streaming, stop, stats and errors.

```dart
final chat = QvacChatController();
await chat.connect(() => onDeviceSupported
    ? startOnDevice()
    : Future.value(ServerChatBackend(Uri.parse('https://qvac.example.com/v1/'))));
await chat.loadModel(onDeviceSupported ? '/path/to/model.gguf' : 'my-llm');
await chat.send('Hello');
```

The [example](example) is a full chat app. See the [repository README](../../README.md).
