// Can this computer run QVAC, and do these models fit? No download.
//
//   dart run example/qvac_support.dart [QWEN3_600M_INST_Q4 WHISPER_TINY ...]
import 'dart:io';

import 'package:qvac/io.dart';

Future<void> main(List<String> args) async {
  final device = detectQvacDevice();
  final support = QvacSupport.check(device);
  stdout
    ..writeln('device:  $device')
    ..writeln('verdict: ${support.level.name}${support.onDevice ? ' (on device)' : ' (not supported here)'}')
    ..writeln('why:     ${support.reason}');
  if (!support.allows() || args.isEmpty) return;

  final client = QvacClient(await QvacWorker.start());
  try {
    final models = [
      for (final name in args) QvacModels.byName[name] ?? (throw ArgumentError('No registry model named $name')),
    ];
    final fit = await QvacSupport.checkFit(client, models);
    stdout.writeln('fit:     ${fit.level.name}: ${fit.reason}');
  } finally {
    await client.close();
  }
}
