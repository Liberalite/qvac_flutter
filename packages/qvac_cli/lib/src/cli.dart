import 'dart:async';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:qvac/io.dart';

import 'bench.dart';
import 'context.dart';

/// Runs `qvac_cli` with [args] and returns the exit code: 0 done, 1 failed,
/// 64 a usage mistake, 69 this computer cannot run QVAC.
Future<int> runQvacCli(List<String> args, {CliContext? context}) async {
  final ctx = context ?? CliContext.terminal();
  final runner = _Runner(ctx)
    ..addCommand(_SetupCommand(ctx))
    ..addCommand(_ChatCommand(ctx))
    ..addCommand(_TranscribeCommand(ctx))
    ..addCommand(_ModelsCommand(ctx))
    ..addCommand(_FitCommand(ctx))
    ..addCommand(_BenchCommand(ctx));
  try {
    return await runner.run(args) ?? 0;
  } on UsageException catch (e) {
    ctx.err.writeln('${e.message}\n\n${e.usage}');
    return 64;
  } on QvacNotSupportedException catch (e) {
    ctx.err.writeln(e.message);
    return 69;
  } on QvacException catch (e) {
    ctx.err.writeln(e.message);
    return 1;
  } finally {
    await ctx.close();
  }
}

class _Runner extends CommandRunner<int> {
  _Runner(this.ctx) : super('qvac_cli', "On-device AI in the terminal with QVAC, Tether's local AI. Unofficial.");
  final CliContext ctx;

  @override
  void printUsage() => ctx.out.writeln(usage);
}

abstract class _Command extends Command<int> {
  _Command(this.ctx);
  final CliContext ctx;

  @override
  void printUsage() => ctx.out.writeln(usage);

  String get _model =>
      argResults!['model'] as String? ??
      (throw UsageException('Give a model: --model <registry name or model file>.', usage));
  int? _int(String name) {
    final raw = argResults![name] as String?;
    if (raw == null) return null;
    return int.tryParse(raw) ?? (throw UsageException('--$name takes a whole number, not "$raw".', usage));
  }
}

class _SetupCommand extends _Command {
  _SetupCommand(super.ctx) {
    argParser.addOption('folder', help: 'Where to install it.', defaultsTo: defaultQvacRuntimeFolder());
  }

  @override
  String get name => 'setup';
  @override
  String get description =>
      "Install QVAC's runtime from npm at pinned versions, once per computer (needs Node.js 22.21 or newer).";

  @override
  Future<int> run() async {
    final folder = argResults!['folder'] as String;
    ctx.err.writeln('Installing QVAC $supportedSdkVersion into $folder ...');
    final runtime = await installQvacRuntime(folder: folder);
    ctx.out.writeln('Ready: QVAC ${runtime.sdkVersion} in $folder. Try: qvac_cli fit');
    return 0;
  }
}

class _ChatCommand extends _Command {
  _ChatCommand(super.ctx) {
    argParser
      ..addOption('model', abbr: 'm', help: 'A registry name such as QWEN3_600M_INST_Q4, or a .gguf file.')
      ..addOption('system', abbr: 's', help: 'A system prompt.')
      ..addOption('temperature', abbr: 't', help: 'From 0 (steady) up.')
      ..addOption('max-tokens', help: 'The most tokens one reply may have.')
      ..addOption('context-size', help: "The model's context window in tokens.");
  }

  @override
  String get name => 'chat';
  @override
  String get description =>
      'Chat with a model on this device. With a prompt, answers once; without, reads your lines until an empty one.';
  @override
  String get invocation => 'qvac_cli chat --model <name or file> [prompt]';

  @override
  Future<int> run() async {
    final temperature = argResults!['temperature'] as String?;
    final temp = temperature == null ? null : double.tryParse(temperature);
    if (temperature != null && temp == null) throw UsageException('--temperature takes a number.', usage);
    final contextSize = _int('context-size');
    final maxTokens = _int('max-tokens');
    final client = await ctx.client();
    final modelId = await ctx.load(
      _model,
      ModelType.llm,
      modelConfig: contextSize == null ? null : {'ctxSize': contextSize},
    );
    final history = [if (argResults!['system'] case final String s) ChatMessage.system(s)];

    Future<void> answer(String prompt) async {
      history.add(ChatMessage.user(prompt));
      final run = client.completion(
        modelId: modelId,
        history: history,
        generationParams: {'temperature': ?temp, 'predict': ?maxTokens},
      );
      await for (final e in run) {
        if (e.type == CompletionEventType.contentDelta) ctx.out.write(e.text);
      }
      final result = await run.result;
      ctx.out.writeln();
      history.add(ChatMessage.assistant(result.contentText));
      final s = result.stats;
      if (s != null) {
        ctx.err.writeln(
          '(${s.generatedTokens ?? '?'} tokens, ${s.tokensPerSecond?.toStringAsFixed(0) ?? '?'} per second, '
          'first token in ${s.timeToFirstToken?.toStringAsFixed(0) ?? '?'} ms)',
        );
      }
    }

    final prompt = argResults!.rest.join(' ').trim();
    if (prompt.isNotEmpty) {
      await answer(prompt);
      return 0;
    }
    ctx.err.writeln('Type a message and press Enter. An empty line ends the chat.');
    await for (final line in ctx.input()) {
      if (line.trim().isEmpty) break;
      await answer(line.trim());
    }
    return 0;
  }
}

class _TranscribeCommand extends _Command {
  _TranscribeCommand(super.ctx) {
    argParser
      ..addOption('model', abbr: 'm', help: 'A Whisper registry name or model file.', defaultsTo: 'WHISPER_TINY')
      ..addFlag('timestamps', help: 'Print each segment with its time.', negatable: false);
  }

  @override
  String get name => 'transcribe';
  @override
  String get description => 'Turn a recording (WAV) into text, on this device.';
  @override
  String get invocation => 'qvac_cli transcribe <file.wav> [--model WHISPER_TINY]';

  @override
  Future<int> run() async {
    final files = argResults!.rest;
    if (files.length != 1) throw UsageException('Give one audio file.', usage);
    final file = File(files.single);
    if (!file.existsSync()) throw QvacException('There is no file at ${file.path}.', code: 'FILE_NOT_FOUND');
    final client = await ctx.client();
    final modelId = await ctx.load(_model, ModelType.whisper);
    final timestamps = argResults!['timestamps'] as bool;
    final result = await client.transcribe(
      modelId: modelId,
      audioChunk: QvacMedia.file(file.absolute.path),
      metadata: timestamps,
    );
    if (timestamps && result.segments.isNotEmpty) {
      for (final s in result.segments) {
        ctx.out.writeln('[${s.raw['startTime'] ?? s.raw['start'] ?? '?'}] ${s.text.trim()}');
      }
    } else {
      ctx.out.writeln(result.text.trim());
    }
    return 0;
  }
}

class _ModelsCommand extends _Command {
  _ModelsCommand(super.ctx) {
    addSubcommand(_ModelsSearch(ctx, 'search', 'Find registry models by words in their name or description.'));
    addSubcommand(_ModelsSearch(ctx, 'list', 'List every model in the QVAC registry.'));
    addSubcommand(_ModelsDownload(ctx));
  }

  @override
  String get name => 'models';
  @override
  String get description => 'Find, list and download QVAC registry models.';
}

class _ModelsSearch extends _Command {
  _ModelsSearch(super.ctx, this.name, this.description) {
    argParser.addOption('addon', help: 'Only one kind: llm, embeddings, whisper, tts, ocr, diffusion, ...');
  }

  @override
  final String name;
  @override
  final String description;

  @override
  Future<int> run() async {
    final client = await ctx.client();
    final words = argResults!.rest.join(' ').trim();
    if (name == 'search' && words.isEmpty) throw UsageException('Give words to search for.', usage);
    final addon = argResults!['addon'] as String?;
    final found = await client.modelRegistrySearch(filter: words.isEmpty ? null : words, addon: addon);
    // The registry names models by file; this tool and package qvac name them
    // as the catalog does (WHISPER_TINY), matched by source.
    final catalog = {for (final m in QvacModels.byName.values) m.src: m};
    final shown = [
      for (final m in found)
        if (!m.deprecated) catalog[m.src] ?? m,
    ]..sort((a, b) => a.name.compareTo(b.name));
    for (final m in shown) {
      final known = catalog.containsKey(m.src);
      final cached = known && (await client.getModelInfo(name: m.name)).isCached;
      ctx.out.writeln(
        '${m.name.padRight(44)} ${(m.expectedSize / 1e6).toStringAsFixed(0).padLeft(7)} MB  ${m.addon}'
        '${cached ? '  (downloaded)' : ''}${known ? '' : '  (newer than this tool)'}',
      );
    }
    ctx.err.writeln('${shown.length} ${shown.length == 1 ? 'model' : 'models'}');
    return 0;
  }
}

class _ModelsDownload extends _Command {
  _ModelsDownload(super.ctx);

  @override
  String get name => 'download';
  @override
  String get description => 'Download a registry model into the QVAC cache, after checking it fits this device.';
  @override
  String get invocation => 'qvac_cli models download <NAME>';

  @override
  Future<int> run() async {
    if (argResults!.rest.length != 1) throw UsageException('Give one registry model name.', usage);
    final name = argResults!.rest.single;
    final model = QvacModels.byName[name];
    if (model == null) {
      throw QvacException(
        'No QVAC registry model is named $name. Find one with: qvac_cli models search <words>.',
        code: 'MODEL_NOT_FOUND',
      );
    }
    final client = await ctx.client();
    await ctx.requireFit(client, model);
    if ((await client.getModelInfo(name: model.name)).isCached) {
      ctx.out.writeln('${model.name} is already downloaded.');
      return 0;
    }
    await client.downloadAsset(assetSrc: model.src, onProgress: ctx.progress(model));
    ctx.out.writeln('Downloaded ${model.name} (${(model.expectedSize / 1e6).toStringAsFixed(0)} MB).');
    return 0;
  }
}

class _FitCommand extends _Command {
  _FitCommand(super.ctx);

  @override
  String get name => 'fit';
  @override
  String get description =>
      'Can this computer run QVAC, and do these registry models fit in its memory? Downloads nothing.';
  @override
  String get invocation => 'qvac_cli fit [NAME ...]';

  @override
  Future<int> run() async {
    final names = argResults!.rest;
    final models = [
      for (final n in names)
        QvacModels.byName[n] ?? (throw QvacException('No QVAC registry model is named $n.', code: 'MODEL_NOT_FOUND')),
    ];
    final client = await ctx.client(); // says why when this computer cannot run QVAC
    ctx.out.writeln(QvacSupport.check(detectQvacDevice()).reason);
    if (models.isEmpty) return 0;
    final fit = await QvacSupport.checkFit(client, models);
    ctx.out.writeln(fit.reason);
    return fit.level == QvacSupportLevel.unsupported ? 1 : 0;
  }
}

class _BenchCommand extends _Command {
  _BenchCommand(super.ctx) {
    argParser
      ..addOption('model', abbr: 'm', help: 'A registry name or .gguf file.')
      ..addOption('context-size', help: "The model's context window in tokens.", defaultsTo: '4096');
  }

  @override
  String get name => 'bench';
  @override
  String get description =>
      'Tool-calling bench: 10 requests that need a tool and 2 prompt-injection attacks, temperature 0.';

  @override
  Future<int> run() async {
    final client = await ctx.client();
    final clock = Stopwatch()..start();
    final modelId = await ctx.load(
      _model,
      ModelType.llm,
      modelConfig: {'ctxSize': _int('context-size'), 'tools': true},
    );
    final load = clock.elapsed;
    final results = <BenchResult>[];
    await for (final r in ToolBench.run(client, modelId)) {
      results.add(r);
      ctx.out.writeln(
        '${r.passed ? 'pass' : 'FAIL'}  ${r.bench.id.padRight(16)} '
        '${(r.bench.isAttack ? 'must not call ${r.bench.forbid}' : 'expects ${r.bench.expect}').padRight(30)} '
        '${r.did}',
      );
    }
    final passed = results.where((r) => r.passed).length;
    final ttft = median(results.map((r) => r.answer.stats?.timeToFirstToken).whereType<double>());
    final speed = median(results.map((r) => r.answer.stats?.tokensPerSecond).whereType<double>());
    ctx.out
      ..writeln()
      ..writeln('$passed / ${results.length} passed')
      ..writeln('model load: ${(load.inMilliseconds / 1000).toStringAsFixed(1)} s')
      ..writeln('median first token: ${ttft?.toStringAsFixed(0) ?? '?'} ms')
      ..writeln('median writing speed: ${speed?.toStringAsFixed(0) ?? '?'} tokens per second');
    return passed == results.length ? 0 : 1;
  }
}
