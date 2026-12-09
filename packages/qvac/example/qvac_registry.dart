// The QVAC model registry: `modelRegistrySearch` and `getModelInfo`. The
// search asks the registry over the network; it downloads no model.
//
//   dart run example/qvac_registry.dart [filter] [--addon whisper]
import 'dart:io';

import 'package:qvac/io.dart';

import 'common.dart';

Future<void> main(List<String> args) async {
  final client = await startClient();
  try {
    final addon = option(args, '--addon', '');
    final found = await client.modelRegistrySearch(
      filter: positional(args).isEmpty ? null : positional(args).join(' '),
      addon: addon.isEmpty ? null : addon,
    );
    for (final m in found.take(20)) {
      final cached = QvacModels.byName.containsKey(m.name) && (await client.getModelInfo(name: m.name)).isCached;
      stdout.writeln(
        '${m.name.padRight(44)} ${(m.expectedSize / 1e6).toStringAsFixed(1).padLeft(9)} MB  ${m.engine}'
        '${cached ? '  (cached)' : ''}',
      );
    }
    stdout.writeln('${found.length} models');
  } finally {
    await client.close();
  }
}
