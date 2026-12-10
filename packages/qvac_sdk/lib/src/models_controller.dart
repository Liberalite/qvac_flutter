import 'package:flutter/foundation.dart';
import 'package:qvac/qvac.dart';

import 'connection.dart';
import 'feature_controller.dart' show plainError;

/// What a [QvacModelsController] knows about one registry model.
class QvacModelStatus {
  QvacModelStatus(this.model);

  final QvacModel model;

  /// What the worker said about it: cached, loaded, sizes.
  ModelInfo? info;

  /// Whether it fits in this device's memory, from the worker's fit check.
  QvacSupport? fit;

  /// Download progress, 0 to 100, while it downloads.
  double? progress;

  /// Its id in the worker, once [QvacModelsController.load] loaded it.
  String? modelId;

  bool busy = false;
  String? error;

  bool get cached => info?.isCached ?? false;
  bool get loaded => modelId != null || (info?.isLoaded ?? false);

  /// False when the fit check said it does not fit.
  bool get fits => fit?.level != QvacSupportLevel.unsupported;
}

/// The QVAC model registry for a download screen: the catalog, filtered;
/// for each model whether it is downloaded and whether it fits
/// ([QvacSupport.checkFit], `getModelInfo`); and downloading or loading it
/// with progress (`downloadAsset`, `loadRegistryModel`). A model that does
/// not fit is refused before anything is downloaded.
///
/// On device only: a QVAC server's models are its own. On a
/// [ServerConnection] each action says so in plain words.
class QvacModelsController extends ChangeNotifier {
  QvacModelsController(this.connection, {this.engines});

  /// Shared with other controllers; this one never closes it.
  final QvacConnection connection;

  /// When set, only models for these engines (such as [ModelType.llm]) are
  /// listed.
  final Set<String>? engines;

  /// Free text the catalog is filtered by: words of the name, engine or
  /// quantization.
  String get query => _query;
  String _query = '';
  set query(String value) {
    _query = value;
    notifyListeners();
  }

  final Map<String, QvacModelStatus> _status = {};
  bool _disposed = false;

  /// The registry models matching [engines] and [query], smallest first,
  /// without renamed ones.
  List<QvacModel> get catalog {
    final words = _query.toLowerCase().split(RegExp(r'\s+')).where((w) => w.isNotEmpty);
    return [
      for (final m in QvacModels.byName.values)
        if (!m.deprecated &&
            (engines == null || engines!.contains(m.engine)) &&
            words.every((w) => '${m.name} ${m.engine} ${m.quantization}'.toLowerCase().contains(w)))
          m,
    ]..sort((a, b) => a.expectedSize.compareTo(b.expectedSize));
  }

  /// What this controller knows about [model].
  QvacModelStatus status(QvacModel model) => _status.putIfAbsent(model.name, () => QvacModelStatus(model));

  /// Asks the worker whether [model] is downloaded and whether it fits.
  Future<void> inspect(QvacModel model) => _run(model, (client, s) async {
    s.info = await client.getModelInfo(name: model.name);
    s.fit = await QvacSupport.checkFit(client, [model]);
  });

  /// Downloads [model] into the worker's cache without loading it. Refused
  /// when it does not fit.
  Future<void> download(QvacModel model) => _run(model, (client, s) async {
    await _fits(client, s);
    await client.downloadAsset(assetSrc: model.src, onProgress: (p) => _progress(s, p));
    s.info = await client.getModelInfo(name: model.name);
  });

  /// Downloads [model] when needed and loads it; returns its id in the
  /// worker, or null when that failed (see the status's error). Refused when
  /// it does not fit.
  Future<String?> load(QvacModel model, {Map<String, Object?>? modelConfig}) async {
    await _run(model, (client, s) async {
      await _fits(client, s);
      final id = await client.loadRegistryModel(model, modelConfig: modelConfig, onProgress: (p) => _progress(s, p));
      s.modelId = id;
      connection.trackModel(id, model.name);
      s.info = await client.getModelInfo(name: model.name);
    });
    return status(model).modelId;
  }

  /// Unloads [model] if this controller loaded it.
  Future<void> unload(QvacModel model) => _run(model, (client, s) async {
    final id = s.modelId;
    if (id == null) return;
    await client.unloadModel(id);
    s.modelId = null;
    connection.trackModel(id, null);
    s.info = await client.getModelInfo(name: model.name);
  });

  Future<void> _fits(QvacClient client, QvacModelStatus s) async {
    final fit = s.fit = await QvacSupport.checkFit(client, [s.model]);
    if (fit.level == QvacSupportLevel.unsupported) throw QvacException(fit.reason, code: 'MODEL_DOES_NOT_FIT');
  }

  void _progress(QvacModelStatus s, ModelProgress p) {
    s.progress = p.percentage;
    if (!_disposed) notifyListeners();
  }

  Future<void> _run(QvacModel model, Future<void> Function(QvacClient client, QvacModelStatus s) action) async {
    final s = status(model);
    if (s.busy || _disposed) return;
    s.busy = true;
    s.error = null;
    notifyListeners();
    try {
      final client = switch (connection) {
        OnDeviceConnection(:final client) => client,
        ServerConnection() => throw const QvacException(
          'A QVAC server keeps its own models. Downloads here are for running QVAC on this device.',
          code: 'NOT_ON_SERVER',
        ),
      };
      await action(client, s);
    } on Object catch (e) {
      s.error = plainError(e);
    } finally {
      s.busy = false;
      s.progress = null;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
