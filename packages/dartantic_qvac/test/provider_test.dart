// The provider against a scripted worker: dartantic's Agent runs a tool-call
// round trip, embeddings, typed output, and the plain errors. No model.
import 'package:dartantic_ai/dartantic_ai.dart';
import 'package:dartantic_qvac/dartantic_qvac.dart';
import 'package:qvac/qvac.dart' as q;
import 'package:test/test.dart';

import 'fake_worker.dart';

void main() {
  QvacSession sessionFor(FakeWorker worker) => QvacSession(connect: () async => q.QvacClient(worker));

  test('one line switches an Agent to QVAC, and a tool call round-trips', () async {
    final worker = FakeWorker(
      completions: [
        [
          toolCall('call-1', 'get_weather', {'city': 'Paris'}),
          stats(40, 9),
          done(),
        ],
        [text('It is 21 degrees '), text('in Paris.'), stats(60, 8), done()],
      ],
    );
    final session = sessionFor(worker);
    Agent.providerFactories['qvac'] = () => QvacProvider(session: session);
    addTearDown(() => Agent.providerFactories.remove('qvac'));

    final cities = <String>[];
    final agent = Agent(
      'qvac:QWEN3_600M_INST_Q4',
      tools: [
        Tool<Map<String, dynamic>>(
          name: 'get_weather',
          description: 'The weather in a city now.',
          inputSchema: S.object(
            properties: {'city': S.string(description: 'The city')},
            required: ['city'],
          ),
          onCall: (args) {
            cities.add(args['city'] as String);
            return {'city': args['city'], 'celsius': 21};
          },
        ),
      ],
    );
    final reply = await agent.send('What is the weather in Paris?');

    // dartantic starts the text that follows a tool round with a newline, for every provider.
    expect(reply.output, '\nIt is 21 degrees in Paris.');
    expect(cities, ['Paris']);
    expect(worker.ofType('assessModelFit'), hasLength(1), reason: 'checked to fit before it loads');
    expect(worker.ofType('loadModel'), hasLength(1), reason: 'loaded once, reused for the second round');

    final rounds = worker.ofType('completionStream').toList();
    expect(rounds, hasLength(2));
    expect(rounds.first['tools'], [
      {
        'type': 'function',
        'name': 'get_weather',
        'description': 'The weather in a city now.',
        'parameters': {
          'type': 'object',
          'properties': {
            'city': {'type': 'string', 'description': 'The city'},
          },
          'required': ['city'],
        },
      },
    ]);
    final history = (rounds.last['history'] as List).cast<Map<String, Object?>>();
    expect(history.first, {'role': 'user', 'content': 'What is the weather in Paris?'});
    expect(history[1]['role'], 'assistant');
    expect(history[1]['toolCalls'], [
      {
        'id': 'call-1',
        'name': 'get_weather',
        'arguments': {'city': 'Paris'},
      },
    ]);
    expect(history[2], {
      'role': 'tool',
      'content': '{"city":"Paris","celsius":21}',
      'toolCallId': 'call-1',
      'toolName': 'get_weather',
    });
  });

  test('embeddings: one query and a batch', () async {
    final worker = FakeWorker();
    final model = QvacProvider(session: sessionFor(worker)).createEmbeddingsModel();
    expect(model.name, 'EMBEDDINGGEMMA_300M_Q4_0');
    expect((await model.embedQuery('bees dance')).embeddings, [0.1, 0.2, 0.3]);
    expect((await model.embedDocuments(['a', 'b'])).embeddings, hasLength(2));
    expect(worker.ofType('loadModel').single['modelType'], q.ModelType.embeddings);
  });

  test('typed output asks the worker for JSON that follows the schema', () async {
    final worker = FakeWorker(
      completions: [
        [text('{"city":"Oslo"}'), done()],
      ],
    );
    final model = QvacProvider(session: sessionFor(worker)).createChatModel();
    final schema = S.object(properties: {'city': S.string()});
    await model.sendStream([ChatMessage.user('Name a city.')], outputSchema: schema).toList();
    expect(worker.ofType('completionStream').single['responseFormat'], {
      'type': 'json_schema',
      'jsonSchema': {'name': 'output', 'schema': schema.value},
    });
  });

  test('temperature, context size and token limit reach the worker', () async {
    final worker = FakeWorker(
      completions: [
        [text('ok'), done('length')],
      ],
    );
    final model = QvacProvider(session: sessionFor(worker)).createChatModel(
      temperature: 0,
      options: const QvacChatOptions(contextSize: 4096, maxTokens: 64, generationParams: {'seed': 7}),
    );
    final results = await model.sendStream([ChatMessage.user('Hi')]).toList();
    expect(results.last.finishReason, FinishReason.length);
    expect(worker.ofType('loadModel').single['modelConfig'], {'tools': true, 'ctxSize': 4096});
    expect(worker.ofType('completionStream').single['generationParams'], {
      'seed': 7,
      'temperature': 0.0,
      'predict': 64,
    });
  });

  test('thinking streams on its own field when asked for', () async {
    final worker = FakeWorker(
      completions: [
        [
          {'type': 'thinkingDelta', 'text': 'They asked for a greeting.'},
          text('Hello.'),
          done(),
        ],
      ],
    );
    final model = QvacProvider(session: sessionFor(worker)).createChatModel(enableThinking: true);
    final results = await model.sendStream([ChatMessage.user('Greet me.')]).toList();
    expect(results.map((r) => r.thinking).whereType<String>(), ['They asked for a greeting.']);
    expect(results.expand((r) => r.output.parts).whereType<TextPart>().map((p) => p.text), ['Hello.']);
    expect(worker.ofType('completionStream').single['captureThinking'], isTrue);
  });

  test('a model that does not fit is refused before anything downloads', () async {
    final worker = FakeWorker(fit: 'does-not-fit');
    final model = QvacProvider(session: sessionFor(worker)).createChatModel(name: 'QWEN3_4B_INST_Q4_K_M');
    await expectLater(model.sendStream([ChatMessage.user('Hi')]).toList(), throwsA(isA<q.QvacNotSupportedException>()));
    expect(worker.ofType('loadModel'), isEmpty);
  });

  test('errors are plain sentences', () async {
    final provider = QvacProvider(session: sessionFor(FakeWorker()));
    await expectLater(
      provider.createChatModel(name: 'NO_SUCH_MODEL').sendStream([ChatMessage.user('Hi')]).toList(),
      throwsA(
        isA<q.QvacException>().having((e) => e.message, 'message', startsWith('No QVAC registry model is named')),
      ),
    );
    await expectLater(
      provider.createChatModel(name: 'WHISPER_TINY').sendStream([ChatMessage.user('Hi')]).toList(),
      throwsA(
        isA<q.QvacException>().having(
          (e) => e.message,
          'message',
          'WHISPER_TINY is a whisper model; this needs a chat model.',
        ),
      ),
    );
    expect(() => provider.createMediaModel(), throwsUnsupportedError);
    final withTools = provider.createChatModel(
      tools: [Tool<Map<String, dynamic>>(name: 'noop', description: 'Nothing.', onCall: (_) => null)],
    );
    await expectLater(
      withTools.sendStream([ChatMessage.user('Hi')], outputSchema: S.object()).toList(),
      throwsA(isA<ArgumentError>()),
    );
  });

  test('listModels lists the registry chat and embeddings models, offline', () async {
    final models = await QvacProvider(session: sessionFor(FakeWorker())).listModels().toList();
    expect(models.map((m) => m.name), containsAll(['QWEN3_600M_INST_Q4', 'EMBEDDINGGEMMA_300M_Q4_0']));
    expect(models.map((m) => m.name), isNot(contains('WHISPER_TINY')));
    expect(models.every((m) => m.providerName == 'qvac'), isTrue);
  });
}
