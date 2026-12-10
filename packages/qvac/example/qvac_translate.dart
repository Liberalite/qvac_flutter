// Translation with an NMT model: `translate`.
//
//   dart run example/qvac_translate.dart "Good morning." [--model BERGAMOT_EN_ES --from en --to es]
import 'dart:io';

import 'package:qvac/io.dart';

import 'common.dart';

Future<void> main(List<String> args) async {
  final text = positional(args).join(' ');
  if (text.isEmpty) {
    stderr.writeln('usage: dart run example/qvac_translate.dart "<text>" [--model BERGAMOT_EN_ES --from en --to es]');
    exitCode = 64;
    return;
  }
  final client = await startClient();
  try {
    final model = option(args, '--model', 'BERGAMOT_EN_ES');
    final engine = QvacModels.byName[model]?.engine ?? 'nmtcpp-translation';
    final from = option(args, '--from', 'en'), to = option(args, '--to', 'es');
    final llm = engine == ModelType.llm;
    // An NMT model is one language pair, named when it loads; a chat model takes it per call.
    final id = await loadFor(
      client,
      model,
      engine,
      config: llm ? null : {'engine': 'Bergamot', 'from': from, 'to': to},
    );
    final run = client.translate(
      modelId: id,
      modelType: llm ? 'llm' : 'nmt',
      text: text,
      from: llm ? from : null,
      to: llm ? to : null,
    );
    await for (final token in run.tokenStream) {
      stdout.write(token);
    }
    stdout.writeln();
    stderr.writeln('${(await run.result).stats}');
  } finally {
    await client.close();
  }
}
