// Shared by the examples: start a worker, and load a model by its QVAC
// registry name (downloaded with progress when not cached) or by file path.
import 'dart:io';

import 'package:qvac/io.dart';

/// Starts the QVAC worker on this computer, after the device check.
Future<QvacClient> startClient() async {
  final support = QvacSupport.check(detectQvacDevice());
  if (!support.allows(allowUntested: Platform.environment['QVAC_ALLOW_UNTESTED'] == '1')) {
    stderr.writeln('${support.reason}\n(QVAC_ALLOW_UNTESTED=1 tries anyway where the reason says untested.)');
    exit(69);
  }
  return QvacClient(await QvacWorker.start());
}

/// Loads [source]: a `QvacModels` name such as `WHISPER_TINY`, or a file.
/// A registry model is checked with the worker's fit check first, with the
/// config it loads with.
Future<String> loadFor(QvacClient client, String source, String engine, {Map<String, Object?>? config}) async {
  final registry = QvacModels.byName[source];
  if (registry == null) return client.loadModel(modelSrc: source, modelType: engine, modelConfig: config);
  final fit = await QvacSupport.checkFit(client, const [], loads: [QvacLoad.of(registry, modelConfig: config)]);
  if (fit.level == QvacSupportLevel.unsupported) throw QvacException(fit.reason, code: 'MODEL_DOES_NOT_FIT');
  final info = await client.getModelInfo(name: registry.name);
  if (!info.isCached) {
    stderr.writeln('downloading ${registry.name}, ${(registry.expectedSize / 1e6).toStringAsFixed(1)} MB');
  }
  final id = await client.loadRegistryModel(
    registry,
    modelConfig: config,
    onProgress: (p) => stderr.write('\r  ${p.percentage.toStringAsFixed(0)}%'),
  );
  stderr.writeln();
  return id;
}

/// The value after [flag] in [args], or [fallback].
String option(List<String> args, String flag, String fallback) {
  final i = args.indexOf(flag);
  return i >= 0 && i + 1 < args.length ? args[i + 1] : fallback;
}

/// [args] without any `--flag value` pairs.
List<String> positional(List<String> args) {
  final out = <String>[];
  for (var i = 0; i < args.length; i++) {
    if (args[i].startsWith('--')) {
      i++;
    } else {
      out.add(args[i]);
    }
  }
  return out;
}
