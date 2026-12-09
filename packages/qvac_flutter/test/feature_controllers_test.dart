import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qvac_flutter/qvac_flutter.dart';

/// A scripted QVAC worker: [reply] answers calls, [frames] answers server and
/// duplex streams (null: stays quiet until cancelled).
class FakeWorker implements QvacTransport {
  FakeWorker({required this.reply, this.frames});
  final Map<String, Object?> Function(Map<String, Object?> p) reply;
  final List<Map<String, Object?>>? Function(Map<String, Object?> p)? frames;
  final sent = <Map<String, Object?>>[];
  final upstream = <int>[];
  var cancelled = 0;

  @override
  Future<Map<String, Object?>> call(Map<String, Object?> p) async {
    sent.add(p);
    return reply(p);
  }

  @override
  Stream<Map<String, Object?>> callStream(Map<String, Object?> p) => _script(p, null);

  @override
  Stream<Map<String, Object?>> callDuplex(Map<String, Object?> p, Stream<List<int>> up) => _script(p, up);

  Stream<Map<String, Object?>> _script(Map<String, Object?> p, Stream<List<int>>? up) {
    sent.add(p);
    final script = frames?.call(p);
    StreamSubscription<List<int>>? upSub;
    late final StreamController<Map<String, Object?>> c;
    c = StreamController(
      onListen: () {
        if (up != null) {
          // As the worker does: answer once all the audio is in.
          upSub = up.listen(upstream.addAll, onDone: () => _play(c, script));
        } else {
          _play(c, script);
        }
      },
      onCancel: () async {
        cancelled++;
        await upSub?.cancel();
      },
    );
    return c.stream;
  }

  Future<void> _play(StreamController<Map<String, Object?>> c, List<Map<String, Object?>>? script) async {
    if (script == null) return;
    for (final f in script) {
      await Future<void>.delayed(Duration.zero);
      if (c.isClosed) return;
      c.add(f);
    }
    await c.close();
  }

  @override
  Future<void> close() async {}
}

const _support = QvacSupport(level: QvacSupportLevel.measured, reason: 'test');

Map<String, Object?> _loaded(Map<String, Object?> p) => switch (p['type']) {
  'loadModel' => {'type': 'loadModel', 'success': true, 'modelId': 'id-${p['modelType']}'},
  'unloadModel' => {'type': 'unloadModel', 'success': true},
  'assessModelFit' => {'type': 'assessModelFit', 'verdict': 'fits', 'pools': <Object?>[], 'models': <Object?>[]},
  _ => throw StateError('unexpected ${p['type']}'),
};

ServerConnection _server(Future<http.Response> Function(http.Request r) handler) => ServerConnection(
  QvacServerClient(Uri.parse('http://127.0.0.1:11435/v1/'), httpClient: MockClient(handler)),
  support: const QvacSupport(level: QvacSupportLevel.unsupported, reason: 'web'),
);

http.Response _models(List<String> ids) => http.Response(
  jsonEncode({
    'object': 'list',
    'data': [
      for (final id in ids) {'id': id},
    ],
  }),
  200,
);

void main() {
  group('connectQvac', () {
    test('a device that cannot run QVAC gets the reason, never a server', () async {
      // An Android 9 phone: the app runs there, QVAC does not (API 29).
      final device = const QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm64, osVersion: '28', isPhysicalDevice: true);
      await expectLater(
        connectQvac(device: device),
        throwsA(
          isA<QvacNotSupportedException>()
              .having((e) => e.code, 'code', 'UNSUPPORTED_PLATFORM')
              .having((e) => e.support.level, 'level', QvacSupportLevel.unsupported)
              .having((e) => e.message, 'message', allOf(contains('Android 10'), isNot(contains('server')))),
        ),
      );
      await expectLater(
        connectQvac(device: const QvacDevice.web()),
        throwsA(isA<QvacNotSupportedException>().having((e) => e.message, 'message', contains('browser'))),
      );
    });

    test('a server only when the app asks for one', () async {
      final c = connectQvacServer(Uri.parse('http://10.0.0.2:11435/v1/'));
      expect(c.onDevice, isFalse);
      expect(c.description, 'QVAC server at http://10.0.0.2:11435');
      await c.close();
    });

    test('this test machine is described and judged', () {
      expect(onDeviceStatus, isNotEmpty);
      expect(onDeviceSupported, onDeviceSupport.onDevice);
    });
  });

  group('voice in', () {
    test('on device: live audio in, text out; the model loads as s16le with a voice detector', () async {
      final worker = FakeWorker(
        reply: _loaded,
        frames: (_) => [
          {'type': 'transcribeStream', 'text': ' The quick'},
          {'type': 'transcribeStream', 'text': ' brown fox.'},
          {'type': 'transcribeStream', 'done': true},
        ],
      );
      final voice = QvacVoiceInController(OnDeviceConnection(QvacClient(worker), support: _support, description: 'd'));
      await voice.loadModel('/models/ggml-tiny.bin');
      final load = worker.sent.single;
      expect(load['modelType'], ModelType.whisper);
      expect((load['modelConfig'] as Map)['audioFormat'], 's16le');
      expect((load['modelConfig'] as Map)['vadModelSrc'], QvacModels.VAD_SILERO_5_1_2.src);

      await voice.listen(
        Stream.fromIterable([
          [1, 0, 2, 0],
          [3, 0],
        ]),
      );
      expect(voice.transcript, ' The quick brown fox.');
      expect(worker.upstream, [1, 0, 2, 0, 3, 0]);
      expect(voice.listening, isFalse);
      expect(voice.error, isNull);
    });

    test('on device: stop returns at once while the worker is quiet', () async {
      final worker = FakeWorker(reply: _loaded, frames: (_) => null);
      final voice = QvacVoiceInController(OnDeviceConnection(QvacClient(worker), support: _support, description: 'd'));
      await voice.loadModel('/models/ggml-tiny.bin');
      final mic = StreamController<List<int>>();
      final listening = voice.listen(mic.stream);
      await Future<void>.delayed(Duration.zero);
      expect(voice.listening, isTrue);
      await voice.stop().timeout(const Duration(milliseconds: 200));
      expect(voice.listening, isFalse);
      expect(worker.cancelled, 1);
      expect(voice.error, isNull, reason: 'a stop is not an error');
      await mic.close();
      await listening.timeout(const Duration(milliseconds: 200), onTimeout: () {});
    });

    test('on device: a registry model that does not fit is refused before any download', () async {
      final worker = FakeWorker(
        reply: (p) => p['type'] == 'assessModelFit'
            ? {
                'type': 'assessModelFit',
                'verdict': 'does-not-fit',
                'pools': <Object?>[],
                'models': [
                  {
                    'status': 'does-not-fit',
                    'devices': <Object?>[],
                    'stats': <String, Object?>{},
                    'reason': 'needs 3 GB, 1 GB free',
                  },
                ],
              }
            : throw StateError('must not load'),
      );
      final voice = QvacVoiceInController(OnDeviceConnection(QvacClient(worker), support: _support, description: 'd'));
      await voice.loadModel('WHISPER_TINY');
      expect(voice.modelId, isNull);
      expect(voice.error, allOf(contains('needs 3 GB'), contains('smaller model')));
      expect(voice.fit?.onDevice, isFalse);
      expect(worker.sent.map((p) => p['type']), ['assessModelFit']);
    });

    test('server: the audio goes up as one WAV when it ends', () async {
      http.Request? posted;
      final voice = QvacVoiceInController(
        _server((r) async {
          if (r.url.path.endsWith('/models')) return _models(['whisper']);
          posted = r;
          return http.Response(jsonEncode({'text': 'hello there'}), 200);
        }),
      );
      await voice.loadModel('whisper');
      expect(voice.modelId, 'whisper');
      await voice.listen(
        Stream.fromIterable([
          [1, 0, 2, 0],
          [3],
        ]),
      );
      expect(voice.transcript, 'hello there');
      final body = latin1.decode(posted!.bodyBytes);
      expect(body, contains('RIFF'));
      expect(body, contains('name="model"'));
    });

    test('server: an unknown alias is refused with the list', () async {
      final voice = QvacVoiceInController(_server((r) async => _models(['whisper'])));
      await voice.loadModel('parakeet');
      expect(voice.error, 'The QVAC server has no model called "parakeet". Choose one it offers: whisper.');
    });
  });

  group('voice out', () {
    String pcm(List<int> samples) {
      final b = ByteData(samples.length * 2);
      for (var i = 0; i < samples.length; i++) {
        b.setInt16(i * 2, samples[i], Endian.little);
      }
      return base64Encode(b.buffer.asUint8List());
    }

    test('on device: audio in pieces, then the whole speech and its WAV', () async {
      final worker = FakeWorker(
        reply: _loaded,
        frames: (_) => [
          {'type': 'textToSpeech', 'buffer': <int>[], 'pcm': pcm(List.filled(8000, 5)), 'sampleRate': 16000},
          {'type': 'textToSpeech', 'buffer': <int>[], 'pcm': pcm(List.filled(8000, 6))},
          {'type': 'textToSpeech', 'buffer': <int>[], 'done': true},
        ],
      );
      final out = QvacVoiceOutController(
        OnDeviceConnection(QvacClient(worker), support: _support, description: 'd'),
        voice: 'F1',
      );
      await out.loadModel('/models/tts.gguf', modelConfig: {'ttsEngine': 'supertonic'});
      expect(worker.sent.single['modelType'], ModelType.tts);
      await out.speak('Hello there.');
      expect(out.secondsSoFar, 1.0);
      expect(out.speech?.samples.length, 16000);
      expect(out.speech?.seconds, 1.0);
      expect(out.wav?.length, 44 + 32000);
      expect(worker.sent.last['voice'], 'F1');
      expect(out.speaking, isFalse);
    });

    test('server: pcm with its rate header', () async {
      final out = QvacVoiceOutController(
        _server((r) async {
          if (r.url.path.endsWith('/models')) return _models(['tts']);
          return http.Response.bytes(Uint8List(48000), 200, headers: {'x-audio-sample-rate': '24000'});
        }),
        voice: 'alloy',
      );
      await out.loadModel('tts');
      await out.speak('Hello.');
      expect(out.speech?.seconds, 1.0);
      expect(out.error, isNull);
    });
  });

  group('search', () {
    test('on device: documents embedded in one batch, the query ranked by cosine', () async {
      List<double> vec(String t) => t.contains('moon') ? [1, 0, 0] : (t.contains('sun') ? [0, 1, 0] : [0, 0, 1]);
      final worker = FakeWorker(
        reply: (p) => p['type'] == 'embedBatch'
            ? {
                'type': 'embedBatch',
                'success': true,
                'embedding': [for (final t in p['inputs'] as List) vec(t as String)],
              }
            : _loaded(p),
      );
      final search = QvacSearchController(OnDeviceConnection(QvacClient(worker), support: _support, description: 'd'));
      await search.loadModel('/models/embed.gguf');
      expect(worker.sent.single['modelType'], ModelType.embeddings);
      await search.addDocuments({
        '1': 'Titan is a moon with methane lakes.',
        '2': 'Solar panels turn sun into power.',
        '3': 'Bees dance.',
      });
      expect(worker.sent.last['inputs'], hasLength(3));
      await search.search('Which moon has lakes?', k: 2);
      expect(search.results.map((h) => h.id), ['1', '2']);
      expect(search.results.first.score, closeTo(1, 1e-9));
      expect(search.error, isNull);
    });

    test('server: embeddings from /v1/embeddings', () async {
      final search = QvacSearchController(
        _server((r) async {
          if (r.url.path.endsWith('/models')) return _models(['embed']);
          final input = (jsonDecode(r.body) as Map)['input'] as List;
          return http.Response(
            jsonEncode({
              'object': 'list',
              'data': [
                for (final t in input)
                  {
                    'object': 'embedding',
                    'embedding': (t as String).contains('a') ? [1, 0] : [0, 1],
                  },
              ],
            }),
            200,
          );
        }),
      );
      await search.loadModel('embed');
      await search.addDocuments({'x': 'apple', 'y': 'kiwi'});
      await search.search('banana', k: 1);
      expect(search.results.single.id, 'x');
    });

    test('searching before a model is loaded says so', () async {
      final search = QvacSearchController(
        OnDeviceConnection(
          QvacClient(FakeWorker(reply: _loaded)),
          support: _support,
          description: 'd',
        ),
      );
      await search.addDocuments({'a': 'b'});
      expect(search.error, 'Load a search model first.');
    });
  });
}
