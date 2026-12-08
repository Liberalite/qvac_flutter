import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../errors.dart';
import '../server/server_client.dart';

/// Starts `qvac serve --openai` (from `@qvac/cli`) as a child process and
/// waits until it answers. The simplest desktop route: it needs Node.js and
/// the CLI installed, and gives any HTTP client QVAC's OpenAI API.
class QvacServerProcess {
  QvacServerProcess._(this._process, this.client, this.port);

  final Process _process;

  /// A client already pointed at this server.
  final QvacServerClient client;
  final int port;

  /// [qvacExecutable] is the `qvac` CLI (default: `qvac` on PATH).
  /// [configPath] is a `qvac.config.json` that declares the models it may load.
  static Future<QvacServerProcess> start({
    required String configPath,
    String qvacExecutable = 'qvac',
    int port = 11435,
    String? apiKeyFile,
    List<String> preload = const [],
    Duration timeout = const Duration(seconds: 120),
    void Function(String line)? onOutput,
  }) async {
    final process = await Process.start(qvacExecutable, [
      'serve',
      '--openai',
      '--no-default',
      '-c',
      configPath,
      '-p',
      '$port',
      if (apiKeyFile != null) ...['--api-key-file', apiKeyFile],
      for (final alias in preload) ...['--model', alias],
    ], runInShell: Platform.isWindows);
    final tail = <String>[];
    void keep(String line) {
      onOutput?.call(line);
      tail.add(line);
      if (tail.length > 100) tail.removeAt(0);
    }

    process.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(keep);
    process.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen(keep);

    final apiKey = apiKeyFile == null ? null : File(apiKeyFile).readAsStringSync().trim();
    final client = QvacServerClient(Uri.parse('http://127.0.0.1:$port/v1/'), apiKey: apiKey);
    final deadline = DateTime.now().add(timeout);
    int? exited;
    unawaited(process.exitCode.then((c) => exited = c));
    while (DateTime.now().isBefore(deadline)) {
      if (exited != null) {
        throw QvacWorkerException(
          'qvac serve exited with code $exited',
          code: 'SERVER_EXITED',
          output: tail.join('\n'),
        );
      }
      try {
        await client.models();
        return QvacServerProcess._(process, client, port);
      } on Object {
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
    process.kill();
    throw QvacWorkerException(
      'qvac serve did not answer within ${timeout.inSeconds}s',
      code: 'SERVER_TIMEOUT',
      output: tail.join('\n'),
    );
  }

  Future<int> stop({Duration grace = const Duration(seconds: 10)}) async {
    client.close();
    _process.kill(ProcessSignal.sigterm);
    return _process.exitCode.timeout(
      grace,
      onTimeout: () {
        _process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
  }
}
