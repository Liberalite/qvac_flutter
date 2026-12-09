import 'package:dartantic_interface/dartantic_interface.dart';
import 'package:qvac/qvac.dart' as q;

import 'session.dart';

/// A QVAC embeddings model on this device, such as `EMBEDDINGGEMMA_300M_Q4_0`.
class QvacEmbeddingsModel extends EmbeddingsModel<EmbeddingsModelOptions> {
  QvacEmbeddingsModel({required super.name, required this.session, EmbeddingsModelOptions? defaultOptions})
    : super(defaultOptions: defaultOptions ?? const EmbeddingsModelOptions());

  /// The worker and loaded models this model uses.
  final QvacSession session;

  Future<(q.QvacClient, String)> _ready() async =>
      (await session.client, await session.load(name, q.ModelType.embeddings));

  @override
  Future<EmbeddingsResult> embedQuery(String query, {EmbeddingsModelOptions? options}) async {
    final (client, modelId) = await _ready();
    final result = await client.embed(modelId: modelId, text: query);
    return EmbeddingsResult(
      output: result.embedding,
      finishReason: FinishReason.stop,
      metadata: {'model': name, 'stats': ?result.stats},
      usage: null,
    );
  }

  @override
  Future<BatchEmbeddingsResult> embedDocuments(List<String> texts, {EmbeddingsModelOptions? options}) async {
    if (texts.isEmpty) {
      return BatchEmbeddingsResult(
        output: const [],
        finishReason: FinishReason.stop,
        metadata: {'model': name},
        usage: null,
      );
    }
    final (client, modelId) = await _ready();
    final result = await client.embedBatch(modelId: modelId, inputs: texts);
    return BatchEmbeddingsResult(
      output: result.embedding,
      finishReason: FinishReason.stop,
      metadata: {'model': name, 'stats': ?result.stats},
      usage: null,
    );
  }

  /// The worker and the loaded model stay up; stop them with
  /// [QvacSession.close].
  @override
  void dispose() {}
}
