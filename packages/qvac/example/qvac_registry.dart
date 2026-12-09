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
    // The registry names models by file; the catalog (QvacModels) names them
    // as the JS SDK does, such as WHISPER_TINY. Match them by source.
    final catalog = {for (final m in QvacModels.byName.values) m.src: m};
    for (final entry in found.take(20)) {
      final m = catalog[entry.src] ?? entry;
      final cached = catalog.containsKey(entry.src) && (await client.getModelInfo(name: m.name)).isCached;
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
