// Retrieval, the first half of RAG: `embedBatch`, `embed` and the worker's
// vector index (`createVectorIndex`), as in @qvac/sdk's rag-turbovec example.
//
//   dart run example/qvac_search.dart "Which moon has methane lakes?" [--model EMBEDDINGGEMMA_300M_Q4_0]
import 'dart:io';
import 'dart:math';

import 'package:qvac/io.dart';

import 'common.dart';

const documents = {
  '1': 'Saturn moon Titan has lakes, clouds, and rain made of liquid methane.',
  '2': 'Solar panels convert sunlight into electricity using photovoltaic cells.',
  '3': 'Honeybees communicate the location of flowers through a waggle dance.',
  '4': 'The Pacific Ocean is the largest and deepest ocean on Earth.',
};

List<double> unit(List<double> v) {
  final n = sqrt(v.fold<double>(0, (s, x) => s + x * x));
  return [for (final x in v) x / (n == 0 ? 1 : n)];
}

Future<void> main(List<String> args) async {
  final query = positional(args).join(' ');
  final client = await startClient();
  try {
    final id = await loadFor(client, option(args, '--model', 'EMBEDDINGGEMMA_300M_Q4_0'), ModelType.embeddings);
    final vectors = (await client.embedBatch(modelId: id, inputs: documents.values.toList())).embedding;
    // Unit vectors, so the index's dot product is cosine similarity.
    final index = await client.createVectorIndex(dim: vectors.first.length);
    await index.add(ids: documents.keys.toList(), vectors: [for (final v in vectors) unit(v)]);
    final q = unit(
      (await client.embed(modelId: id, text: query.isEmpty ? 'Which moon has methane lakes?' : query)).embedding,
    );
    for (final hit in await index.search(query: q, k: 2)) {
      stdout.writeln('${hit.score.toStringAsFixed(3)}  ${documents[hit.id]}');
    }
    await index.dispose();
  } finally {
    await client.close();
  }
}
