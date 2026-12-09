import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:qvac/io.dart';

/// Where a command reads and writes, and how it reaches the QVAC worker.
/// Tests pass their own; `qvac_cli` uses the terminal and the worker on this
/// computer.
class CliContext {
  CliContext({required this.out, required this.err, required this.input, required this.connect});

  /// The terminal and the worker on this computer.
  factory CliContext.terminal() => CliContext(
    out: stdout,
    err: stderr,
    input: () => stdin.transform(systemEncoding.decoder).transform(const LineSplitter()),
    connect: startOnThisComputer,
  );

  /// Answers and results.
  final StringSink out;

  /// Progress, stats and errors, so [out] stays clean for pipes.
  final StringSink err;

  /// The lines typed in, for interactive chat.
  final Stream<String> Function() input;

  /// Starts or reaches the worker.
  final Future<QvacClient> Function() connect;

  QvacClient? _client;

  /// The worker, started on first use.
  Future<QvacClient> client() async => _client ??= await connect();

  /// Stops the worker if a command started it.
  Future<void> close() async {
    final c = _client;
    _client = null;
    await c?.close();
  }

  /// Loads [model] as [engine]: a QVAC registry name (checked to fit, then
  /// downloaded with progress when it is not cached), or a local file.
  Future<String> load(String model, String engine, {Map<String, Object?>? modelConfig}) async {
    final c = await client();
    final registry = QvacModels.byName[model];
    if (registry == null) {
      if (!File(model).existsSync()) {
        throw QvacException(
          'There is no file at $model and no QVAC registry model by that name. '
          'Give a model file, or a registry name from: qvac_cli models search.',
          code: 'MODEL_NOT_FOUND',
        );
      }
      return c.loadModel(modelSrc: File(model).absolute.path, modelType: engine, modelConfig: modelConfig);
    }
    if (registry.engine != engine) {
      throw QvacException(
        '$model is a ${registry.addon} model, which this command cannot use.',
        code: 'UNSUPPORTED_MODEL',
      );
    }
    await requireFit(c, registry);
    // A cached model reports 100% too; show progress only for a real download.
    final cached = (await c.getModelInfo(name: registry.name)).isCached;
    return c.loadRegistryModel(registry, modelConfig: modelConfig, onProgress: cached ? null : progress(registry));
  }

  /// Throws, with the worker's reason, when [model] does not fit in memory.
  Future<void> requireFit(QvacClient c, QvacModel model) async {
    final fit = await QvacSupport.checkFit(c, [model]);
    if (fit.level == QvacSupportLevel.unsupported) throw QvacException(fit.reason, code: 'MODEL_DOES_NOT_FIT');
  }

  /// A progress line for downloading [model], drawn on [err].
  void Function(ModelProgress) progress(QvacModel model) {
    var last = -1;
    return (p) {
      final percent = p.percentage.floor();
      if (percent == last) return;
      last = percent;
      String mb(num bytes) => (bytes / 1e6).toStringAsFixed(0);
      final total = p.total > 0 ? p.total : model.expectedSize;
      err.write('\rDownloading ${model.name}: $percent% (${mb(p.downloaded)} of ${mb(total)} MB)');
      if (percent >= 100) err.writeln();
    };
  }
}

/// Starts the QVAC worker on this computer, or says in a plain sentence why
/// this computer cannot run it.
Future<QvacClient> startOnThisComputer() async {
  final support = QvacSupport.check(detectQvacDevice());
  if (!support.allows()) throw QvacNotSupportedException(support);
  return QvacClient(await QvacWorker.start(appName: 'qvac_cli'));
}
