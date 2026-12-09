// Phase 1: the generated contract surface, duplex streams, registry loads
// with progress, and the model fit check. All offline: a scripted peer stands
// in for the worker.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:qvac/qvac.dart';
import 'package:test/test.dart';

import '../tool/generate.dart' as generator;

class FakePeer {
  late final RpcClient client = RpcClient(sent.add);
  final List<Uint8List> sent = [];
  List<RpcMessage> get decoded => [for (final f in sent) decodeFrame(f)];
  void reply(List<Uint8List> frames) => client.receive([for (final f in frames) ...f]);
}

Map<String, Object?> json(List<int> b) => jsonDecode(utf8.decode(b)) as Map<String, Object?>;
Uint8List line(Map<String, Object?> m) => utf8.encode('${jsonEncode(m)}\n');
Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  group('generated from contract/0.26.0', () {
    test('covers every method, model and constant', () {
      expect(qvacContractVersion, '0.26.0');
      expect(QvacMethod.values.length, 54);
      expect(QvacMethod.values.where((m) => m.callShape == QvacCallShape.duplex).map((m) => m.name), {
        'bciTranscribeStream',
        'completionOrchestrate',
        'textToSpeechStream',
        'transcribeStream',
      });
      expect(QvacMethod.loadModel.hasProgress, isTrue);
      expect(QvacModels.byName.length, 531);
      expect(QvacModelType.values, contains(ModelType.llm));
      expect(QvacVerbosity.DEBUG, 3);
      expect(qvacErrorCodes['registry']?['MODEL_NOT_FOUND'], 19003);
    });

    test('a registry model carries what loadModel and assessModelFit need', () {
      const m = QvacModels.QWEN3_600M_INST_Q4;
      expect(m.engine, ModelType.llm);
      expect(m.src, startsWith('registry://'));
      expect(m.expectedSize, greaterThan(300 * 1000 * 1000));
      expect(m.sha256Checksum, hasLength(64));
      expect(m.toDescriptor().keys, containsAll(['src', 'engine', 'expectedSize', 'sha256Checksum', 'blobCoreKey']));
    });

    test('the checked-in files match a fresh generation', () {
      final fresh = generator.generate('../../contract/0.26.0');
      String squash(String s) => s.replaceAll(RegExp(r'[\s,]+'), '');
      for (final entry in fresh.entries) {
        final onDisk = File('lib/src/generated/${entry.key}').readAsStringSync();
        expect(squash(onDisk), squash(entry.value), reason: '${entry.key} is stale: run dart run tool/generate.dart');
      }
    });

    test('a generated call sends the contract payload, with a request id', () async {
      final peer = FakePeer();
      final api = QvacApi(RpcJsonTransport(peer.client));
      final reply = api.getLoadedModelInfo(modelId: 'm1');
      final sent = json((peer.decoded.single as RequestMessage).data!);
      expect(sent, {'type': 'getLoadedModelInfo', 'modelId': 'm1'});
      peer.reply([encodeResponse(1, data: utf8.encode('{"type":"getLoadedModelInfo","ok":true}'))]);
      expect((await reply)['ok'], true);

      unawaited(api.loadModel(modelType: ModelType.llm, modelSrc: '/m.gguf').catchError((_) => <String, Object?>{}));
      final load = json((peer.decoded.last as RequestMessage).data!);
      expect(load['requestId'], isA<String>());
      peer.client.close();
    });
  });

  group('duplex streams', () {
    test('send the payload first, wait for the peer to open, honour pause, end last', () async {
      final peer = FakePeer();
      final transport = RpcJsonTransport(peer.client);
      final audio = StreamController<List<int>>();
      final replies = transport.callDuplex({'type': 'transcribeStream', 'modelId': 'w'}, audio.stream).toList();
      await settle();

      var frames = peer.decoded;
      expect((frames[0] as RequestMessage).stream, StreamFlag.open);
      expect((frames[1] as StreamMessage).flags, StreamFlag.response | StreamFlag.open);
      expect(frames.length, 2, reason: 'nothing is written before the peer opens its end');

      peer.reply([encodeStream(1, StreamFlag.request | StreamFlag.open)]);
      frames = peer.decoded;
      final first = frames[2] as StreamMessage;
      expect(first.flags, StreamFlag.request | StreamFlag.data);
      expect(json(first.data!), {'type': 'transcribeStream', 'modelId': 'w'});

      peer.reply([encodeStream(1, StreamFlag.request | StreamFlag.pause)]);
      audio.add([1, 2, 3]);
      await settle();
      expect(peer.decoded.length, 3, reason: 'paused: the chunk waits');
      peer.reply([encodeStream(1, StreamFlag.request | StreamFlag.resume)]);
      expect((peer.decoded.last as StreamMessage).data, [1, 2, 3]);

      await audio.close();
      await settle();
      expect((peer.decoded.last as StreamMessage).flags, StreamFlag.request | StreamFlag.end);

      peer.reply([
        encodeStream(1, StreamFlag.response | StreamFlag.data, data: line({'text': 'hello'})),
        encodeStream(1, StreamFlag.response | StreamFlag.data, data: line({'done': true})),
        encodeStream(1, StreamFlag.response | StreamFlag.end),
      ]);
      expect((await replies).map((r) => r['text'] ?? r['done']), ['hello', true]);
    });

    test('cancelling the replies closes both directions', () async {
      final peer = FakePeer();
      final transport = RpcJsonTransport(peer.client);
      final sub = transport.callDuplex({'type': 'textToSpeechStream'}, const Stream.empty()).listen((_) {});
      await settle();
      await sub.cancel();
      final flags = peer.decoded.whereType<StreamMessage>().map((m) => m.flags).toList();
      expect(flags, contains(StreamFlag.request | StreamFlag.close));
      expect(flags, contains(StreamFlag.response | StreamFlag.destroy));
    });

    test('QvacClient.transcribeStream yields text and stops on done', () async {
      final peer = FakePeer();
      final client = QvacClient(RpcJsonTransport(peer.client));
      final texts = client.transcribeStream(modelId: 'w', audio: Stream.value([0, 0, 0, 0])).toList();
      await settle();
      peer.reply([
        encodeStream(1, StreamFlag.request | StreamFlag.open),
        encodeStream(1, StreamFlag.response | StreamFlag.data, data: line({'text': ' Hello'})),
        encodeStream(1, StreamFlag.response | StreamFlag.data, data: line({'text': '  '})),
        encodeStream(1, StreamFlag.response | StreamFlag.data, data: line({'text': ' world.'})),
        encodeStream(1, StreamFlag.response | StreamFlag.data, data: line({'done': true})),
      ]);
      expect(await texts, [' Hello', ' world.']);
    });

    test('QvacClient.textToSpeechStream sends text as UTF-8 and yields audio with its rate', () async {
      final peer = FakePeer();
      final client = QvacClient(RpcJsonTransport(peer.client));
      final text = StreamController<String>();
      final chunks = client
          .textToSpeechStream(modelId: 't', text: text.stream, accumulateSentences: true, voice: 'F1')
          .toList();
      await settle();
      peer.reply([encodeStream(1, StreamFlag.request | StreamFlag.open)]);
      final request = json((peer.decoded[2] as StreamMessage).data!);
      expect(request['type'], 'textToSpeechStream');
      expect(request['modelId'], 't');
      expect(request['accumulateSentences'], true);
      expect(request['voice'], 'F1');
      expect(request['requestId'], isA<String>());

      text
        ..add('Héllo ')
        ..add('')
        ..add('world.');
      await text.close();
      await settle();
      final up = peer.decoded.whereType<StreamMessage>().where((m) => m.data != null).skip(1);
      expect(up.map((m) => utf8.decode(m.data!)), ['Héllo ', 'world.'], reason: 'empty pieces are not sent');
      expect((peer.decoded.last as StreamMessage).flags, StreamFlag.request | StreamFlag.end);

      // 1, -2 and 32767 as little-endian int16, the way the worker sends `pcm`.
      final pcm = base64Encode([1, 0, 0xfe, 0xff, 0xff, 0x7f]);
      peer.reply([
        encodeStream(
          1,
          StreamFlag.response | StreamFlag.data,
          data: line({
            'type': 'textToSpeechStream',
            'buffer': <int>[],
            'pcm': pcm,
            'done': false,
            'sampleRate': 16000,
            'chunkIndex': 0,
            'sentenceChunk': 'Héllo world.',
          }),
        ),
        // No rate on this frame: the chunk keeps the last one reported.
        encodeStream(
          1,
          StreamFlag.response | StreamFlag.data,
          data: line({
            'type': 'textToSpeechStream',
            'buffer': [5, -5],
            'done': false,
          }),
        ),
        // A frame with no audio yields nothing.
        encodeStream(
          1,
          StreamFlag.response | StreamFlag.data,
          data: line({'type': 'textToSpeechStream', 'buffer': <int>[], 'done': false, 'isLast': true}),
        ),
        encodeStream(
          1,
          StreamFlag.response | StreamFlag.data,
          data: line({'type': 'textToSpeechStream', 'buffer': <int>[], 'done': true, 'stopReason': 'completed'}),
        ),
      ]);
      final got = await chunks;
      expect(got.map((c) => c.samples.toList()), [
        [1, -2, 32767],
        [5, -5],
      ]);
      expect(got.map((c) => c.sampleRate), [16000, 16000]);
      expect(got.first.sentence, 'Héllo world.');
      expect(got.first.chunkIndex, 0);
      expect(got.first.bytes, [1, 0, 0xfe, 0xff, 0xff, 0x7f]);
    });

    test('textToSpeechStream: a worker error and bad PCM reach the listener as QvacException', () async {
      final peer = FakePeer();
      final client = QvacClient(RpcJsonTransport(peer.client));
      final errors = <Object>[];
      final done = Completer<void>();
      client
          .textToSpeechStream(modelId: 't', text: Stream.value('Hi.'))
          .listen((_) {}, onError: errors.add, onDone: done.complete);
      await settle();
      peer.reply([
        encodeStream(1, StreamFlag.request | StreamFlag.open),
        encodeStream(
          1,
          StreamFlag.response | StreamFlag.data,
          data: line({
            'type': 'textToSpeechStream',
            'buffer': <int>[],
            'pcm': base64Encode([1, 2, 3]),
            'done': false,
          }),
        ),
        encodeStream(
          1,
          StreamFlag.response | StreamFlag.data,
          data: line({'type': 'error', 'message': 'textToSpeechStream requires a TTS model with runStreaming'}),
        ),
        encodeStream(1, StreamFlag.response | StreamFlag.end),
      ]);
      await done.future;
      expect(errors, hasLength(2));
      expect(errors.first, isA<QvacException>().having((e) => e.code, 'code', 'INVALID_REPLY'));
      expect(errors.last, isA<QvacException>().having((e) => e.message, 'message', contains('runStreaming')));
    });

    test(
      'textToSpeechStream: cancelling while the worker is quiet returns at once and closes both directions',
      () async {
        final peer = FakePeer();
        final client = QvacClient(RpcJsonTransport(peer.client));
        final text = StreamController<String>();
        final sub = client.textToSpeechStream(modelId: 't', text: text.stream).listen((_) {});
        await settle();
        peer.reply([encodeStream(1, StreamFlag.request | StreamFlag.open)]);
        text.add('Waiting for more');
        await settle();
        await sub.cancel().timeout(const Duration(seconds: 1));
        final flags = peer.decoded.whereType<StreamMessage>().map((m) => m.flags).toList();
        expect(flags, contains(StreamFlag.request | StreamFlag.close));
        expect(flags, contains(StreamFlag.response | StreamFlag.destroy));
        expect(text.hasListener, isFalse, reason: 'the text source is released');
      },
    );
  });

  group('registry loads', () {
    test('progress frames reach the callback; the last frame gives the model id', () async {
      final peer = FakePeer();
      final client = QvacClient(RpcJsonTransport(peer.client));
      final seen = <double>[];
      final load = client.loadRegistryModel(QvacModels.WHISPER_TINY, onProgress: (p) => seen.add(p.percentage));
      await settle();
      final request = json((peer.decoded.first as RequestMessage).data!);
      expect(request['modelSrc'], QvacModels.WHISPER_TINY.src);
      expect(request['modelType'], QvacModels.WHISPER_TINY.engine);
      expect(request['withProgress'], true);
      peer.reply([
        encodeStream(
          1,
          StreamFlag.response | StreamFlag.data,
          data: line({'type': 'modelProgress', 'downloaded': 10, 'total': 100, 'percentage': 10}),
        ),
        encodeStream(
          1,
          StreamFlag.response | StreamFlag.data,
          data: line({'type': 'modelProgress', 'downloaded': 100, 'total': 100, 'percentage': 100}),
        ),
        encodeStream(
          1,
          StreamFlag.response | StreamFlag.data,
          data: line({'type': 'loadModel', 'success': true, 'modelId': 'whisper-1'}),
        ),
        encodeStream(1, StreamFlag.response | StreamFlag.end),
      ]);
      expect(await load, 'whisper-1');
      expect(seen, [10, 100]);
    });

    test('a failed load says why', () async {
      final peer = FakePeer();
      final client = QvacClient(RpcJsonTransport(peer.client));
      final load = client.loadRegistryModel(QvacModels.WHISPER_TINY, onProgress: (_) {});
      await settle();
      peer.reply([
        encodeStream(
          1,
          StreamFlag.response | StreamFlag.data,
          data: line({'type': 'loadModel', 'success': false, 'error': 'checksum mismatch'}),
        ),
        encodeStream(1, StreamFlag.response | StreamFlag.end),
      ]);
      await expectLater(
        load,
        throwsA(
          isA<QvacException>()
              .having((e) => e.code, 'code', 'MODEL_LOAD_FAILED')
              .having((e) => e.message, 'message', startsWith('The model could not be loaded.'))
              .having((e) => '${e.details['error']}', 'worker error', contains('checksum')),
        ),
      );
    });

    test('assessModelFit sends whole descriptors', () async {
      final peer = FakePeer();
      final client = QvacClient(RpcJsonTransport(peer.client));
      final fit = client.assessModelFit([QvacModels.QWEN3_600M_INST_Q4]);
      final request = json((peer.decoded.single as RequestMessage).data!);
      final model = (request['models'] as List).single as Map;
      expect((model['modelSrc'] as Map)['sha256Checksum'], QvacModels.QWEN3_600M_INST_Q4.sha256Checksum);
      expect(model['modelType'], ModelType.llm);
      peer.reply([encodeResponse(1, data: utf8.encode('{"type":"assessModelFit","verdict":"fits","pools":[]}'))]);
      expect((await fit).fits, isTrue);
    });
  });
}
