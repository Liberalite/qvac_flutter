import 'package:qvac/io.dart' as q;

/// Starts or returns the [q.QvacClient] a [QvacSession] uses.
typedef QvacConnect = Future<q.QvacClient> Function();

/// One QVAC worker and the models loaded in it, shared by every model a
/// `QvacProvider` makes, so each `Agent` reuses the worker and loaded models
/// instead of starting its own.
///
/// [QvacSession.shared] starts the worker on this computer (macOS, Windows,
/// Linux) the first time a model needs it. In a Flutter app, which also runs
/// on Android and iOS, make one with `qvac_sdk`'s `connectQvac`:
///
/// ```dart
/// final session = QvacSession(connect: () async => (await connectQvac()).client);
/// ```
class QvacSession {
  /// A session that reaches the worker through [connect], called once.
  QvacSession({required QvacConnect connect}) : _connect = connect;

  /// The worker on this computer, started on first use, once per process.
  static final QvacSession shared = QvacSession(connect: _startOnThisComputer);

  final QvacConnect _connect;
  Future<q.QvacClient>? _client;
  final Map<String, Future<String>> _loaded = {};

  /// The connected client; connects on the first call.
  Future<q.QvacClient> get client => _client ??= _connect().catchError((Object e) {
    _client = null; // let a later call try again
    throw e;
  });

  /// The id of [model] loaded as [modelType] (`q.ModelType.llm`,
  /// `q.ModelType.embeddings`), loading it on the first call.
  ///
  /// [model] is a QVAC registry name such as `QWEN3_600M_INST_Q4`, which
  /// downloads on first use once the worker says it fits in memory, or the
  /// path of a local model file.
  Future<String> load(String model, String modelType, {Map<String, Object?>? modelConfig}) {
    final key = '$modelType|$model|${modelConfig ?? const {}}';
    return _loaded[key] ??= _load(model, modelType, modelConfig).catchError((Object e) {
      _loaded.remove(key);
      throw e;
    });
  }

  Future<String> _load(String model, String modelType, Map<String, Object?>? modelConfig) async {
    final c = await client;
    final registry = q.QvacModels.byName[model];
    if (registry != null) {
      if (registry.engine != modelType) {
        throw q.QvacException(
          '$model is a ${registry.addon} model; this needs '
          '${modelType == q.ModelType.embeddings ? 'an embeddings' : 'a chat'} model.',
          code: 'UNSUPPORTED_MODEL',
          details: {'model': model, 'engine': registry.engine},
        );
      }
      final fit = await q.QvacSupport.checkFit(c, [registry]);
      if (fit.level == q.QvacSupportLevel.unsupported) throw q.QvacNotSupportedException(fit);
      return c.loadRegistryModel(registry, modelConfig: modelConfig);
    }
    if (!model.contains('/') && !model.contains(r'\')) {
      throw q.QvacException(
        'No QVAC registry model is named $model. Use a registry name such as QWEN3_600M_INST_Q4, '
        'or the full path of a model file.',
        code: 'MODEL_NOT_FOUND',
        details: {'model': model},
      );
    }
    return c.loadModel(modelSrc: model, modelType: modelType, modelConfig: modelConfig);
  }

  /// Stops the worker. The next model that needs it starts it again.
  Future<void> close() async {
    final pending = _client;
    _client = null;
    _loaded.clear();
    if (pending != null) await (await pending).close();
  }
}

Future<q.QvacClient> _startOnThisComputer() async {
  final support = q.QvacSupport.check(q.detectQvacDevice());
  if (!support.allows()) throw q.QvacNotSupportedException(support);
  return q.QvacClient(await q.QvacWorker.start(appName: 'dartantic_qvac'));
}
