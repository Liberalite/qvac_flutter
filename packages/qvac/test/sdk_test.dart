// The typed SDK layer: every JS-named function against a scripted worker.
// Payloads are checked against the shapes @qvac/sdk 0.26.0 sends (its dist),
// replies against contract/0.26.0/schema.json.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:qvac/qvac.dart';
import 'package:test/test.dart';

import 'scripted_transport.dart';

const _uuid = r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$';

Map<String, Object?> _completionFrame(List<Map<String, Object?>> events) => {
  'type': 'completionStream',
  'events': events,
};

void main() {
  test('a history carries tool calls and tool results in the contract shape', () {
    const call = {
      'id': 't1',
      'name': 'get_weather',
      'arguments': {'city': 'Tokyo'},
    };
    expect(const ChatMessage.user('Weather?').toJson(), {'role': 'user', 'content': 'Weather?'});
    expect(const ChatMessage.assistant('', toolCalls: [call]).toJson(), {
      'role': 'assistant',
      'content': '',
      'toolCalls': [call],
    });
    expect(const ChatMessage.tool('{"temp":21}', toolCallId: 't1', toolName: 'get_weather').toJson(), {
      'role': 'tool',
      'content': '{"temp":21}',
      'toolCallId': 't1',
      'toolName': 'get_weather',
    });
  });

  group('completion', () {
    List<Map<String, Object?>> script() => [
      _completionFrame([
        {'type': 'thinkingDelta', 'seq': 0, 'text': 'hmm'},
        {'type': 'contentDelta', 'seq': 1, 'text': 'Hel'},
      ]),
      _completionFrame([
        {'type': 'contentDelta', 'seq': 2, 'text': 'lo'},
        {
          'type': 'toolCall',
          'seq': 3,
          'call': {
            'id': 't1',
            'name': 'get_weather',
            'arguments': {'city': 'Tokyo'},
          },
        },
        {
          'type': 'completionStats',
          'seq': 4,
          'stats': {'tokensPerSecond': 140.5, 'timeToFirstToken': 39, 'generatedTokens': 2, 'backendDevice': 'gpu'},
        },
        {
          'type': 'completionDone',
          'seq': 5,
          'stopReason': 'eos',
          'raw': {'fullText': '<think>hmm</think>Hello'},
        },
      ]),
    ];

    test('streams events and folds them into the JS CompletionFinal', () async {
      final t = ScriptedTransport(frames: (_) => script());
      final run = QvacClient(t).completion(
        modelId: 'm1',
        history: [const ChatMessage.user('hi')],
        captureThinking: true,
        generationParams: {'temperature': 0},
      );
      expect(run.requestId, matches(RegExp(_uuid)));
      final events = await run.events.toList();
      final sent = t.sent.single;
      expect(sent, containsPair('type', 'completionStream'));
      expect(sent, containsPair('requestId', run.requestId));
      expect(sent, containsPair('stream', true));
      expect(sent, containsPair('captureThinking', true));
      expect(sent['history'], [
        {'role': 'user', 'content': 'hi'},
      ]);
      expect(events.map((e) => e.type), contains(CompletionEventType.toolCall));

      final done = await run.result;
      expect(done.contentText, 'Hello');
      expect(done.thinkingText, 'hmm');
      expect(done.toolCalls.single['name'], 'get_weather');
      expect(done.stats?.tokensPerSecond, 140.5);
      expect(done.stats?.generatedTokens, 2);
      expect(done.stats?.backendDevice, 'gpu');
      expect(done.stopReason, 'eos');
      expect(done.fullText, '<think>hmm</think>Hello');
    });

    test('awaiting result alone runs the call; events wait for a later listener', () async {
      final t = ScriptedTransport(frames: (_) => script());
      final run = QvacClient(t).completion(modelId: 'm1', history: [const ChatMessage.user('hi')]);
      expect(t.sent, isEmpty, reason: 'nothing is sent before anyone asks');
      expect((await run.result).contentText, 'Hello');
      final late = await run.toList();
      expect(late.where((e) => e.type == CompletionEventType.contentDelta).map((e) => e.text).join(), 'Hello');
    });

    test('a completionDone with stopReason error fails the stream and the result', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          _completionFrame([
            {
              'type': 'completionDone',
              'seq': 0,
              'stopReason': 'error',
              'error': {'message': 'context overflow'},
            },
          ]),
        ],
      );
      final run = QvacClient(t).completion(modelId: 'm1', history: const []);
      await expectLater(run.toList(), throwsA(isA<QvacException>().having((e) => e.code, 'code', 'COMPLETION_FAILED')));
      await expectLater(
        run.result,
        throwsA(
          isA<QvacException>()
              .having((e) => e.message, 'message', 'The model could not finish its answer. Try again.')
              .having((e) => '${e.details['reason']}', 'reason', contains('overflow')),
        ),
      );
    });

    test('cancelling a quiet run returns at once; result says CANCELLED', () async {
      final t = ScriptedTransport(frames: (_) => null);
      final run = QvacClient(t).completion(modelId: 'm1', history: const []);
      final sub = run.listen((_) {});
      await Future<void>.delayed(Duration.zero);
      await sub.cancel().timeout(const Duration(milliseconds: 200));
      expect(t.cancelled, 1);
      await expectLater(run.result, throwsA(isA<QvacException>().having((e) => e.code, 'code', 'CANCELLED')));
    });

    test('a stream that ends before its last frame fails with STREAM_ENDED', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          _completionFrame([
            {'type': 'contentDelta', 'seq': 0, 'text': 'cut'},
          ]),
        ],
      );
      final run = QvacClient(t).completion(modelId: 'm1', history: const []);
      await expectLater(run.result, throwsA(isA<QvacException>().having((e) => e.code, 'code', 'STREAM_ENDED')));
    });

    test('complete() returns the content text', () async {
      final t = ScriptedTransport(frames: (_) => script());
      expect(await QvacClient(t).complete(modelId: 'm1', history: const []), 'Hello');
    });
  });

  group('embed', () {
    test('embed sends one text and returns one vector with stats', () async {
      final t = ScriptedTransport(
        reply: (_) => {
          'type': 'embed',
          'success': true,
          'embedding': [0.5, 1, -2],
          'stats': {'totalTokens': 3},
        },
      );
      final r = await QvacClient(t).embed(modelId: 'e1', text: 'hello');
      expect(t.sent.single, containsPair('text', 'hello'));
      expect(t.sent.single, containsPair('type', 'embed'));
      expect(r.embedding, [0.5, 1.0, -2.0]);
      expect(r.stats?['totalTokens'], 3);
    });

    test('embedBatch sends inputs and returns one vector per input', () async {
      final t = ScriptedTransport(
        reply: (_) => {
          'type': 'embedBatch',
          'success': true,
          'embedding': [
            [1, 0],
            [0, 1],
          ],
        },
      );
      final r = await QvacClient(t).embedBatch(modelId: 'e1', inputs: ['a', 'b']);
      expect(t.sent.single['inputs'], ['a', 'b']);
      expect(r.embedding, [
        [1.0, 0.0],
        [0.0, 1.0],
      ]);
    });

    test('a failed embed says why', () async {
      final t = ScriptedTransport(reply: (_) => {'type': 'embed', 'success': false, 'error': 'not an embedding model'});
      await expectLater(
        QvacClient(t).embed(modelId: 'e1', text: 'x'),
        throwsA(
          isA<QvacException>()
              .having((e) => e.code, 'code', 'EMBED_FAILED')
              .having((e) => e.details['error'], 'worker error', 'not an embedding model'),
        ),
      );
    });
  });

  group('transcribe', () {
    test('a file path goes as filePath; text frames join; stats from done', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {'type': 'transcribe', 'text': ' The quick'},
          {'type': 'transcribe', 'text': ' brown fox.'},
          {
            'type': 'transcribe',
            'done': true,
            'stats': {'realTimeFactor': 0.05},
          },
        ],
      );
      final r = await QvacClient(
        t,
      ).transcribe(modelId: 'w1', audioChunk: const QvacMedia.file('/a.wav'), prompt: 'animals');
      expect(t.sent.single['audioChunk'], {'type': 'filePath', 'value': '/a.wav'});
      expect(t.sent.single['prompt'], 'animals');
      expect(t.sent.single.containsKey('metadata'), isFalse);
      expect(r.text, ' The quick brown fox.');
      expect(r.stats?['realTimeFactor'], 0.05);
    });

    test('bytes go base64; metadata returns segments; an error frame fails', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {
            'type': 'transcribe',
            'segment': {'text': 'hi', 'startMs': 0, 'endMs': 400, 'append': false, 'id': 0},
          },
          {'type': 'transcribe', 'done': true},
        ],
      );
      final r = await QvacClient(t).transcribe(modelId: 'w1', audioChunk: QvacMedia.bytes([1, 2, 3]), metadata: true);
      expect(t.sent.single['audioChunk'], {
        'type': 'base64',
        'value': base64Encode([1, 2, 3]),
      });
      expect(t.sent.single['metadata'], true);
      expect(r.segments.single.text, 'hi');
      expect(r.segments.single.endMs, 400);

      final bad = ScriptedTransport(
        frames: (_) => [
          {'type': 'transcribe', 'error': 'bad audio'},
        ],
      );
      await expectLater(
        QvacClient(bad).transcribe(modelId: 'w1', audioChunk: const QvacMedia.file('/x')),
        throwsA(isA<QvacException>().having((e) => e.code, 'code', 'TRANSCRIPTION_FAILED')),
      );
    });

    test('transcribeStream: cancelling while the worker is quiet returns at once', () async {
      final t = ScriptedTransport();
      final audio = StreamController<List<int>>();
      final sub = QvacClient(t).transcribeStream(modelId: 'w1', audio: audio.stream).listen((_) {});
      await Future<void>.delayed(Duration.zero);
      audio.add([1, 2]);
      await Future<void>.delayed(Duration.zero);
      expect(t.upstream, [
        [1, 2],
      ]);
      await sub.cancel().timeout(const Duration(milliseconds: 200));
      expect(t.cancelled, 1);
      await audio.close();
    });
  });

  group('translate', () {
    test('one text streams tokens; the result joins them', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {'type': 'translate', 'token': 'Hola'},
          {'type': 'translate', 'token': ' mundo'},
          {
            'type': 'translate',
            'token': '',
            'done': true,
            'stats': {'tokensPerSecond': 80},
          },
        ],
      );
      final run = QvacClient(t).translate(modelId: 'l1', modelType: 'llm', text: 'Hello world', from: 'en', to: 'es');
      expect(await run.tokenStream.toList(), ['Hola', ' mundo']);
      expect(await run.text, 'Hola mundo');
      expect((await run.result).stats?['tokensPerSecond'], 80);
      expect(t.sent.single, containsPair('stream', true));
      expect(t.sent.single, containsPair('modelType', 'llm'));
      expect(t.sent.single, containsPair('from', 'en'));
      expect(t.sent.single, containsPair('to', 'es'));
    });

    test('a batch asks for whole translations, one per input', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {'type': 'translate', 'token': 'Hola'},
          {'type': 'translate', 'token': 'Adiós'},
          {'type': 'translate', 'token': '', 'done': true},
        ],
      );
      final run = QvacClient(t).translate(modelId: 'n1', modelType: 'nmt', texts: ['Hello', 'Goodbye']);
      expect(await run.translations, ['Hola', 'Adiós']);
      expect(await run.text, 'Hola\nAdiós');
      expect(t.sent.single['stream'], false);
      expect(t.sent.single['text'], ['Hello', 'Goodbye']);
    });

    test('an NMT model takes no languages or context', () {
      final c = QvacClient(ScriptedTransport());
      expect(() => c.translate(modelId: 't', modelType: 'nmt', text: 'hi', to: 'es'), throwsArgumentError);
      expect(
        () => c.translate(modelId: 't', modelType: 'nmtcpp-translation', texts: ['hi'], from: 'en'),
        throwsArgumentError,
      );
    });

    test('needs exactly one of text or texts', () {
      final c = QvacClient(ScriptedTransport());
      expect(() => c.translate(modelId: 'x', modelType: 'llm'), throwsArgumentError);
      expect(() => c.translate(modelId: 'x', modelType: 'llm', text: 'a', texts: ['b']), throwsArgumentError);
    });
  });

  group('textToSpeech', () {
    String pcm(List<int> samples) {
      final b = ByteData(samples.length * 2);
      for (var i = 0; i < samples.length; i++) {
        b.setInt16(i * 2, samples[i], Endian.little);
      }
      return base64Encode(b.buffer.asUint8List());
    }

    test('streams chunks and returns all the audio with its rate, as WAV too', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {
            'type': 'textToSpeech',
            'buffer': <int>[],
            'pcm': pcm([1, -1]),
            'sampleRate': 24000,
            'done': false,
          },
          {
            'type': 'textToSpeech',
            'buffer': <int>[],
            'pcm': pcm([300]),
            'done': false,
          },
          {
            'type': 'textToSpeech',
            'buffer': <int>[],
            'done': true,
            'stats': {'realTimeFactor': 0.1},
          },
        ],
      );
      final run = QvacClient(t).textToSpeech(modelId: 's1', text: 'Hello.', voice: 'F1');
      final chunks = await run.chunkStream.toList();
      expect(chunks.map((c) => c.samples.toList()), [
        [1, -1],
        [300],
      ]);
      expect(chunks.last.sampleRate, 24000, reason: 'the rate carries forward');
      final speech = await run.result;
      expect(speech.samples.toList(), [1, -1, 300]);
      expect(speech.sampleRate, 24000);
      expect(speech.seconds, closeTo(3 / 24000, 1e-9));
      expect(speech.stats?['realTimeFactor'], 0.1);
      final wav = speech.toWav();
      expect(String.fromCharCodes(wav.sublist(0, 4)), 'RIFF');
      expect(ByteData.sublistView(wav).getUint32(24, Endian.little), 24000);
      expect(wav.length, 44 + 6);
      expect(t.sent.single, containsPair('type', 'textToSpeech'));
      expect(t.sent.single, containsPair('voice', 'F1'));
      expect(t.sent.single, containsPair('inputType', 'text'));
    });
  });

  group('ocr', () {
    test('streams blocks and returns them all; paragraph goes in options', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {
            'type': 'ocrStream',
            'blocks': [
              {
                'text': 'Hello',
                'bbox': [0, 0, 10, 4],
                'confidence': 0.98,
              },
            ],
          },
          {
            'type': 'ocrStream',
            'blocks': [
              {'text': 'World'},
            ],
          },
          {
            'type': 'ocrStream',
            'done': true,
            'stats': {'totalTime': 120},
          },
        ],
      );
      final run = QvacClient(t).ocr(modelId: 'o1', image: const QvacMedia.file('/img.png'), paragraph: true);
      expect((await run.blockStream.toList()).length, 2);
      final r = await run.result;
      expect(r.text, 'Hello\nWorld');
      expect(r.blocks.first.bbox, [0.0, 0.0, 10.0, 4.0]);
      expect(r.blocks.first.confidence, 0.98);
      expect(r.stats?['totalTime'], 120);
      expect(t.sent.single['image'], {'type': 'filePath', 'value': '/img.png'});
      expect(t.sent.single['options'], {'paragraph': true});
    });
  });

  group('diffusion', () {
    test('streams progress ticks and decodes the images', () async {
      final png = [0x89, 0x50, 0x4e, 0x47];
      final t = ScriptedTransport(
        frames: (_) => [
          {'type': 'diffusionStream', 'step': 1, 'totalSteps': 2, 'elapsedMs': 100},
          {'type': 'diffusionStream', 'step': 2, 'totalSteps': 2, 'elapsedMs': 210},
          {'type': 'diffusionStream', 'data': base64Encode(png), 'outputIndex': 0},
          {
            'type': 'diffusionStream',
            'done': true,
            'stats': {'seed': 42},
          },
        ],
      );
      final run = QvacClient(
        t,
      ).diffusion(modelId: 'd1', prompt: 'a fox', width: 512, height: 512, steps: 2, initImage: [1, 2]);
      final ticks = await run.progressStream.toList();
      expect(ticks.map((x) => '${x.step}/${x.totalSteps}'), ['1/2', '2/2']);
      final outputs = await run.outputs;
      expect(outputs.single, png);
      expect((await run.result).stats?['seed'], 42);
      expect(t.sent.single, containsPair('initImage', base64Encode([1, 2])));
      expect(t.sent.single, containsPair('width', 512));
    });
  });

  group('finetune', () {
    test('a run streams progress and ends with the finetune frame', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {'type': 'finetune:progress', 'modelId': 'm1', 'isTrain': true, 'loss': 1.5, 'globalSteps': 1},
          {'type': 'finetune:progress', 'modelId': 'm1', 'isTrain': true, 'loss': 1.2, 'globalSteps': 2},
          {
            'type': 'finetune',
            'status': 'COMPLETED',
            'stats': {'globalSteps': 2, 'epochsCompleted': 1},
          },
        ],
      );
      final run = QvacClient(t).finetune(
        modelId: 'm1',
        options: FinetuneOptions(
          trainDatasetDir: '/data/train',
          outputParametersDir: '/out/lora',
          validation: FinetuneValidation.split(0.05),
          numberOfEpochs: 1,
        ),
      );
      final losses = await run.progressStream.map((p) => p.loss).toList();
      expect(losses, [1.5, 1.2]);
      expect((await run.result).status, 'COMPLETED');
      final sent = t.sent.single;
      expect(sent['withProgress'], true);
      expect(sent['options'], {
        'trainDatasetDir': '/data/train',
        'outputParametersDir': '/out/lora',
        'validation': {'type': 'split', 'fraction': 0.05},
        'numberOfEpochs': 1,
      });
    });

    test('pause is one request and reply, with no progress', () async {
      final t = ScriptedTransport(reply: (_) => {'type': 'finetune', 'status': 'PAUSED'});
      final run = QvacClient(t).finetune(modelId: 'm1', operation: 'pause');
      expect(await run.toList(), isEmpty);
      expect((await run.result).status, 'PAUSED');
      expect(t.sent.single['operation'], 'pause');
      expect(t.sent.single.containsKey('withProgress'), isFalse);
    });
  });

  group('vector index', () {
    test('create, add, search, contains, remove, write, dispose', () async {
      final t = ScriptedTransport(
        reply: (p) => switch (p['operation']) {
          'create' => {
            'type': 'vectorIndex',
            'operation': 'create',
            'indexId': 'ix1',
            'dim': 2,
            'storage': 'f32',
            'length': 0,
          },
          'add' => {'type': 'vectorIndex', 'operation': 'add', 'length': 2},
          'search' => {
            'type': 'vectorIndex',
            'operation': 'search',
            'results': [
              [
                {'id': '1', 'score': 0.9},
                {'id': '2', 'score': 0.1},
              ],
            ],
          },
          'contains' => {
            'type': 'vectorIndex',
            'operation': 'contains',
            'present': [true, false],
          },
          'remove' => {
            'type': 'vectorIndex',
            'operation': 'remove',
            'removed': [true],
            'length': 1,
          },
          'write' => {'type': 'vectorIndex', 'operation': 'write', 'path': '/abs/ix.qvi'},
          'dispose' => {'type': 'vectorIndex', 'operation': 'dispose', 'disposed': true},
          _ => throw StateError('unexpected ${p['operation']}'),
        },
      );
      final client = QvacClient(t);
      final index = await client.createVectorIndex(dim: 2, storage: QvacVectorIndexStorage.F32);
      expect(t.sent.last, containsPair('storage', 'f32'));
      expect(index.dim, 2);
      expect(
        await index.add(
          ids: ['1', 2],
          vectors: [
            [1, 0],
            [0, 1],
          ],
        ),
        2,
      );
      expect(index.length, 2);
      final hits = await index.search(query: [1, 0], k: 2);
      expect(hits.first.id, '1');
      expect(hits.first.score, 0.9);
      expect(t.sent.last['queries'], [
        [1.0, 0.0],
      ]);
      expect(await index.contains(['1', '9']), [true, false]);
      expect(await index.remove(['2']), [true]);
      expect(index.length, 1);
      expect(await index.write('ix.qvi'), '/abs/ix.qvi');
      await index.dispose();
      await index.dispose(); // safe twice: one request only
      expect(t.sent.where((p) => p['operation'] == 'dispose'), hasLength(1));
      expect(() => index.search(query: [1, 0, 0], k: 1), throwsArgumentError);
    });

    test('create defaults to TurboVec 4-bit, as the JS SDK does', () async {
      final t = ScriptedTransport(
        reply: (_) => {'type': 'vectorIndex', 'operation': 'create', 'indexId': 'i', 'dim': 8, 'length': 0},
      );
      await QvacClient(t).createVectorIndex(dim: 8);
      expect(t.sent.single['storage'], 'turbovec-q4');
    });
  });

  group('models and registry', () {
    final entry = {
      'name': 'WHISPER_TINY',
      'registryPath': 'qvac_models_compiled/whisper/ggml-tiny.bin',
      'registrySource': 's3',
      'blobCoreKey': 'abc',
      'blobBlockOffset': 1,
      'blobBlockLength': 2,
      'blobByteOffset': 3,
      'modelId': 'ggml-tiny.bin',
      'addon': 'whisper',
      'expectedSize': 77691713,
      'sha256Checksum': 'f' * 64,
      'engine': 'whispercpp-transcription',
      'quantization': '',
      'params': '39M',
    };

    test('registry entries become QvacModel with a registry:// source', () async {
      final t = ScriptedTransport(
        reply: (p) => switch (p['type']) {
          'modelRegistryList' => {
            'type': 'modelRegistryList',
            'success': true,
            'models': [entry],
          },
          'modelRegistrySearch' => {
            'type': 'modelRegistrySearch',
            'success': true,
            'models': [entry],
          },
          'modelRegistryGetModel' => {'type': 'modelRegistryGetModel', 'success': true, 'model': entry},
          _ => throw StateError('unexpected'),
        },
      );
      final client = QvacClient(t);
      final all = await client.modelRegistryList();
      expect(all.single.src, 'registry://s3/qvac_models_compiled/whisper/ggml-tiny.bin');
      expect(all.single.engine, ModelType.whisper);
      expect(all.single.expectedSize, 77691713);
      final found = await client.modelRegistrySearch(filter: 'tiny', addon: 'whisper');
      expect(t.sent[1], containsPair('filter', 'tiny'));
      expect(t.sent[1], containsPair('addon', 'whisper'));
      expect(found.single.name, 'WHISPER_TINY');
      final one = await client.modelRegistryGetModel(entry['registryPath']! as String, 's3');
      expect(one.toDescriptor()['blobCoreKey'], 'abc');
    });

    test('a generated constant and its registry entry describe the same model', () {
      const m = QvacModels.WHISPER_TINY;
      final again = QvacModel.fromRegistryEntry(m.toDescriptor());
      expect(again.src, m.src);
      expect(again.sha256Checksum, m.sha256Checksum);
    });

    test('getModelInfo, downloadAsset with progress, and both cancel shapes', () async {
      final t = ScriptedTransport(
        reply: (p) => switch (p['type']) {
          'getModelInfo' => {
            'type': 'getModelInfo',
            'modelInfo': {
              'name': 'WHISPER_TINY',
              'modelId': 'ggml-tiny.bin',
              'expectedSize': 10,
              'sha256Checksum': 'x',
              'addon': 'whisper',
              'isCached': true,
              'isLoaded': false,
              'cacheFiles': <Object?>[],
            },
          },
          'cancel' => {'type': 'cancel', 'success': true, 'cancelled': 1},
          _ => throw StateError('unexpected'),
        },
        frames: (_) => [
          {'type': 'modelProgress', 'downloaded': 5, 'total': 10, 'percentage': 50},
          {'type': 'downloadAsset', 'success': true, 'assetId': 'asset-1'},
        ],
      );
      final client = QvacClient(t);
      final info = await client.getModelInfo(name: 'WHISPER_TINY');
      expect(info.isCached, isTrue);
      expect(info.isLoaded, isFalse);

      final seen = <double>[];
      expect(
        await client.downloadAsset(assetSrc: 'registry://s3/x', onProgress: (p) => seen.add(p.percentage)),
        'asset-1',
      );
      expect(seen, [50]);
      expect(t.sent.last, containsPair('withProgress', true));

      await client.cancel(requestId: 'r-1');
      expect(t.sent.last, {'type': 'cancel', 'operation': 'request', 'requestId': 'r-1'});
      await client.cancel(modelId: 'm1', kind: 'completion');
      expect(t.sent.last, {'type': 'cancel', 'operation': 'broad', 'modelId': 'm1', 'kind': 'completion'});
      expect(() => client.cancel(), throwsArgumentError);
    });
  });
}
