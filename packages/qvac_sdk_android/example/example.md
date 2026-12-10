# Using qvac_sdk_android

Apps do not import this package: they depend on [`qvac_sdk`](https://pub.dev/packages/qvac_sdk), which uses it by itself on Android.

```yaml
dependencies:
  qvac_sdk: ^0.1.0
```

```bash
dart run qvac:install_android_runtime llm   # once per machine; then qvacAndroidProfile=llm in android/gradle.properties
```

```dart
import 'package:qvac_sdk/qvac_sdk.dart';

Future<void> main() async {
  final qvac = await connectQvac(); // on this device, or QvacNotSupportedException with the reason
  final chat = QvacChatController();
  await chat.connect(() async => qvac.chatBackend());
  await chat.loadModel('/path/to/model.gguf');
  await chat.send('Hello');
}
```

A whole app with a screen per feature: [the qvac_sdk example](https://github.com/Liberalite/qvac_sdk/tree/main/packages/qvac_sdk/example).
