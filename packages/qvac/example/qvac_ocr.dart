// The text in an image: `ocr`.
//
//   dart run example/qvac_ocr.dart page.png [--model OCR_LATIN]
import 'dart:io';

import 'package:qvac/io.dart';

import 'common.dart';

Future<void> main(List<String> args) async {
  final images = positional(args);
  if (images.isEmpty) {
    stderr.writeln('usage: dart run example/qvac_ocr.dart <image> [--model OCR_LATIN]');
    exitCode = 64;
    return;
  }
  final client = await startClient();
  try {
    final id = await loadFor(client, option(args, '--model', 'OCR_LATIN'), ModelType.ocr);
    final run = client.ocr(modelId: id, image: QvacMedia.file(File(images.first).absolute.path), paragraph: true);
    for (final block in await run.blocks) {
      final confidence = block.confidence == null ? '' : ' (${(block.confidence! * 100).round()}%)';
      stdout.writeln('${block.text}$confidence');
    }
  } finally {
    await client.close();
  }
}
