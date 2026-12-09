import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:qvac/qvac.dart';
import 'package:test/test.dart';

/// A scripted peer: records what the client sends and replies by frame.
class FakePeer {
  late final RpcClient client = RpcClient(sent.add);
  final List<Uint8List> sent = [];

  List<RpcMessage> get decoded => [for (final f in sent) decodeFrame(f)];

  /// Delivers [frames] to the client in one chunk, as a socket may.
  void reply(List<Uint8List> frames) => client.receive([for (final f in frames) ...f]);
}

Map<String, Object?> json(List<int> b) => jsonDecode(utf8.decode(b)) as Map<String, Object?>;

void main() {
  test('unary request resolves with the reply payload', () async {
    final peer = FakePeer();
    final reply = peer.client.request(0, utf8.encode('{"type":"heartbeat"}'));
    final req = peer.decoded.single as RequestMessage;
    expect((req.id, req.command, req.stream), (1, 0, 0));
    peer.reply([encodeResponse(req.id, data: utf8.encode('{"type":"heartbeat","number":7}'))]);
    expect(json(await reply)['number'], 7);
  });

  test('unary request fails with the remote error', () async {
    final peer = FakePeer();
    final reply = peer.client.request(0, [1]);
    peer.reply([encodeErrorResponse(1, const RpcRemoteException('nope', 'E_NOPE', 3))]);
    await expectLater(reply, throwsA(const RpcRemoteException('nope', 'E_NOPE', 3)));
  });

  test('streamed request opens its response direction and yields chunks', () async {
    final peer = FakePeer();
    final chunks = peer.client.requestWithResponseStream(0, utf8.encode('{}')).toList();
    final sent = peer.decoded;
    expect(sent[0], isA<RequestMessage>());
    expect((sent[1] as StreamMessage).flags, StreamFlag.response | StreamFlag.open);
    peer.reply([
      encodeResponse(1, stream: StreamFlag.open),
      encodeStream(1, StreamFlag.response | StreamFlag.data, data: utf8.encode('a')),
      encodeStream(1, StreamFlag.response | StreamFlag.data, data: utf8.encode('b')),
      encodeStream(1, StreamFlag.response | StreamFlag.end),
    ]);
    expect((await chunks).map(utf8.decode), ['a', 'b']);
  });

  test('a plain reply to a streamed request becomes a one-chunk stream', () async {
    final peer = FakePeer();
    final chunks = peer.client.requestWithResponseStream(0, [1]).toList();
    peer.reply([encodeResponse(1, data: utf8.encode('whole'))]);
    expect((await chunks).map(utf8.decode), ['whole']);
  });

  test('cancelling a stream destroys it on the peer', () async {
    final peer = FakePeer();
    final sub = peer.client.requestWithResponseStream(0, [1]).listen((_) {});
    await sub.cancel();
    final last = peer.decoded.last as StreamMessage;
    expect(last.flags, StreamFlag.response | StreamFlag.destroy);
  });

  test('a stream closed with an error surfaces it', () async {
    final peer = FakePeer();
    final chunks = peer.client.requestWithResponseStream(0, [1]).toList();
    peer.reply([
      encodeStream(
        1,
        StreamFlag.response | StreamFlag.close | StreamFlag.error,
        error: const RpcRemoteException('engine died', 'E_ENGINE'),
      ),
    ]);
    await expectLater(chunks, throwsA(isA<RpcRemoteException>()));
  });

  test('closing fails pending calls and refuses new ones', () async {
    final peer = FakePeer();
    final reply = peer.client.request(0, [1]);
    final stream = peer.client.requestWithResponseStream(0, [2]).toList();
    peer.client.close();
    await expectLater(reply, throwsA(isA<RpcException>().having((e) => e.code, 'code', 'CHANNEL_CLOSED')));
    await expectLater(stream, throwsA(isA<RpcException>()));
    expect(() => peer.client.request(0, [3]), throwsA(isA<RpcException>()));
  });

  test('requests from the peer are refused, never left waiting', () {
    final peer = FakePeer();
    peer.reply([
      encodeRequest(9, 4, data: [1]),
    ]);
    final refusal = peer.decoded.single as ResponseMessage;
    expect((refusal.id, refusal.error?.code), (9, 'UNSUPPORTED'));
  });

  test('a garbage frame fails the session', () async {
    final peer = FakePeer();
    final reply = peer.client.request(0, [1]);
    peer.client.receive([3, 0, 0, 0, 99, 1, 0]);
    await expectLater(reply, throwsA(isA<RpcException>()));
    expect(peer.client.isClosed, isTrue);
  });

  group('RpcJsonTransport', () {
    test('parses newline-delimited stream frames, split anywhere', () async {
      final peer = FakePeer();
      final transport = RpcJsonTransport(peer.client);
      final frames = transport.callStream({'type': 'completionStream'}).toList();
      final body = utf8.encode(
        '{"type":"completionStream","events":[{"type":"contentDelta","seq":0,"text":"Hi"}]}\n'
        '{"type":"completionStream","done":true,"events":[]}\n',
      );
      peer.reply([
        encodeStream(1, StreamFlag.response | StreamFlag.data, data: body.sublist(0, 17)),
        encodeStream(1, StreamFlag.response | StreamFlag.data, data: body.sublist(17)),
        encodeStream(1, StreamFlag.response | StreamFlag.end),
      ]);
      final out = await frames;
      expect(out.length, 2);
      expect(out.last['done'], true);
    });

    test('an error envelope becomes a QvacException', () async {
      final peer = FakePeer();
      final transport = RpcJsonTransport(peer.client);
      final reply = transport.call({'type': 'loadModel'});
      peer.reply([
        encodeResponse(
          1,
          data: utf8.encode('{"type":"error","name":"ModelLoadFailedError","code":"52400","message":"bad file"}'),
        ),
      ]);
      await expectLater(
        reply,
        throwsA(
          isA<QvacException>()
              .having((e) => e.name, 'name', 'ModelLoadFailedError')
              .having((e) => e.message, 'message', 'QVAC could not finish this: bad file')
              .having((e) => e.details['message'], 'details', 'bad file'),
        ),
      );
    });
  });

  test('QvacClient maps completion frames to typed events', () async {
    final peer = FakePeer();
    final client = QvacClient(RpcJsonTransport(peer.client));
    final events = client.completion(modelId: 'm1', history: [const ChatMessage.user('hi')]).toList();
    await Future<void>.delayed(Duration.zero);
    final request = json((peer.decoded.first as RequestMessage).data!);
    expect(request['type'], 'completionStream');
    expect(request['history'], [
      {'role': 'user', 'content': 'hi'},
    ]);
    expect(
      request['requestId'],
      matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')),
    );
    peer.reply([
      encodeStream(
        1,
        StreamFlag.response | StreamFlag.data,
        data: utf8.encode(
          '{"type":"completionStream","events":[{"type":"contentDelta","seq":0,"text":"Hel"},'
          '{"type":"contentDelta","seq":1,"text":"lo"},{"type":"completionStats","seq":2,"stats":{"tokensPerSecond":99}},'
          '{"type":"completionDone","seq":3,"stopReason":"eos"}]}\n',
        ),
      ),
      encodeStream(1, StreamFlag.response | StreamFlag.end),
    ]);
    final out = await events;
    expect(out.where((e) => e.type == CompletionEventType.contentDelta).map((e) => e.text).join(), 'Hello');
    expect(out.firstWhere((e) => e.type == CompletionEventType.completionStats).stats?['tokensPerSecond'], 99);
    expect(out.last.stopReason, 'eos');
  });
}
