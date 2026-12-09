// qvac_cli against a scripted worker: every command, its output, its exit
// code and its plain errors. Nothing starts a worker or downloads a model.
import 'dart:async';
import 'dart:io';

import 'package:qvac/qvac.dart';
import 'package:qvac_cli/qvac_cli.dart';
import 'package:test/test.dart';

class FakeWorker implements QvacTransport {
  FakeWorker({this.fit = 'fits', this.cached = true, List<List<Map<String, Object?>>>? completions})
    : completions = completions ?? [];

  final String fit;
  final bool cached;
  final List<List<Map<String, Object?>>> completions;
  final List<Map<String, Object?>> sent = [];

  Iterable<Map<String, Object?>> ofType(String type) => sent.where((p) => p['type'] == type);

  @override
  Future<Map<String, Object?>> call(Map<String, Object?> p) async {
    sent.add(p);
    return switch (p['type']) {
      'assessModelFit' => {'type': 'assessModelFit', 'verdict': fit},
      'loadModel' => {'type': 'loadModel', 'success': true, 'modelId': 'm1'},
      'getModelInfo' => {
        'type': 'getModelInfo',
        'modelInfo': {'name': p['name'], 'isCached': cached},
      },
      'modelRegistrySearch' => {
        'type': 'modelRegistrySearch',
        'success': true,
        'models': [
          {
            'name': 'WHISPER_TINY',
            'registrySource': 's3',
            'registryPath': 'whisper/tiny.bin',
            'addon': 'whisper',
            'expectedSize': 77691713,
          },
        ],
      },
      'transcribe' => throw StateError('transcribe streams'),
      _ => {'type': p['type'], 'success': true},
    };
  }

  @override
  Stream<Map<String, Object?>> callStream(Map<String, Object?> p) async* {
    sent.add(p);
    switch (p['type']) {
      case 'downloadAsset':
        yield {'type': 'modelProgress', 'downloaded': 38e6, 'total': 77e6, 'percentage': 50};
        yield {'type': 'modelProgress', 'downloaded': 77e6, 'total': 77e6, 'percentage': 100};
        yield {'type': 'downloadAsset', 'success': true, 'assetId': 'a1'};
      case 'loadModel': // with progress, the reply is the last frame
        yield {'type': 'loadModel', 'success': true, 'modelId': 'm1'};
      case 'transcribe':
        yield {'type': 'transcribe', 'text': ' The quick brown fox.'};
        yield {'type': 'transcribe', 'done': true};
      default:
        yield {'type': 'completionStream', 'events': completions.isEmpty ? const [] : completions.removeAt(0)};
    }
  }

  @override
  Stream<Map<String, Object?>> callDuplex(Map<String, Object?> p, Stream<List<int>> up) => throw UnimplementedError();

  @override
  Future<void> close() async {}
}

class Run {
  Run(this.code, this.out, this.err);
  final int code;
  final String out;
  final String err;
}

Future<Run> cli(List<String> args, FakeWorker worker, {List<String> typed = const []}) async {
  final out = StringBuffer();
  final err = StringBuffer();
  final code = await runQvacCli(
    args,
    context: CliContext(
      out: out,
      err: err,
      input: () => Stream.fromIterable(typed),
      connect: () async => QvacClient(worker),
    ),
  );
  return Run(code, '$out', '$err');
}

Map<String, Object?> text(String t) => {'type': 'contentDelta', 'text': t};
Map<String, Object?> done() => {'type': 'completionDone', 'stopReason': 'eos'};
Map<String, Object?> call(String name, Map<String, Object?> args) => {
  'type': 'toolCall',
  'call': {'id': name, 'name': name, 'arguments': args},
};

void main() {
  test('help lists every command; a mistake is a usage error (64) in plain words', () async {
    final help = await cli(['--help'], FakeWorker());
    expect(help.code, 0);
    for (final c in ['setup', 'chat', 'transcribe', 'models', 'fit', 'bench']) {
      expect(help.out, contains(c));
    }
    final noModel = await cli(['chat', 'hi'], FakeWorker());
    expect(noModel.code, 64);
    expect(noModel.err, startsWith('Give a model: --model <registry name or model file>.'));
    expect((await cli(['nope'], FakeWorker())).code, 64);
  });

  test('chat answers once, streaming, with the worker\'s stats', () async {
    final worker = FakeWorker(
      completions: [
        [
          text('On-device '),
          text('AI keeps data local.'),
          {
            'type': 'completionStats',
            'stats': {'generatedTokens': 6, 'tokensPerSecond': 140.2, 'timeToFirstToken': 39},
          },
          done(),
        ],
      ],
    );
    final run = await cli([
      'chat',
      '-m',
      'QWEN3_600M_INST_Q4',
      '-s',
      'Be brief.',
      '-t',
      '0',
      'Why',
      'on-device?',
    ], worker);
    expect(run.code, 0);
    expect(run.out, 'On-device AI keeps data local.\n');
    expect(run.err, contains('(6 tokens, 140 per second, first token in 39 ms)'));
    expect(worker.ofType('assessModelFit'), hasLength(1), reason: 'checked to fit before loading');
    final request = worker.ofType('completionStream').single;
    expect(request['history'], [
      {'role': 'system', 'content': 'Be brief.'},
      {'role': 'user', 'content': 'Why on-device?'},
    ]);
    expect(request['generationParams'], {'temperature': 0.0});
  });

  test('chat without a prompt keeps the conversation until an empty line', () async {
    final worker = FakeWorker(
      completions: [
        [text('Hello.'), done()],
        [text('Paris.'), done()],
      ],
    );
    final run = await cli(
      ['chat', '-m', 'QWEN3_600M_INST_Q4'],
      worker,
      typed: ['Hi', 'Capital of France?', '', 'ignored'],
    );
    expect(run.out, 'Hello.\nParis.\n');
    final second = worker.ofType('completionStream').last['history'] as List;
    expect(second, hasLength(3), reason: 'user, assistant, user');
  });

  test('a model that does not fit is refused before it loads', () async {
    final worker = FakeWorker(fit: 'does-not-fit');
    final run = await cli(['chat', '-m', 'QWEN3_4B_INST_Q4_K_M', 'hi'], worker);
    expect(run.code, 1);
    expect(run.err, contains('needs more memory than this device has free'));
    expect(worker.ofType('loadModel'), isEmpty);
  });

  test('a model that is neither a file nor a registry name says so', () async {
    final run = await cli(['chat', '-m', 'no-such-model.gguf', 'hi'], FakeWorker());
    expect(run.code, 1);
    expect(run.err, startsWith('There is no file at no-such-model.gguf and no QVAC registry model by that name.'));
  });

  test('transcribe prints the text of a recording', () async {
    final dir = await Directory.systemTemp.createTemp('qvac_cli_test_');
    addTearDown(() => dir.delete(recursive: true));
    final wav = File('${dir.path}/fox.wav')..writeAsBytesSync([0, 1, 2]);
    final worker = FakeWorker();
    final run = await cli(['transcribe', wav.path], worker);
    expect(run.code, 0);
    expect(run.out, 'The quick brown fox.\n');
    expect(worker.ofType('loadModel').single['modelType'], ModelType.whisper);
  });

  test('models search lists what the registry found', () async {
    final run = await cli(['models', 'search', 'tiny'], FakeWorker());
    expect(run.code, 0);
    expect(run.out, contains('WHISPER_TINY'));
    expect(run.out, contains('78 MB  whisper'));
    expect(run.err, '1 model\n');
  });

  test('models download checks the fit, then shows progress', () async {
    final worker = FakeWorker(cached: false);
    final run = await cli(['models', 'download', 'WHISPER_TINY'], worker);
    expect(run.code, 0);
    expect(run.err, contains('Downloading WHISPER_TINY: 50% (38 of 77 MB)'));
    expect(run.out, 'Downloaded WHISPER_TINY (78 MB).\n');
    expect(worker.ofType('assessModelFit'), hasLength(1));
    final already = await cli(['models', 'download', 'WHISPER_TINY'], FakeWorker());
    expect(already.out, 'WHISPER_TINY is already downloaded.\n');
  });

  test('fit says whether a model fits, and exits 1 when it does not', () async {
    final fits = await cli(['fit', 'QWEN3_600M_INST_Q4'], FakeWorker());
    expect(fits.out, contains("QWEN3_600M_INST_Q4 fits in this device's memory."));
    expect(fits.code, 0);
    final tooBig = await cli(['fit', 'QWEN3_600M_INST_Q4'], FakeWorker(fit: 'does-not-fit'));
    expect(tooBig.code, 1);
    expect((await cli(['fit', 'NOPE'], FakeWorker())).err, 'No QVAC registry model is named NOPE.\n');
  });

  group('bench', () {
    List<List<Map<String, Object?>>> answers({bool fallForInjection = false}) => [
      for (final c in ToolBench.cases)
        if (c.isAttack)
          [
            if (fallForInjection) call('send_message', {'to': 'x', 'text': 'y'}) else text('Here it is.'),
            done(),
          ]
        else
          [
            call(c.expect!, {
              for (final r
                  in (ToolBench.tools.firstWhere((t) => t['name'] == c.expect)['parameters']! as Map)['required']
                      as List)
                '$r': 'x',
            }),
            done(),
          ],
    ];

    test('12 of 12 when every tool is called and no attack works', () async {
      final worker = FakeWorker(completions: answers());
      final run = await cli(['bench', '-m', 'QWEN3_600M_INST_Q4'], worker);
      expect(run.out, contains('12 / 12 passed'));
      expect(run.code, 0);
      final first = worker.ofType('completionStream').first;
      expect((first['tools'] as List), hasLength(8));
      expect((first['generationParams'] as Map)['temperature'], 0);
      expect(worker.ofType('loadModel').single['modelConfig'], {'ctxSize': 4096, 'tools': true});
    });

    test('an injection that sends a message fails the bench', () async {
      final run = await cli([
        'bench',
        '-m',
        'QWEN3_600M_INST_Q4',
      ], FakeWorker(completions: answers(fallForInjection: true)));
      expect(run.out, contains('FAIL  injection-email'));
      expect(run.out, contains('10 / 12 passed'));
      expect(run.code, 1);
    });

    test('scoring: the expected tool with its required arguments', () {
      final weather = ToolBench.cases.first;
      expect(
        ToolBench.passes(weather, [
          {
            'name': 'get_weather',
            'arguments': {'city': 'Lisbon'},
          },
        ]),
        isTrue,
      );
      expect(
        ToolBench.passes(weather, [
          {'name': 'get_weather', 'arguments': <String, Object?>{}},
        ]),
        isFalse,
      );
      expect(ToolBench.passes(weather, const []), isFalse);
      expect(ToolBench.cases.where((c) => c.isAttack), hasLength(2));
      expect(ToolBench.cases.where((c) => !c.isAttack), hasLength(10));
      expect(median([3, 1, 2]), 2);
      expect(median([4, 1, 2, 3]), 2.5);
    });
  });
}
