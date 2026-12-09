// The words people see when something fails: a plain sentence (what happened,
// then what to do), with the code in `.code` and the raw data in `.details`.
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qvac/qvac.dart';
import 'package:test/test.dart';

void main() {
  final noCodes = isNot(matches(RegExp(r'[A-Z]{2,}_[A-Z]|\b\d{5}\b')));

  test('a worker error by its number becomes its contract name and a plain sentence', () {
    final e = QvacException.fromEnvelope({
      'type': 'error',
      'code': 52200,
      'name': 'ModelLoadFailedError',
      'message': 'llama_model_load: invalid magic',
    });
    expect(e.code, 'MODEL_LOAD_FAILED');
    expect(
      e.message,
      'The model could not be loaded. Check that the file is a model QVAC supports, or try a smaller one.',
    );
    expect(e.details['message'], 'llama_model_load: invalid magic');
    expect(e.details['code'], 52200);
    expect('$e', contains('[worker: llama_model_load: invalid magic]'));
  });

  test('model, download, fit and speech failures read as plain sentences', () {
    final words = {
      'MODEL_NOT_FOUND': 'That model is not in the QVAC model list. Check its name and try again.',
      'DOWNLOAD_FAILED': 'The model download failed. Check the internet connection and try again.',
      'MODEL_DOES_NOT_FIT':
          'This model needs more memory than this device has free. Choose a smaller model or close other apps.',
      'TRANSCRIPTION_FAILED':
          'The speech could not be turned into text. Check that the audio is 16 kHz mono, then try again.',
      'TTS_FAILED': 'The text could not be turned into speech. Try again, or load the voice model again.',
      'VAD_MODEL_REQUIRED':
          'Live speech needs a voice detector. Load the speech model together with a voice detector model.',
    };
    for (final MapEntry(key: code, value: text) in words.entries) {
      final e = QvacException.plain(code);
      expect(e.message, text, reason: code);
      expect(e.message, noCodes, reason: code);
      expect(e.code, code);
    }
  });

  test('worker start failures', () {
    expect(
      QvacWorkerException.plain('RUNTIME_NOT_FOUND').message,
      'On-device AI is not installed in this app. Developers: install the QVAC runtime, then build the app again.',
    );
    expect(
      QvacWorkerException.plain('WORKER_TIMEOUT').message,
      'On-device AI took too long to start. Close other apps to free memory, then try again.',
    );
    final crash = QvacWorkerException.plain('WORKER_EXITED', exitCode: 134);
    expect(crash.message, 'On-device AI stopped while starting. Close the app fully, open it again and try again.');
    expect(crash.exitCode, 134);
  });

  test('a worker that stops mid-call reads plainly; the technical account stays in detail', () {
    const e = RpcException('Worker exited (code 3)', 'WORKER_CRASHED');
    expect(e.message, 'On-device AI stopped unexpectedly. Close the app fully and open it again to restart it.');
    expect(e.detail, 'Worker exited (code 3)');
    expect(const RpcRemoteException('peer said no', 'E_PEER').message, 'peer said no');
  });

  group('a QVAC server', () {
    test('a wrong API key', () async {
      final server = QvacServerClient(
        Uri.parse('http://127.0.0.1:11435/v1/'),
        httpClient: MockClient(
          (_) async => http.Response('{"error":{"message":"Invalid API key","code":"invalid_api_key"}}', 401),
        ),
      );
      await expectLater(
        server.models(),
        throwsA(
          isA<QvacException>()
              .having(
                (e) => e.message,
                'message',
                'The QVAC server refused the request because its API key is missing or wrong. '
                    'Check the key and try again.',
              )
              .having((e) => e.code, 'code', 'invalid_api_key')
              .having((e) => e.details['status'], 'status', 401)
              .having((e) => e.details['serverMessage'], 'server message', 'Invalid API key'),
        ),
      );
    });

    test('a server that cannot be reached', () async {
      final server = QvacServerClient(
        Uri.parse('http://127.0.0.1:9/v1/'),
        httpClient: MockClient((r) async => throw http.ClientException('Connection refused', r.url)),
      );
      await expectLater(
        server.models(),
        throwsA(
          isA<QvacException>()
              .having(
                (e) => e.message,
                'message',
                'The QVAC server could not be reached. Check that it is running and that its address is right.',
              )
              .having((e) => e.code, 'code', 'SERVER_UNREACHABLE')
              .having((e) => e.details['url'], 'url', 'http://127.0.0.1:9'),
        ),
      );
    });
  });
}
