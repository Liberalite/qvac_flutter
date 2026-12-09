import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qvac/qvac.dart';
import 'package:test/test.dart';

void main() {
  final base = Uri.parse('http://127.0.0.1:11435/v1');

  test('chatStream parses OpenAI server-sent events', () async {
    late http.BaseRequest seen;
    final mock = MockClient.streaming((request, body) async {
      seen = request;
      final sse = [
        'data: {"choices":[{"delta":{"content":"Hel"}}]}',
        '',
        'data: {"choices":[{"delta":{"content":"lo"}}]}',
        '',
        'data: {"choices":[{"delta":{},"finish_reason":"stop"}],"usage":{"completion_tokens":2}}',
        '',
        'data: [DONE]',
        '',
      ].join('\n');
      return http.StreamedResponse(Stream.value(utf8.encode(sse)), 200);
    });
    final client = QvacServerClient(base, apiKey: 'k', httpClient: mock);
    final deltas = await client.chatStream(model: 'my-llm', messages: [const ChatMessage.user('hi')]).toList();
    expect(deltas.map((d) => d.text).join(), 'Hello');
    expect(deltas.last.finishReason, 'stop');
    expect(deltas.last.usage?['completion_tokens'], 2);
    expect(seen.url.toString(), 'http://127.0.0.1:11435/v1/chat/completions');
    expect(seen.headers['Authorization'], 'Bearer k');
  });

  test('models lists the server aliases', () async {
    final mock = MockClient((_) async => http.Response('{"object":"list","data":[{"id":"a"},{"id":"b"}]}', 200));
    expect(await QvacServerClient(base, httpClient: mock).models(), ['a', 'b']);
  });

  test('an HTTP error carries the server code and message', () async {
    final mock = MockClient(
      (_) async => http.Response('{"error":{"message":"Model not loaded","code":"model_not_loaded"}}', 503),
    );
    final client = QvacServerClient(base, httpClient: mock);
    await expectLater(
      client.chat(model: 'x', messages: [const ChatMessage.user('hi')]),
      throwsA(
        isA<QvacException>()
            .having((e) => e.code, 'code', 'model_not_loaded')
            .having((e) => e.message, 'message', startsWith('The QVAC server failed while answering.'))
            .having((e) => e.details['serverMessage'], 'server message', 'Model not loaded'),
      ),
    );
  });

  test('embeddings returns one vector per input', () async {
    final mock = MockClient((_) async => http.Response('{"data":[{"embedding":[0.5,1]},{"embedding":[2,3]}]}', 200));
    final vectors = await QvacServerClient(base, httpClient: mock).embeddings(model: 'e', input: ['a', 'b']);
    expect(vectors, [
      [0.5, 1.0],
      [2.0, 3.0],
    ]);
  });
}
