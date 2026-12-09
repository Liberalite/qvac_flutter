// The server route's audio calls, against the request and reply shapes of
// `qvac serve --openai` in @qvac/cli 0.22.0 (dist/serve/extensions/openai).
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qvac/qvac.dart';
import 'package:test/test.dart';

void main() {
  final base = Uri.parse('http://127.0.0.1:11435/v1/');

  test('transcriptions posts multipart with the file and model; returns the text', () async {
    late http.Request seen;
    final client = QvacServerClient(
      base,
      apiKey: 'k',
      httpClient: MockClient((request) async {
        seen = request;
        return http.Response(jsonEncode({'text': 'the quick brown fox'}), 200);
      }),
    );
    final text = await client.transcriptions(model: 'whisper', audio: [82, 73, 70, 70], prompt: 'animals');
    expect(text, 'the quick brown fox');
    expect(seen.url.path, '/v1/audio/transcriptions');
    expect(seen.headers['authorization'], 'Bearer k');
    expect(seen.headers['content-type'], startsWith('multipart/form-data'));
    final body = latin1.decode(seen.bodyBytes);
    expect(body, allOf(contains('name="model"'), contains('whisper'), contains('name="file"; filename="audio.wav"')));
    expect(body, allOf(contains('name="response_format"'), contains('json'), contains('animals')));
  });

  test('speech asks for pcm and reads the rate header', () async {
    late http.Request seen;
    final pcm = ByteData(4)
      ..setInt16(0, 1000, Endian.little)
      ..setInt16(2, -1000, Endian.little);
    final client = QvacServerClient(
      base,
      httpClient: MockClient((request) async {
        seen = request;
        return http.Response.bytes(
          pcm.buffer.asUint8List(),
          200,
          headers: {'content-type': 'audio/L16; rate=24000; channels=1', 'x-audio-sample-rate': '24000'},
        );
      }),
    );
    final speech = await client.speech(model: 'tts', input: 'Hello.', voice: 'F1');
    expect(jsonDecode(seen.body), {'model': 'tts', 'input': 'Hello.', 'voice': 'F1', 'response_format': 'pcm'});
    expect(seen.url.path, '/v1/audio/speech');
    expect(speech.samples.toList(), [1000, -1000]);
    expect(speech.sampleRate, 24000);
  });

  test('a speech error carries the server code', () async {
    final client = QvacServerClient(
      base,
      httpClient: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'error': {'message': '"voice" is required (no default voice configured).', 'code': 'missing_voice'},
          }),
          400,
        ),
      ),
    );
    await expectLater(
      client.speech(model: 'tts', input: 'Hello.'),
      throwsA(isA<QvacException>().having((e) => e.code, 'code', 'missing_voice')),
    );
  });
}
