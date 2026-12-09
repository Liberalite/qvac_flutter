import 'dart:math';

import 'package:qvac/qvac.dart';

import 'connection.dart';
import 'feature_controller.dart';

/// One search result: a document and how close it is to the query (cosine
/// similarity, 1 is identical).
class QvacSearchHit {
  const QvacSearchHit({required this.id, required this.text, required this.score});
  final String id;
  final String text;
  final double score;

  @override
  String toString() => 'QvacSearchHit($id, ${score.toStringAsFixed(3)})';
}

/// Search by meaning over the app's own documents: embeddings from a QVAC
/// model, on this device or on a QVAC server, ranked here by exact cosine
/// similarity. The retrieval half of RAG: put the best hits in a chat
/// prompt.
///
/// It keeps every vector in memory and compares the query with each, which
/// suits a few thousand documents. For more, use the worker's own index,
/// `QvacClient.createVectorIndex`.
class QvacSearchController extends QvacFeatureController {
  QvacSearchController(super.connection);

  @override
  String get modelType => ModelType.embeddings;

  /// The documents by id.
  final Map<String, String> documents = {};
  final Map<String, List<double>> _vectors = {};

  /// The last search's hits, best first.
  List<QvacSearchHit> results = const [];
  String? lastQuery;

  /// Embeds [docs] (id to text) in one batch and keeps them for [search].
  /// An id already present is replaced.
  Future<void> addDocuments(Map<String, String> docs) => run(() async {
    if (docs.isEmpty) return;
    final vectors = await _embed(docs.values.toList());
    var i = 0;
    for (final MapEntry(:key, :value) in docs.entries) {
      documents[key] = value;
      _vectors[key] = _unit(vectors[i++]);
    }
  });

  /// Finds the [k] documents closest in meaning to [query] into [results].
  Future<void> search(String query, {int k = 3}) => run(() async {
    if (query.trim().isEmpty || _vectors.isEmpty) {
      results = const [];
      return;
    }
    final q = _unit((await _embed([query])).single);
    final hits = [
      for (final MapEntry(:key, :value) in _vectors.entries)
        QvacSearchHit(id: key, text: documents[key]!, score: _dot(q, value)),
    ]..sort((a, b) => b.score.compareTo(a.score));
    results = hits.take(k).toList();
    lastQuery = query;
  });

  void clearDocuments() {
    documents.clear();
    _vectors.clear();
    results = const [];
    lastQuery = null;
    notifyListeners();
  }

  Future<List<List<double>>> _embed(List<String> texts) async {
    final id = modelId;
    if (id == null) throw const QvacException('Load a search model first.', code: 'NO_MODEL');
    return switch (connection) {
      OnDeviceConnection(:final client) => (await client.embedBatch(modelId: id, inputs: texts)).embedding,
      ServerConnection(:final server) => await server.embeddings(model: id, input: texts),
    };
  }

  static List<double> _unit(List<double> v) {
    final norm = sqrt(v.fold<double>(0, (s, x) => s + x * x));
    return norm == 0 ? v : [for (final x in v) x / norm];
  }

  static double _dot(List<double> a, List<double> b) {
    if (a.length != b.length) {
      throw QvacException(
        'The documents were indexed with a different search model. Add them again with this model.',
        code: 'DIM_MISMATCH',
        details: {'query': a.length, 'document': b.length},
      );
    }
    var s = 0.0;
    for (var i = 0; i < a.length; i++) {
      s += a[i] * b[i];
    }
    return s;
  }
}
