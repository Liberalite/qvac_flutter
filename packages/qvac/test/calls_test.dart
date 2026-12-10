// The typed calls added to reach every contract method: each against a
// scripted worker. Payloads follow what @qvac/sdk 0.26.0 sends (its dist),
// replies follow contract/0.26.0/schema.json.
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:qvac/qvac.dart';
import 'package:test/test.dart';

import 'scripted_transport.dart';

const _uuid = r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$';

Matcher _code(String code) => isA<QvacException>().having((e) => e.code, 'code', code);

/// A plain sentence: no error codes, no five-digit numbers.
final _plain = isA<QvacException>().having(
  (e) => e.message,
  'message',
  allOf(isNot(matches(RegExp(r'[A-Z]{2,}_[A-Z]|\b\d{5}\b'))), endsWith('.')),
);

Map<String, Object?> _event(String id, Map<String, Object?> event) => {'id': id, 'event': event};

/// Frames for a duplex worker, sent one per microtask turn.
Stream<Map<String, Object?>> _frames(List<Map<String, Object?>> frames) async* {
  for (final f in frames) {
    await Future<void>.delayed(Duration.zero);
    yield f;
  }
}

String _b64(List<int> bytes) => base64Encode(bytes);

Uint8List _int16le(List<int> samples) {
  final b = ByteData(samples.length * 2);
  for (var i = 0; i < samples.length; i++) {
    b.setInt16(i * 2, samples[i], Endian.little);
  }
  return b.buffer.asUint8List();
}

void main() {
  // ------------------------------------------------------------------ text

  group('batchCompletion', () {
    List<Map<String, Object?>> script() => [
      {
        'type': 'batchCompletionStream',
        'ids': ['a', 'b'],
        'events': [
          _event('a', {'type': 'contentDelta', 'seq': 0, 'text': 'Hel'}),
          _event('b', {'type': 'contentDelta', 'seq': 0, 'text': 'Bon'}),
        ],
      },
      {
        'type': 'batchCompletionStream',
        'events': [
          _event('a', {'type': 'contentDelta', 'seq': 1, 'text': 'lo'}),
          _event('b', {'type': 'contentDelta', 'seq': 1, 'text': 'jour'}),
          _event('a', {'type': 'completionDone', 'seq': 2, 'stopReason': 'eos'}),
          _event('b', {'type': 'completionDone', 'seq': 2, 'stopReason': 'length'}),
        ],
        'stats': {'avgConcurrentSeq': 2, 'generatedTokens': 4, 'tokensPerSecond': 90.5},
        'done': true,
      },
    ];

    test('streams tagged events and folds one CompletionFinal per prompt, in order', () async {
      final t = ScriptedTransport(frames: (_) => script());
      final run = QvacClient(t).batchCompletion(
        modelId: 'm1',
        prompts: const [
          BatchPrompt(id: 'a', history: [ChatMessage.user('hi')]),
          BatchPrompt(id: 'b', history: [ChatMessage.user('salut')], generationParams: {'temperature': 0}),
        ],
        captureThinking: true,
      );
      expect(run.requestId, matches(RegExp(_uuid)));
      final events = await run.events.toList();
      expect(events, hasLength(6));
      expect(events.where((e) => e.id == 'b').map((e) => e.event.text).join(), 'Bonjour');

      final sent = t.sent.single;
      expect(sent['type'], 'batchCompletionStream');
      expect(sent['stream'], true);
      expect(sent['captureThinking'], true);
      expect(sent['requestId'], run.requestId);
      expect(sent['prompts'], [
        {
          'id': 'a',
          'history': [
            {'role': 'user', 'content': 'hi'},
          ],
        },
        {
          'id': 'b',
          'history': [
            {'role': 'user', 'content': 'salut'},
          ],
          'generationParams': {'temperature': 0},
        },
      ]);

      expect(await run.ids, ['a', 'b']);
      final results = await run.results;
      expect(results.map((r) => r.id), ['a', 'b']);
      expect(results.map((r) => r.completion.contentText), ['Hello', 'Bonjour']);
      expect(results.last.completion.stopReason, 'length');
      expect((await run.stats)?.tokensPerSecond, 90.5);
      expect((await run.byId('b')).contentText, 'Bonjour');
    });

    test('one failed prompt fails results, the others still answer by id', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {
            'type': 'batchCompletionStream',
            'ids': ['a', 'b'],
            'events': [
              _event('a', {'type': 'contentDelta', 'seq': 0, 'text': 'ok'}),
              _event('a', {'type': 'completionDone', 'seq': 1, 'stopReason': 'eos'}),
              _event('b', {
                'type': 'completionDone',
                'seq': 0,
                'stopReason': 'error',
                'error': {'message': 'context overflow'},
              }),
            ],
            'done': true,
          },
        ],
      );
      final run = QvacClient(t).batchCompletion(
        modelId: 'm1',
        prompts: const [BatchPrompt(history: [])],
      );
      await expectLater(run.results, throwsA(allOf(_code('COMPLETION_FAILED'), _plain)));
      expect((await run.byId('a')).contentText, 'ok');
      await expectLater(run.byId('b'), throwsA(_code('COMPLETION_FAILED')));
      await expectLater(run.byId('zz'), throwsA(allOf(_code('BATCH_PROMPT_NOT_FOUND'), _plain)));
    });

    test('a prompt cancelled by the worker fails with CANCELLED', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {
            'type': 'batchCompletionStream',
            'ids': ['a'],
            'events': [
              _event('a', {'type': 'completionDone', 'seq': 0, 'stopReason': 'cancelled'}),
            ],
            'done': true,
          },
        ],
      );
      final run = QvacClient(t).batchCompletion(
        modelId: 'm1',
        prompts: const [BatchPrompt(history: [])],
      );
      await expectLater(run.byId('a'), throwsA(_code('CANCELLED')));
    });
  });

  group('calcTokens', () {
    test('sends the history and returns the count', () async {
      final t = ScriptedTransport(reply: (_) => {'type': 'calcTokens', 'tokens': 42});
      final n = await QvacClient(t).calcTokens(
        modelId: 'm1',
        history: const [ChatMessage.system('Be brief.'), ChatMessage.user('Hi')],
        text: 'And?',
      );
      expect(n, 42);
      expect(t.sent.single, containsPair('type', 'calcTokens'));
      expect(t.sent.single, containsPair('text', 'And?'));
      expect(t.sent.single['history'], hasLength(2));
    });

    test('needs text or a history', () {
      expect(() => QvacClient(ScriptedTransport()).calcTokens(modelId: 'm1'), throwsArgumentError);
    });

    test('a reply of the wrong type is a version mismatch, said plainly', () async {
      final t = ScriptedTransport(reply: (_) => {'type': 'heartbeat'});
      await expectLater(
        QvacClient(t).calcTokens(modelId: 'm1', text: 'x'),
        throwsA(allOf(_code('INVALID_REPLY'), _plain)),
      );
    });
  });

  group('decide', () {
    Map<String, Object?> answer() => {
      'model': 'laya-421m',
      'answers': {
        'mood': {
          'type': 'choice',
          'choice': 'happy',
          'confidence': 0.9,
          'answerConfidence': 0.8,
          'action': {'actProbability': 0.7},
          'probabilities': {'happy': 0.9, 'sad': 0.1},
        },
        'urgent': {
          'type': 'noul',
          'noul': 0.2,
          'confidence': 0.6,
          'answerConfidence': 0.5,
          'action': {'actProbability': 0.4},
        },
      },
      'usage': {
        'inputTokens': 30,
        'outputTokens': 2,
        'stateTokens': 12,
        'stateTokensDropped': 0,
        'truncated': false,
        'truncatedQuestions': <String>[],
      },
    };

    final questions = {
      'mood': DecisionQuestion.choice(instructions: 'How does the writer feel?', criteria: ['happy', 'sad']),
      'urgent': DecisionQuestion.noul(
        instructions: 'Is it urgent?',
        whenTrue: 'needs an answer today',
        labels: (trueLabel: 'urgent', falseLabel: 'can wait'),
      ),
    };

    test('one state: sends the questions, answers come back typed', () async {
      final t = ScriptedTransport(reply: (_) => {'type': 'decide', 'result': answer()});
      final results = await QvacClient(t).decide(modelId: 'd1', questions: questions, state: 'Great news!');
      final sent = t.sent.single;
      expect(sent['state'], 'Great news!');
      expect(sent.containsKey('states'), isFalse);
      expect(sent['requestId'], matches(RegExp(_uuid)));
      expect(sent['questions'], {
        'mood': {
          'type': 'choice',
          'instructions': 'How does the writer feel?',
          'criteria': ['happy', 'sad'],
        },
        'urgent': {
          'type': 'noul',
          'instructions': 'Is it urgent?',
          'criteria': {'true': 'needs an answer today'},
          'labels': {'true': 'urgent', 'false': 'can wait'},
        },
      });
      final r = results.single;
      expect(r.model, 'laya-421m');
      expect(r.answers['mood']!.choice, 'happy');
      expect(r.answers['mood']!.probabilities['sad'], 0.1);
      expect(r.answers['mood']!.actProbability, 0.7);
      expect(r.answers['urgent']!.noul, 0.2);
      expect(r.usage.inputTokens, 30);
      expect(r.usage.truncated, isFalse);
    });

    test('a batch returns one result per state, in order', () async {
      final t = ScriptedTransport(
        reply: (_) => {
          'type': 'decide',
          'result': [answer(), answer()],
        },
      );
      final results = await QvacClient(
        t,
      ).decide(modelId: 'd1', questions: questions, states: ['a', 'b'], requestId: 'r-1');
      expect(results, hasLength(2));
      expect(t.sent.single['states'], ['a', 'b']);
      expect(t.sent.single['requestId'], 'r-1');
    });

    test('a batch answered with the wrong count fails plainly', () async {
      final t = ScriptedTransport(
        reply: (_) => {
          'type': 'decide',
          'result': [answer()],
        },
      );
      await expectLater(
        QvacClient(t).decide(modelId: 'd1', questions: questions, states: ['a', 'b']),
        throwsA(allOf(_code('INVALID_REPLY'), _plain)),
      );
    });

    test('needs exactly one of state or states', () {
      final c = QvacClient(ScriptedTransport());
      expect(() => c.decide(modelId: 'd1', questions: questions), throwsArgumentError);
      expect(() => c.decide(modelId: 'd1', questions: questions, state: 'a', states: ['b']), throwsArgumentError);
    });
  });

  group('rerank', () {
    test('one score per document, in order', () async {
      final t = ScriptedTransport(
        reply: (_) => {
          'type': 'rerank',
          'scores': [0.9, -1, 0.25],
        },
      );
      final scores = await QvacClient(
        t,
      ).rerank(modelId: 'r1', query: 'fox', documents: ['a fox', 'a car', 'a dog'], requestId: 'q-1');
      expect(scores, [0.9, -1.0, 0.25]);
      expect(t.sent.single, containsPair('query', 'fox'));
      expect(t.sent.single, containsPair('requestId', 'q-1'));
    });

    test('a score count that does not match fails plainly', () async {
      final t = ScriptedTransport(
        reply: (_) => {
          'type': 'rerank',
          'scores': [0.9],
        },
      );
      await expectLater(
        QvacClient(t).rerank(modelId: 'r1', query: 'q', documents: ['a', 'b']),
        throwsA(allOf(_code('INVALID_REPLY'), _plain)),
      );
    });
  });

  group('completionOrchestrate', () {
    const weatherTool = {
      'type': 'function',
      'name': 'get_weather',
      'description': 'Weather in a city',
      'parameters': {
        'type': 'object',
        'properties': {
          'city': {'type': 'string'},
        },
        'required': ['city'],
      },
    };

    /// A worker that asks for one tool call, reads the answer from the
    /// request stream, then answers with it.
    Stream<Map<String, Object?>> worker(Map<String, Object?> payload, Stream<List<int>> up, List<String> lines) async* {
      final upLines = up.transform(utf8.decoder).transform(const LineSplitter());
      final it = StreamIterator(upLines);
      yield {
        'type': 'completionOrchestrate',
        'turn': 0,
        'events': [
          {
            'type': 'toolCall',
            'seq': 0,
            'call': {
              'id': 'c1',
              'name': 'get_weather',
              'arguments': {'city': 'Tokyo'},
            },
          },
          {'type': 'completionDone', 'seq': 1, 'stopReason': 'eos'},
        ],
      };
      yield {
        'type': 'completionOrchestrate',
        'turn': 0,
        'toolCallback': {
          'callId': 'c1',
          'name': 'get_weather',
          'arguments': {'city': 'Tokyo'},
        },
      };
      await it.moveNext();
      lines.add(it.current);
      final line = jsonDecode(it.current) as Map<String, Object?>;
      final text = switch (line['result']) {
        {'temp': final temp} => 'It is $temp C.',
        _ => 'Sorry: ${line['error']}',
      };
      yield {
        'type': 'completionOrchestrate',
        'turn': 1,
        'events': [
          {'type': 'contentDelta', 'seq': 0, 'text': text},
          {'type': 'completionDone', 'seq': 1, 'stopReason': 'eos'},
        ],
      };
      yield {'type': 'completionOrchestrate', 'done': true};
      await it.cancel();
    }

    test('the worker runs the loop; the handler answers the tool call', () async {
      final lines = <String>[];
      final t = ScriptedTransport(duplex: (p, up) => worker(p, up, lines));
      final run = QvacClient(t).completionOrchestrate(
        modelId: 'm1',
        history: const [ChatMessage.user('Weather in Tokyo?')],
        tools: const [weatherTool],
        toolHandlers: {
          'get_weather': (args) async => {'city': args['city'], 'temp': 21},
        },
        maxToolTurns: 4,
      );
      final events = await run.events.toList();
      expect(events.map((e) => e.type), contains(CompletionEventType.toolCall));
      final done = await run.result;
      expect(done.completion.contentText, 'It is 21 C.');
      expect(done.turns, 2);
      expect(done.reachedMaxToolTurns, isFalse);
      expect(done.toolCalls.single.name, 'get_weather');
      expect(done.toolCalls.single.result, {'city': 'Tokyo', 'temp': 21});
      expect(jsonDecode(lines.single), {
        'callId': 'c1',
        'result': {'city': 'Tokyo', 'temp': 21},
      });
      final sent = t.sent.single;
      expect(sent['type'], 'completionOrchestrate');
      expect(sent['stream'], true);
      expect(sent['maxToolTurns'], 4);
      expect(sent['tools'], [weatherTool]);
    });

    test('a tool with no handler, or a handler that throws, is reported to the model in words', () async {
      final lines = <String>[];
      final t = ScriptedTransport(duplex: (p, up) => worker(p, up, lines));
      final none = QvacClient(
        t,
      ).completionOrchestrate(modelId: 'm1', history: const [], tools: const [weatherTool], toolHandlers: const {});
      expect((await none.result).completion.contentText, 'Sorry: No tool named "get_weather" is available.');
      expect(jsonDecode(lines.single), {'callId': 'c1', 'error': 'No tool named "get_weather" is available.'});
      expect((await none.result).toolCalls.single.error, 'No tool named "get_weather" is available.');

      lines.clear();
      final failing = QvacClient(t).completionOrchestrate(
        modelId: 'm1',
        history: const [],
        tools: const [weatherTool],
        toolHandlers: {'get_weather': (_) => throw StateError('offline')},
      );
      expect((await failing.result).completion.contentText, 'Sorry: Bad state: offline');
      expect((jsonDecode(lines.single) as Map)['error'], 'Bad state: offline');
    });

    test('stopping at the turn cap is reported', () async {
      final t = ScriptedTransport(
        duplex: (_, _) => _frames([
          {'type': 'completionOrchestrate', 'done': true, 'stopReason': 'maxToolTurns'},
        ]),
      );
      final r = await QvacClient(
        t,
      ).completionOrchestrate(modelId: 'm1', history: const [], tools: const [], toolHandlers: const {}).result;
      expect(r.reachedMaxToolTurns, isTrue);
    });
  });

  // ------------------------------------------------------------- music, BCI

  group('audioGen, audioEdit, audioUnderstand', () {
    final pcm = _int16le([1, -1, 2, -2]); // two stereo frames

    List<Map<String, Object?>> genScript(String type) => [
      {
        'type': type,
        'progress': {'stage': 'lm', 'step': 1, 'total': 2},
        'done': false,
      },
      {'type': type, 'data': _b64(pcm), 'sampleRate': 48000, 'channels': 2, 'bitsPerSample': 16, 'done': false},
      {
        'type': type,
        'encoded': {'data': _b64(utf8.encode('RIFF')), 'format': 'wav', 'mimeType': 'audio/wav', 'extension': 'wav'},
        'done': false,
      },
      {
        'type': type,
        'done': true,
        'stopReason': 'completed',
        'stats': {
          'audioDurationMs': 10,
          'realTimeFactor': 0.5,
          'lrc': '[00:00.00] la',
          'metadata': {
            'caption': 'ambient',
            'lyrics': '',
            'bpm': 120,
            'keyScale': 'C minor',
            'beatsPerBar': 4,
            'vocalLanguage': 'en',
            'seed': 7,
            'codeFrames': 50,
          },
        },
        'diagnostics': {
          'selectedBackend': 'Metal',
          'selectedDevice': 'gpu',
          'graphicsApi': 'metal',
          'fallback': {'reason': 'none'},
        },
      },
    ];

    test('audioGen: progress, the PCM, the file asked for, the numbers', () async {
      final t = ScriptedTransport(frames: (p) => genScript(p['type']! as String));
      final run = QvacClient(t).audioGen(
        modelId: 'a1',
        caption: 'ambient electronic',
        duration: 10,
        seed: 7,
        sourceAudio: const QvacMedia.file('/song.wav'),
        outputFormat: QvacAudioGenOutputFormat.WAV,
        options: {'simpleMode': true},
      );
      final progress = await run.progressStream.toList();
      expect(progress.single.stage, 'lm');
      expect(progress.single.total, 2);

      final sent = t.sent.single;
      expect(sent['type'], 'audioGenStream');
      expect(sent['caption'], 'ambient electronic');
      expect(sent['duration'], 10);
      expect(sent['simpleMode'], true);
      expect(sent['outputFormat'], 'wav');
      expect(sent['sourceAudio'], {'type': 'filePath', 'value': '/song.wav'});

      final audio = await run.audio;
      expect(audio.samples, [1, -1, 2, -2]);
      expect(audio.channels, 2);
      expect(audio.seconds, closeTo(2 / 48000, 1e-9));
      final wav = ByteData.sublistView(audio.toWav());
      expect(wav.getUint16(22, Endian.little), 2, reason: 'stereo header');
      expect(wav.getUint32(28, Endian.little), 48000 * 4, reason: 'byte rate');
      expect((await run.encoded)?.extension, 'wav');
      final stats = await run.stats;
      expect(stats?.metadata?.seed, 7);
      expect(stats?.metadata?.keyScale, 'C minor');
      expect(stats?.lrc, '[00:00.00] la');
      expect((await run.diagnostics)?.selectedDevice, 'gpu');
      expect((await run.result).chunks.single, [1, -1, 2, -2]);
    });

    test('a file that could not be made fails `encoded` only', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {'type': 'audioGenStream', 'data': _b64(pcm), 'sampleRate': 48000, 'channels': 2, 'bitsPerSample': 16},
          {
            'type': 'audioGenStream',
            'encodeError': {'format': 'opus', 'details': 'no encoder'},
            'done': true,
          },
        ],
      );
      final run = QvacClient(t).audioGen(modelId: 'a1', caption: 'x', outputFormat: 'opus');
      expect((await run.audio).samples, hasLength(4));
      await expectLater(run.encoded, throwsA(allOf(_code('AUDIO_ENCODE_FAILED'), _plain)));
    });

    test('a run the worker cancelled fails with CANCELLED', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {'type': 'audioGenStream', 'done': true, 'stopReason': 'cancelled'},
        ],
      );
      await expectLater(QvacClient(t).audioGen(modelId: 'a1', caption: 'x').result, throwsA(_code('CANCELLED')));
    });

    test('audioEdit sends the operations in order', () async {
      final t = ScriptedTransport(frames: (p) => genScript(p['type']! as String));
      final run = QvacClient(t).audioEdit(
        modelId: 'a1',
        sourceAudio: QvacMedia.bytes([0, 0, 128, 63]),
        operations: [
          AudioEditOperation.flowEdit(fromCaption: 'pop song', toCaption: 'guitar pop-rock', toLyrics: 'la'),
          AudioEditOperation.repaint(caption: 'synth solo', start: 10, end: 20, mode: 'balanced'),
        ],
        seed: 22883,
      );
      expect((await run.audio).sampleRate, 48000);
      final sent = t.sent.single;
      expect(sent['type'], 'audioEditStream');
      expect(sent['sourceAudio'], {
        'type': 'base64',
        'value': _b64([0, 0, 128, 63]),
      });
      expect(sent['operations'], [
        {
          'type': 'flow-edit',
          'from': {'caption': 'pop song'},
          'to': {'caption': 'guitar pop-rock', 'lyrics': 'la'},
        },
        {'type': 'repaint', 'caption': 'synth solo', 'start': 10, 'end': 20, 'mode': 'balanced'},
      ]);
      expect(sent['seed'], 22883);
    });

    test('audioUnderstand returns the description, preferring the final one', () async {
      Map<String, Object?> desc(String caption) => {
        'caption': caption,
        'bpm': 96,
        'duration': 30.5,
        'keyScale': 'A minor',
        'timeSignature': '4/4',
        'vocalLanguage': 'en',
        'audioCodes': [1, 2, 3],
        'seed': 5,
      };
      final t = ScriptedTransport(
        frames: (_) => [
          {
            'type': 'audioUnderstand',
            'progress': {'stage': 'encode', 'step': 1, 'total': 0},
            'done': false,
          },
          {'type': 'audioUnderstand', 'understand': desc('early'), 'done': false},
          {
            'type': 'audioUnderstand',
            'done': true,
            'stats': {'understand': desc('final')},
          },
        ],
      );
      final run = QvacClient(t).audioUnderstand(modelId: 'a1', sourceAudio: const QvacMedia.file('/s.wav'), seed: 5);
      final progress = await run.progressStream.toList();
      expect(progress.single.toString(), 'encode 1');
      final d = await run.description;
      expect(d.caption, 'final');
      expect(d.bpm, 96);
      expect(d.audioCodes, [1, 2, 3]);
      expect(d.timeSignature, '4/4');
      expect(t.sent.single['sourceAudio'], {'type': 'filePath', 'value': '/s.wav'});
    });
  });

  group('bciTranscribe, bciTranscribeStream', () {
    test('bciTranscribe sends the signal and joins the text', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {'type': 'bciTranscribe', 'text': 'hello '},
          {'type': 'bciTranscribe', 'text': 'world'},
          {
            'type': 'bciTranscribe',
            'done': true,
            'stats': {'totalTime': 12},
          },
        ],
      );
      final r = await QvacClient(t).bciTranscribe(modelId: 'b1', neuralData: QvacMedia.bytes([1, 2, 3]));
      expect(r.text, 'hello world');
      expect(r.stats?['totalTime'], 12);
      expect(t.sent.single['neuralData'], {
        'type': 'base64',
        'value': _b64([1, 2, 3]),
      });
      expect(t.sent.single.containsKey('metadata'), isFalse);
    });

    test('with metadata the segments come back and the text joins them', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {
            'type': 'bciTranscribe',
            'segment': {'text': 'hi', 'startMs': 0, 'endMs': 200, 'append': false, 'id': 0},
          },
          {'type': 'bciTranscribe', 'done': true},
        ],
      );
      final r = await QvacClient(
        t,
      ).bciTranscribe(modelId: 'b1', neuralData: const QvacMedia.file('/n.bin'), metadata: true, requestId: 'b-1');
      expect(r.text, 'hi');
      expect(r.segments.single.endMs, 200);
      expect(t.sent.single['metadata'], true);
      expect(t.sent.single['requestId'], 'b-1');
    });

    test('an in-band error fails with a plain sentence', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {'type': 'bciTranscribe', 'error': 'bad signal'},
        ],
      );
      await expectLater(
        QvacClient(t).bciTranscribe(modelId: 'b1', neuralData: const QvacMedia.file('/n.bin')),
        throwsA(allOf(_code('TRANSCRIPTION_FAILED'), _plain)),
      );
    });

    test('bciTranscribeStream sends the signal up and yields each update', () async {
      final up = <List<int>>[];
      final t = ScriptedTransport(
        duplex: (_, upstream) {
          upstream.listen(up.add);
          return _frames([
            {'type': 'bciTranscribeStream', 'text': 'the'},
            {'type': 'bciTranscribeStream', 'text': '  '},
            {
              'type': 'bciTranscribeStream',
              'text': ' fox',
              'segment': {'text': ' fox', 'startMs': 0, 'endMs': 1, 'append': true, 'id': 1, 'windowStartTimestep': 4},
            },
            {'type': 'bciTranscribeStream', 'done': true},
          ]);
        },
      );
      final updates = await QvacClient(t)
          .bciTranscribeStream(
            modelId: 'b1',
            neuralData: Stream.fromIterable([
              [1, 2],
              [3],
            ]),
            windowTimesteps: 64,
            emit: 'delta',
          )
          .toList();
      expect(updates.map((u) => u.text), ['the', ' fox']);
      expect(t.sent.single['streamOpts'], {'windowTimesteps': 64, 'emit': 'delta'});
      expect(up, [
        [1, 2],
        [3],
      ]);

      final segments = await QvacClient(
        t,
      ).bciTranscribeStream(modelId: 'b1', neuralData: const Stream.empty(), metadata: true).toList();
      expect(segments.single.segment?.raw['windowStartTimestep'], 4);
      expect(segments.single.text, ' fox');
    });
  });

  // ----------------------------------------------------------------- vision

  group('classify, estimateDisparity, upscale, video, world', () {
    test('classify sends the image and returns typed results', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {
            'type': 'classify',
            'results': [
              {'label': 'cat', 'confidence': 0.75},
              {'label': 'dog', 'confidence': 0.25},
            ],
            'done': true,
          },
        ],
      );
      final r = await QvacClient(t).classify(modelId: 'c1', image: [1, 2, 3], topK: 2);
      expect(r.map((c) => c.label), ['cat', 'dog']);
      expect(r.first.confidence, 0.75);
      expect(t.sent.single['image'], _b64([1, 2, 3]));
      expect(t.sent.single['topK'], 2);
    });

    test('estimateDisparity decodes the float map', () async {
      final floats = ByteData(8)
        ..setFloat32(0, 1.5, Endian.little)
        ..setFloat32(4, -2, Endian.little);
      final t = ScriptedTransport(
        reply: (_) => {
          'type': 'estimateDisparity',
          'width': 2,
          'height': 1,
          'disparity': _b64(floats.buffer.asUint8List()),
          'stats': {'totalTime': 9, 'backendId': 1},
        },
      );
      final map = await QvacClient(t).estimateDisparity(modelId: 's1', left: [1], right: [2], width: 2, height: 1);
      expect(map.disparity, [1.5, -2.0]);
      expect(map.at(1, 0), -2.0);
      expect(map.stats?.totalTime, 9);
      expect(t.sent.single['left'], _b64([1]));
    });

    test('estimateDisparity rejects a map of the wrong size, plainly', () async {
      final t = ScriptedTransport(
        reply: (_) => {
          'type': 'estimateDisparity',
          'width': 4,
          'height': 4,
          'disparity': _b64([0, 0, 0, 0]),
        },
      );
      await expectLater(
        QvacClient(t).estimateDisparity(modelId: 's1', left: [1], right: [2]),
        throwsA(allOf(_code('INVALID_REPLY'), _plain)),
      );
    });

    test('upscale streams each image and the numbers', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {
            'type': 'upscaleStream',
            'data': _b64([9, 9]),
            'outputIndex': 0,
          },
          {
            'type': 'upscaleStream',
            'done': true,
            'stats': {'width': 512, 'height': 512, 'repeats': 1, 'backendDevice': 'gpu'},
          },
        ],
      );
      final run = QvacClient(t).upscale(modelId: 'u1', image: [1], repeats: 1);
      expect(await run.toList(), [
        [9, 9],
      ]);
      expect((await run.outputs).single, [9, 9]);
      expect((await run.stats)?.width, 512);
      expect(t.sent.single['repeats'], 1);
    });

    test('video sends the request and folds ticks and files', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {'type': 'videoStream', 'step': 1, 'totalSteps': 2, 'elapsedMs': 10},
          {'type': 'videoStream', 'step': 2, 'totalSteps': 2, 'elapsedMs': 20},
          {
            'type': 'videoStream',
            'data': _b64([1, 2]),
            'outputIndex': 0,
          },
          {
            'type': 'videoStream',
            'done': true,
            'stats': {'videoFrames': 17, 'fps': 16, 'hasAudio': false},
          },
        ],
      );
      final run = QvacClient(t).video(
        modelId: 'v1',
        prompt: 'a cat surfing',
        mode: 'img2vid',
        initImage: [7],
        videoFrames: 17,
        fps: 16,
        options: {'flowShift': 3},
      );
      final ticks = await run.progressStream.toList();
      expect(ticks.map((t) => t.step), [1, 2]);
      expect((await run.outputs).single, [1, 2]);
      expect((await run.stats)?.videoFrames, 17);
      final sent = t.sent.single;
      expect(sent['mode'], 'img2vid');
      expect(sent['initImage'], _b64([7]));
      expect(sent['flowShift'], 3);
    });

    test('worldCreateScene returns the pack when asked for, and says when it is missing', () async {
      final t = ScriptedTransport(
        frames: (p) => [
          if (p['returnPack'] == true)
            {
              'type': 'worldSceneStream',
              'data': _b64([5]),
            },
          {
            'type': 'worldSceneStream',
            'done': true,
            'stats': {'sceneCreateMs': 800, 'width': 640, 'height': 352},
          },
        ],
      );
      final c = QvacClient(t);
      final scene = await c.worldCreateScene(modelId: 'w1', prompt: 'a path', image: [1], returnPack: true);
      expect(scene.scene, [5]);
      expect(scene.stats?.sceneCreateMs, 800);
      final plain = await c.worldCreateScene(modelId: 'w1', prompt: 'a path', image: [1]);
      expect(plain.scene, isNull);
      expect(t.sent.last.containsKey('returnPack'), isFalse);

      final missing = ScriptedTransport(
        frames: (_) => [
          {'type': 'worldSceneStream', 'done': true},
        ],
      );
      await expectLater(
        QvacClient(missing).worldCreateScene(modelId: 'w1', prompt: 'p', image: [1], returnPack: true),
        throwsA(allOf(_code('INVALID_REPLY'), _plain)),
      );
    });

    test('worldStep sends the keys in contract order and streams the frames', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {
            'type': 'worldStepStream',
            'data': _b64([1]),
            'frameIndex': 0,
          },
          {
            'type': 'worldStepStream',
            'data': _b64([2]),
            'frameIndex': 1,
          },
          {'type': 'worldStepStream', 'step': 1, 'totalSteps': 2, 'elapsedMs': 1800},
          {
            'type': 'worldStepStream',
            'done': true,
            'stats': {'frames': 2, 'actionMask': 9},
          },
        ],
      );
      final run = QvacClient(t).worldStep(modelId: 'w1', keys: {WalkKey.d, WalkKey.w});
      expect(await run.frameStream.toList(), [
        [1],
        [2],
      ]);
      final r = await run.result;
      expect(r.progress.single.totalSteps, 2);
      expect(r.stats?.actionMask, 9);
      expect(t.sent.single['keys'], ['W', 'D']);
    });
  });

  // ---------------------------------------------------------------- runtime

  group('runtime', () {
    test('getLoadedModelInfo is typed, with its fit check', () async {
      final t = ScriptedTransport(
        reply: (_) => {
          'type': 'getLoadedModelInfo',
          'info': {
            'modelId': 'm1',
            'modelType': 'llamacpp-completion',
            'handlers': ['completionStream', 'calcTokens'],
            'loadedAt': 1765000000000,
            'toolDialect': 'hermes',
            'leaseCount': 1,
            'fitProbe': {'verdict': 'fits', 'pools': <Object?>[], 'models': <Object?>[]},
          },
        },
      );
      final info = await QvacClient(t).getLoadedModelInfo(modelId: 'm1');
      expect(info.modelType, 'llamacpp-completion');
      expect(info.handlers, contains('calcTokens'));
      expect(info.loadedAt, DateTime.fromMillisecondsSinceEpoch(1765000000000));
      expect(info.toolDialect, 'hermes');
      expect(info.fitProbe?.fits, isTrue);
    });

    test('getRuntimeCapabilities lists each contract', () async {
      final t = ScriptedTransport(
        reply: (_) => {
          'type': 'getRuntimeCapabilities',
          'capabilities': [
            {
              'id': 'completion',
              'version': 1,
              'operations': ['completionStream'],
              'partialOperations': <String>[],
            },
          ],
        },
      );
      final caps = await QvacClient(t).getRuntimeCapabilities();
      expect(caps.single.id, 'completion');
      expect(caps.single.operations, ['completionStream']);
    });

    test('getSystemResources says what was read and why not', () async {
      Map<String, Object?> ok(Object value) => {
        'status': 'supported',
        'value': value,
        'provenance': {'source': 'sysctl', 'scope': 'system'},
      };
      final t = ScriptedTransport(
        reply: (_) => {
          'type': 'getSystemResources',
          'capabilities': {
            'cpu': ok({
              'name': ok('Apple M5 Max'),
              'vendor': ok('Apple'),
              'architecture': ok(2),
              'physicalCores': ok(18),
              'logicalCores': ok(18),
              'performanceCores': ok(12),
              'efficiencyCores': ok(6),
              'frequencyHz': {'status': 'unavailable', 'reason': 'not exposed'},
              'cacheLineBytes': ok(128),
            }),
            'memory': {'totalBytes': ok(137438953472)},
            'gpus': ok([
              {
                'id': 'gpu0',
                'name': ok('Apple M5 Max'),
                'vendor': ok('Apple'),
                'type': ok(1),
                'driverName': {'status': 'unverified'},
                'driverVersion': {'status': 'failed', 'reason': 'no driver'},
                'drivers': {'metal': ok(true), 'vulkan': ok(false)},
                'unifiedMemory': ok(true),
                'memoryTotalBytes': ok(137438953472),
                'dedicatedMemoryTotalBytes': {'status': 'unavailable'},
              },
            ]),
          },
          'sample': {
            'sampledAt': 1765000000000,
            'cpu': ok(0.25),
            'memory': {
              'usedBytes': ok(1000),
              'totalBytes': ok(2000),
              'processUsedBytes': ok(10),
              'processAvailableBytes': {'status': 'unavailable'},
            },
            'gpus': {'status': 'unavailable', 'reason': 'no counters'},
          },
        },
      );
      final r = await QvacClient(t).getSystemResources(sample: true);
      expect(t.sent.single['sample'], true);
      expect(r.cpu.value?.name.value, 'Apple M5 Max');
      expect(r.cpu.value?.performanceCores.value, 12);
      expect(r.cpu.value?.frequencyHz.isSupported, isFalse);
      expect(r.cpu.value?.frequencyHz.reason, 'not exposed');
      expect(r.cpu.source, 'sysctl');
      expect(r.memoryTotalBytes.value, 137438953472);
      final gpu = r.gpus.value!.single;
      expect(gpu.drivers['metal']?.value, isTrue);
      expect(gpu.driverVersion.status, 'failed');
      expect(r.sample?.cpu.value, 0.25);
      expect(r.sample?.gpus.reason, 'no counters');
    });

    test('loggingStream yields typed lines', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {
            'type': 'loggingStream',
            'id': sdkAllLogId,
            'level': 'info',
            'namespace': 'sdk:server',
            'message': 'ready',
            'timestamp': 1765000000000,
          },
        ],
      );
      final lines = await QvacClient(t).loggingStream(id: sdkAllLogId).toList();
      expect(lines.single.message, 'ready');
      expect(lines.single.level, 'info');
      expect(lines.single.timestamp.millisecondsSinceEpoch, 1765000000000);
      expect(t.sent.single, {'type': 'loggingStream', 'id': '__all__'});
    });

    test('state, suspend and resume', () async {
      final t = ScriptedTransport(
        reply: (p) => switch (p['type']) {
          'state' => {'type': 'state', 'state': 'suspended'},
          final type => {'type': type},
        },
      );
      final c = QvacClient(t);
      await c.suspend();
      expect(await c.state(), LifecycleState.suspended);
      await c.resume();
      expect(t.sent.map((p) => p['type']), ['suspend', 'state', 'resume']);
    });

    test('deleteCache sends exactly one selector', () async {
      final t = ScriptedTransport(reply: (_) => {'type': 'deleteCache', 'success': true});
      final c = QvacClient(t);
      await c.deleteCache(all: true);
      await c.deleteCache(auto: true);
      await c.deleteCache(kvCacheKey: 'chat-1', modelId: 'm1');
      await c.deleteCache(modelSrc: 'registry://hf/x.gguf');
      expect(t.sent, [
        {'type': 'deleteCache', 'all': true},
        {'type': 'deleteCache', 'auto': true},
        {'type': 'deleteCache', 'kvCacheKey': 'chat-1', 'modelId': 'm1'},
        {'type': 'deleteCache', 'modelSrc': 'registry://hf/x.gguf'},
      ]);
      expect(() => c.deleteCache(), throwsArgumentError);
      expect(() => c.deleteCache(all: true, auto: true), throwsArgumentError);
    });

    test('a failed delete or cleanup reads plainly', () async {
      final t = ScriptedTransport(reply: (p) => {'type': p['type'], 'success': false, 'error': 'busy'});
      await expectLater(QvacClient(t).deleteCache(all: true), throwsA(allOf(_code('DELETE_CACHE_FAILED'), _plain)));
      await expectLater(QvacClient(t).cleanupStorage(), throwsA(allOf(_code('CLEANUP_STORAGE_FAILED'), _plain)));
    });

    test('cleanupStorage lists the store, typed', () async {
      final t = ScriptedTransport(
        reply: (_) => {
          'type': 'cleanupStorage',
          'success': true,
          'apps': [
            {
              'appName': 'my-app',
              'folder': '/x',
              'running': true,
              'current': true,
              'lastRunAt': '2026-12-09T10:00:00Z',
              'models': [
                {'model': 'qwen3.gguf', 'bytes': 382000000},
              ],
            },
          ],
          'unlinked': <Object?>[],
          'removed': <Object?>[],
          'skipped': [
            {'reason': 'running', 'appName': 'other'},
          ],
          'partials': 0,
        },
      );
      final r = await QvacClient(t).cleanupStorage();
      expect(t.sent.single, {'type': 'cleanupStorage', 'action': 'list'});
      expect(r.apps.single.models.single.bytes, 382000000);
      expect(r.apps.single.lastRunAt, DateTime.utc(2026, 12, 9, 10));
      expect(r.skipped.single.reason, 'running');
    });

    test('RPC servers: start, find, stop', () async {
      final t = ScriptedTransport(
        reply: (p) => switch (p['type']) {
          'startRpcServer' => {
            'type': 'startRpcServer',
            'serverId': 's1',
            'url': '127.0.0.1:50052',
            'rdmaCapable': false,
          },
          'discoverRpcServers' => {
            'type': 'discoverRpcServers',
            'servers': [
              {
                'url': '10.0.0.2:50052',
                'rdmaAvailable': false,
                'devices': [
                  {'index': 0, 'freeMemory': 8, 'totalMemory': 16},
                ],
              },
            ],
          },
          final type => {'type': type},
        },
      );
      final c = QvacClient(t);
      final server = await c.startRpcServer(host: '127.0.0.1', port: 50052);
      expect(server.serverId, 's1');
      expect(server.url, '127.0.0.1:50052');
      final found = await c.discoverRpcServers(topic: 'lab', timeoutMs: 100);
      expect(found.single.devices.single.totalMemory, 16);
      await c.stopRpcServer(serverId: 's1');
      expect(t.sent.last, {'type': 'stopRpcServer', 'serverId': 's1'});
      expect(t.sent.first['host'], '127.0.0.1');
    });

    test('invokePlugin returns the answer as the type asked for', () async {
      final t = ScriptedTransport(
        reply: (_) => {
          'type': 'pluginInvoke',
          'result': {'ok': true},
        },
      );
      final c = QvacClient(t);
      final r = await c.invokePlugin<Map<String, Object?>>(modelId: 'm1', handler: 'stats', params: {'x': 1});
      expect(r, {'ok': true});
      expect(t.sent.single['handler'], 'stats');
      expect(t.sent.single['params'], {'x': 1});
      await expectLater(c.invokePlugin<String>(modelId: 'm1', handler: 'stats'), throwsA(_code('INVALID_REPLY')));
    });

    test('invokePluginStream yields each piece until done', () async {
      final t = ScriptedTransport(
        frames: (_) => [
          {'type': 'pluginInvokeStream', 'result': 1},
          {'type': 'pluginInvokeStream', 'result': 2},
          {'type': 'pluginInvokeStream', 'result': null, 'done': true},
        ],
      );
      final pieces = await QvacClient(t).invokePluginStream<int>(modelId: 'm1', handler: 'count').toList();
      expect(pieces, [1, 2]);
    });
  });

  // --------------------------------------------------------------- sessions

  group('openSession', () {
    ScriptedTransport worker({bool openFails = false}) => ScriptedTransport(
      reply: (p) => switch (p['type']) {
        'openSession' when openFails => throw QvacException.fromEnvelope({
          'type': 'error',
          'name': 'SessionIdConflictError',
          'code': 'SESSION_ID_CONFLICT',
          'message': 'taken',
        }),
        'openSession' => {'type': 'openSession', 'success': true, 'sessionId': p['sessionId']},
        'closeSession' => {
          'type': 'closeSession',
          'success': true,
          'sessionId': p['sessionId'],
          'cancelled': 1,
          'releasedModels': ['m1'],
        },
        'heartbeat' => {'type': 'heartbeat', 'number': 1},
        final type => {'type': type},
      },
    );

    test('opens, stamps every call with its id, closes', () async {
      final t = worker();
      final session = QvacClient(t).openSession(name: 'harness', grant: ['completion']);
      expect(session.sessionId, matches(RegExp(_uuid)));
      await session.heartbeat();
      expect(t.sent.first, {
        'type': 'openSession',
        'sessionId': session.sessionId,
        'name': 'harness',
        'grant': ['completion'],
      });
      expect(t.sent[1], {'type': 'heartbeat', 'sessionId': session.sessionId});

      final closed = await session.close();
      expect(closed.cancelled, 1);
      expect(closed.releasedModels, ['m1']);
      expect(t.sent.last, {'type': 'closeSession', 'sessionId': session.sessionId});
      expect(session.isClosed, isTrue);
      await expectLater(session.heartbeat(), throwsA(allOf(_code('SESSION_INVALIDATED'), _plain)));
    });

    test('streams run as the session too', () async {
      final t = worker()
        ..frames = (_) => [
          {'type': 'classify', 'results': <Object?>[], 'done': true},
        ];
      final session = QvacClient(t).openSession();
      await session.classify(modelId: 'c1', image: [1]);
      expect(t.sent.last['sessionId'], session.sessionId);
      expect(t.sent.first.containsKey('name'), isFalse);
    });

    test('a session cannot open another one', () {
      final session = QvacClient(worker()).openSession();
      expect(() => session.openSession(), throwsA(allOf(_code('OWNER_ONLY'), _plain)));
    });

    test('a refused open fails every call with the worker\'s reason', () async {
      final session = QvacClient(worker(openFails: true)).openSession();
      await expectLater(session.opened, throwsA(_code('SESSION_ID_CONFLICT')));
      await expectLater(session.heartbeat(), throwsA(allOf(_code('SESSION_ID_CONFLICT'), _plain)));
    });
  });

  test('heartbeat, loadModel without progress, unloadModel', () async {
    final t = ScriptedTransport(
      reply: (p) => switch (p['type']) {
        'heartbeat' => {'type': 'heartbeat', 'number': 7},
        'loadModel' => {'type': 'loadModel', 'success': true, 'modelId': 'm9'},
        final type => {'type': type, 'success': true},
      },
    );
    final c = QvacClient(t);
    expect(await c.heartbeat(), 7);
    expect(await c.loadModel(modelSrc: '/m.gguf', modelType: ModelType.llm, modelConfig: {'ctxSize': 2048}), 'm9');
    await c.unloadModel('m9');
    expect(t.sent[1], containsPair('modelConfig', {'ctxSize': 2048}));
    expect(t.sent[1]['requestId'], matches(RegExp(_uuid)));
    expect(t.sent[1].containsKey('withProgress'), isFalse);
    expect(t.sent.last, {'type': 'unloadModel', 'modelId': 'm9'});
  });

  group('audioGenSourceFromWav', () {
    Float32List floats(QvacMedia m) {
      final b = (m as QvacBytes).bytes;
      final d = ByteData.sublistView(b);
      return Float32List.fromList([for (var i = 0; i < b.length; i += 4) d.getFloat32(i, Endian.little)]);
    }

    test('a 48 kHz stereo 16-bit WAV becomes the same samples as stereo floats', () {
      final wav = wavBytes(Int16List.fromList([16384, -16384, 32767, -32768]), 48000, channels: 2);
      expect(floats(audioGenSourceFromWav(wav)), [0.5, -0.5, 32767 / 32768, -1.0]);
    });

    test('a 24 kHz mono WAV plays on both sides at 48 kHz', () {
      final wav = wavBytes(Int16List.fromList([0, 16384, 0]), 24000);
      final f = floats(audioGenSourceFromWav(wav));
      expect(f, hasLength(6 * 2));
      expect([for (var i = 0; i < f.length; i += 2) f[i]], [0, 0.25, 0.5, 0.25, 0, 0]);
      expect([for (var i = 1; i < f.length; i += 2) f[i]], [for (var i = 0; i < f.length; i += 2) f[i]]);
    });

    test('anything else is refused in a plain sentence', () {
      expect(
        () => audioGenSourceFromWav(utf8.encode('not a wav file at all')),
        throwsA(isA<QvacException>().having((e) => e.message, 'message', contains('not a WAV file'))),
      );
      final eightBit = wavBytes(Int16List(4), 48000)..[34] = 8;
      expect(
        () => audioGenSourceFromWav(eightBit),
        throwsA(isA<QvacException>().having((e) => e.message, 'message', contains('16-bit PCM'))),
      );
    });
  });

  test('a model named only in its config loads with an empty modelSrc, as the JS SDK sends it', () async {
    // Measured 2026-12-10, QVAC 0.26.0: with no modelSrc at all the worker
    // refuses the ACE-Step load as invalid.
    final t = ScriptedTransport(reply: (p) => {'type': 'loadModel', 'success': true, 'modelId': 'music'});
    await QvacClient(
      t,
    ).loadModel(modelType: QvacModelType.audiogenGgml, modelConfig: {'vaeModelSrc': QvacModels.AUDIOGEN_VAE_BF16.src});
    expect(t.sent.single['modelSrc'], '');
  });

  test('finetune getState needs the options of the run it asks about', () {
    expect(() => QvacClient(ScriptedTransport()).finetune(modelId: 'm1', operation: 'getState'), throwsArgumentError);
  });

  test('every code these calls raise has a plain sentence', () {
    for (final code in [
      'BATCH_PROMPT_NOT_FOUND',
      'AUDIO_ENCODE_FAILED',
      'REQUEST_REJECTED_BY_POLICY',
      'DEADLINE_EXCEEDED',
      'OWNER_ONLY',
      'SESSION_NOT_OPEN',
      'SESSION_INVALIDATED',
      'SESSION_ID_CONFLICT',
      'SESSION_GRANT_INVALID',
      'CAPABILITY_NOT_GRANTED',
      'MODEL_LEASED',
      'LIFECYCLE_OPERATION_BLOCKED',
      'LIFECYCLE_SUSPEND_FAILED',
      'LIFECYCLE_RESUME_FAILED',
      'CLEANUP_STORAGE_FAILED',
      'DELETE_CACHE_FAILED',
      'INVALID_DELETE_CACHE_PARAMS',
      'RPC_SERVER_OPERATION_FAILED',
      'PLUGIN_NOT_FOUND',
      'PLUGIN_HANDLER_NOT_FOUND',
      'PLUGIN_HANDLER_TYPE_MISMATCH',
      'PLUGIN_REQUEST_VALIDATION_FAILED',
      'REQUEST_VALIDATION_FAILED',
    ]) {
      expect(plainErrorMessage(code), isNotNull, reason: code);
      expect(QvacException.plain(code), _plain, reason: code);
    }
  });
}
