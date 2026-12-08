// Chat through a running `qvac serve --openai` server (any platform, web included).
//
//   dart run example/qvac_server_chat.dart http://127.0.0.1:11435/v1/ my-llm "Your question"
import 'dart:io';

import 'package:qvac/qvac.dart';

Future<void> main(List<String> args) async {
  if (args.length < 2) {
    stderr.writeln('usage: dart run example/qvac_server_chat.dart <server-url> <model-alias> [prompt]');
    exitCode = 64;
    return;
  }
  final client = QvacServerClient(Uri.parse(args[0]), apiKey: Platform.environment['QVAC_API_KEY']);
  final prompt = args.length > 2 ? args.sublist(2).join(' ') : 'Say hello in five words.';
  try {
    stderr.writeln('models on the server: ${(await client.models()).join(', ')}');
    final clock = Stopwatch()..start();
    int? firstTokenMs;
    await for (final delta in client.chatStream(model: args[1], messages: [ChatMessage.user(prompt)])) {
      if (delta.text.isNotEmpty) firstTokenMs ??= clock.elapsedMilliseconds;
      stdout.write(delta.text);
    }
    stdout.writeln();
    stderr.writeln(
      'first token after $firstTokenMs ms, whole reply ${clock.elapsedMilliseconds} ms (measured by this client)',
    );
  } finally {
    client.close();
  }
}
