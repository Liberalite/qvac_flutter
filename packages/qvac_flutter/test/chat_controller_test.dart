import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:qvac_flutter/qvac_flutter.dart';

/// Streams a scripted reply, one chunk per microtask, and records requests.
class FakeBackend implements QvacChatBackend {
  final List<List<ChatMessage>> histories = [];
  final List<String> loaded = [];
  bool closed = false;
  bool cancelled = false;
  List<String> reply = ['Hel', 'lo'];

  @override
  String get description => 'fake';

  @override
  bool get onDevice => true;

  @override
  Future<void> loadModel(String source) async {
    if (source == 'missing') throw const QvacException('no such model', code: 'UNKNOWN_MODEL');
    loaded.add(source);
  }

  @override
  Stream<ChatChunk> chat(List<ChatMessage> history) {
    histories.add(history);
    late final StreamController<ChatChunk> c;
    c = StreamController<ChatChunk>(
      onListen: () async {
        for (final t in reply) {
          await Future<void>.delayed(Duration.zero);
          if (c.isClosed) return;
          c.add(ChatChunk.text(t));
        }
        c.add(const ChatChunk.done(ChatStats(tokens: 2, tokensPerSecond: 100, firstTokenMs: 12, measuredBy: 'fake')));
        await c.close();
      },
      onCancel: () => cancelled = true,
    );
    return c.stream;
  }

  @override
  Future<void> close() async => closed = true;
}

void main() {
  test('connect, load, send streams the reply and keeps the stats', () async {
    final fake = FakeBackend();
    final chat = QvacChatController(systemPrompt: 'be brief');
    await chat.connect(() async => fake);
    await chat.loadModel('model.gguf');
    expect(chat.ready, isTrue);

    await chat.send('hi');
    expect(chat.turns.map((t) => (t.role, t.text)), [('user', 'hi'), ('assistant', 'Hello')]);
    expect(chat.lastStats?.tokensPerSecond, 100);
    expect(fake.histories.single.map((m) => m.role), ['system', 'user']);

    await chat.send('again');
    expect(fake.histories.last.map((m) => m.content), ['be brief', 'hi', 'Hello', 'again']);
  });

  test('a load failure becomes an error, not a crash', () async {
    final chat = QvacChatController();
    await chat.connect(() async => FakeBackend());
    await chat.loadModel('missing');
    expect(chat.modelSource, isNull);
    expect(chat.error, contains('no such model'));
    expect(chat.ready, isFalse);
  });

  test('stop cancels the reply and keeps what arrived', () async {
    final fake = FakeBackend()..reply = List.filled(50, 'x');
    final chat = QvacChatController();
    await chat.connect(() async => fake);
    await chat.loadModel('m');
    final sending = chat.send('go');
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    await chat.stop();
    expect(fake.cancelled, isTrue);
    expect(chat.generating, isFalse);
    expect(chat.turns.last.text.length, lessThan(50));
    unawaited(sending);
  });

  test('reconnecting closes the previous backend', () async {
    final first = FakeBackend();
    final chat = QvacChatController();
    await chat.connect(() async => first);
    await chat.connect(() async => FakeBackend());
    expect(first.closed, isTrue);
  });
}
