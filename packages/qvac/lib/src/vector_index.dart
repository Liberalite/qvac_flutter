import 'errors.dart';
import 'generated/api.g.dart';
import 'generated/contract.g.dart';
import 'results.dart';

/// A vector index that lives in the worker's memory, the JS SDK's
/// `VectorIndex` handle from `createVectorIndex` and `loadVectorIndex`.
///
/// QVAC 0.26.0 has no single `rag` call: retrieval is `embed` or
/// `embedBatch` plus this index, as in the SDK's
/// `examples/rag/rag-turbovec.js`. Add each document's vector under an id of
/// your choosing, search with a query's vector, and map the ids back to the
/// documents, which stay wherever the app keeps them.
///
/// Scores are dot products: L2-normalize vectors and queries first when
/// cosine similarity is wanted. A worker restart drops the index; [write] a
/// snapshot to keep it.
class VectorIndex {
  VectorIndex._(this._api, Map<String, Object?> opened)
    : indexId = opened['indexId'] as String,
      dim = (opened['dim'] as num).toInt(),
      storage = opened['storage'] as String?,
      _length = (opened['length'] as num?)?.toInt() ?? 0;

  final QvacApi _api;

  /// The worker's id for this index; useful in logs only.
  final String indexId;

  /// The length every vector and query must have.
  final int dim;

  /// A `QvacVectorIndexStorage` value; null after loading a 4-bit snapshot,
  /// as in the JS SDK.
  final String? storage;
  int _length;
  bool _disposed = false;

  /// Live entries, as of the last call that changed or reported it.
  int get length => _length;

  /// Creates an empty index. [storage] defaults to TurboVec 4-bit, which needs
  /// a [dim] divisible by 8 and at most 16384; `QvacVectorIndexStorage.F32`
  /// takes any dimension.
  static Future<VectorIndex> create(QvacApi api, {required int dim, String? storage}) async {
    final reply = await _checked(
      api.vectorIndex(operation: 'create', dim: dim, storage: storage ?? QvacVectorIndexStorage.TURBOVEC_Q4),
      'create',
    );
    return VectorIndex._(api, reply);
  }

  /// Loads a snapshot written by [write].
  static Future<VectorIndex> load(QvacApi api, {required String path}) async =>
      VectorIndex._(api, await _checked(api.vectorIndex(operation: 'load', path: path), 'load'));

  /// Adds [vectors] under [ids] in one batch; returns the new [length]. Ids
  /// are unsigned 64-bit numbers, written as decimal strings or ints.
  Future<int> add({required List<Object> ids, required List<List<double>> vectors}) async {
    _checkRows(vectors, 'vectors');
    final reply = await _call('add', ids: ids, vectors: vectors);
    return _length = (reply['length'] as num).toInt();
  }

  /// The [k] entries nearest [query], best first.
  Future<List<VectorIndexHit>> search({required List<double> query, required int k, List<Object>? allowedIds}) async {
    _checkRows([query], 'query');
    final reply = await _call('search', queries: [query], k: k, allowedIds: allowedIds);
    final results = reply['results'] as List;
    return results.isEmpty ? const [] : _hits(results.first);
  }

  /// One hit list per query row.
  Future<List<List<VectorIndexHit>>> searchMany({required List<List<double>> queries, required int k}) async {
    _checkRows(queries, 'queries');
    final reply = await _call('search', queries: queries, k: k);
    return [for (final row in reply['results'] as List) _hits(row)];
  }

  /// Removes [ids]; each boolean says whether that id was there.
  Future<List<bool>> remove(List<Object> ids) async {
    final reply = await _call('remove', ids: ids);
    _length = (reply['length'] as num).toInt();
    return [for (final b in reply['removed'] as List) b as bool];
  }

  /// Whether the index holds each of [ids].
  Future<List<bool>> contains(List<Object> ids) async {
    final reply = await _call('contains', ids: ids);
    return [for (final b in reply['present'] as List) b as bool];
  }

  /// Writes a checksummed snapshot to [path] (relative paths resolve under
  /// the QVAC data folder) and returns the absolute path written.
  Future<String> write(String path) async => (await _call('write', path: path))['path'] as String;

  /// Frees the worker's memory. Safe to call twice.
  Future<void> dispose() async {
    if (_disposed) return;
    await _call('dispose');
    _disposed = true;
  }

  Future<Map<String, Object?>> _call(
    String operation, {
    List<Object>? ids,
    List<List<double>>? vectors,
    List<List<double>>? queries,
    int? k,
    List<Object>? allowedIds,
    String? path,
  }) => _checked(
    _api.vectorIndex(
      operation: operation,
      indexId: indexId,
      ids: ids,
      vectors: vectors,
      queries: queries,
      k: k,
      allowedIds: allowedIds,
      path: path,
    ),
    operation,
  );

  void _checkRows(List<List<double>> rows, String label) {
    for (var i = 0; i < rows.length; i++) {
      if (rows[i].length != dim) {
        throw ArgumentError('$label[$i] has ${rows[i].length} components, expected $dim');
      }
    }
  }

  static Future<Map<String, Object?>> _checked(Future<Map<String, Object?>> reply, String operation) async {
    final r = await reply;
    if (r['type'] != 'vectorIndex' || r['operation'] != operation) {
      throw QvacException('Unexpected vector index reply to $operation', code: 'INVALID_REPLY', details: r);
    }
    return r;
  }

  static List<VectorIndexHit> _hits(Object? row) => [
    for (final h in row as List) VectorIndexHit.fromJson(h as Map<String, Object?>),
  ];
}
