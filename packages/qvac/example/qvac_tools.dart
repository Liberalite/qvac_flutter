// A chat model with tools run by the worker (`completionOrchestrate`), token
// counts (`calcTokens`), several prompts at once (`batchCompletion`), the
// model's plugin handlers (`getLoadedModelInfo`, `invokePlugin`) and a named
// KV cache removed again (`deleteCache`).
//
//   dart run example/qvac_tools.dart [--model QWEN3_600M_INST_Q4 | /path/model.gguf]
import 'dart:io';

import 'package:qvac/io.dart';

import 'common.dart';

const weatherTool = {
  'type': 'function',
  'name': 'get_weather',
  'description': 'The current weather in a city',
  'parameters': {
    'type': 'object',
    'properties': {
      'city': {'type': 'string', 'description': 'The city'},
    },
    'required': ['city'],
  },
};

Future<void> main(List<String> args) async {
  final client = await startClient();
  try {
    // tools: the model may call tools. parallel 2: a batch runs two prompts at once.
    final id = await loadFor(
      client,
      option(args, '--model', 'QWEN3_600M_INST_Q4'),
      ModelType.llm,
      config: {'ctxSize': 4096, 'tools': true, 'parallel': 2},
    );

    final question = [const ChatMessage.user('What is the weather in Tokyo right now?')];
    stdout.writeln('prompt: ${await client.calcTokens(modelId: id, history: question)} tokens');

    // The worker runs the loop; this handler answers each get_weather call.
    final run = client.completionOrchestrate(
      modelId: id,
      history: question,
      tools: [weatherTool],
      toolHandlers: {
        'get_weather': (args) => {'city': args['city'], 'temperatureC': 21, 'sky': 'clear'},
      },
      kvCache: 'qvac-example-weather',
    );
    final done = await run.result;
    for (final call in done.toolCalls) {
      stdout.writeln('tool: ${call.name}(${call.arguments}) -> ${call.result ?? call.error}');
    }
    stdout.writeln('answer after ${done.turns} turns: ${done.completion.contentText.trim()}');
    await client.deleteCache(kvCacheKey: 'qvac-example-weather');

    final batch = client.batchCompletion(
      modelId: id,
      prompts: [
        for (final city in ['Paris', 'Lima'])
          BatchPrompt(
            id: city,
            history: [ChatMessage.user('One short sentence about $city.')],
            generationParams: {'predict': 48},
          ),
      ],
    );
    for (final r in await batch.results) {
      stdout.writeln('${r.id}: ${r.completion.contentText.trim()}');
    }

    final info = await client.getLoadedModelInfo(modelId: id);
    stdout.writeln('handlers: ${info.handlers.join(', ')}');
    final counted = await client.invokePlugin<Map<String, Object?>>(
      modelId: id,
      handler: 'calcTokens',
      params: {'type': 'calcTokens', 'modelId': id, 'text': 'Hello'},
    );
    stdout.writeln('calcTokens through the plugin: ${counted['tokens']} tokens');
  } finally {
    await client.close();
  }
}
