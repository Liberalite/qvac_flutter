import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:qvac/qvac.dart';

import 'connection.dart';

/// What the voice and search controllers share: the [connection] they run
/// on, the model they loaded, its download progress, whether they are busy,
/// and the last error in plain words.
abstract class QvacFeatureController extends ChangeNotifier {
  QvacFeatureController(this.connection);

  /// Shared with other controllers; a controller never closes it.
  final QvacConnection connection;

  /// The engine this feature loads on device, such as [ModelType.whisper].
  @protected
  String get modelType;

  /// The `modelConfig` used when [loadModel] gets none.
  @protected
  Map<String, Object?>? get defaultModelConfig => null;

  /// What the model was loaded from: a registry name, a file, a server alias.
  String? modelSource;

  /// The name calls use: the worker's model id, or the server's alias.
  String? modelId;

  bool busy = false;
  String? error;

  /// Download progress (0 to 100) of the model being loaded.
  double? progress;

  /// The worker's fit check of the last registry model loaded on device.
  QvacSupport? fit;

  bool get ready => modelId != null && !busy;

  /// Loads [source]. On device: a registry model by its `QvacModels` name
  /// (such as `WHISPER_TINY`), checked with [QvacSupport.checkFit] and then
  /// downloaded with [progress]; or a model file path or URL. On a server: a
  /// model alias from its `qvac.config.json`. A registry model that does not
  /// fit is refused with the reason, before anything is downloaded.
  Future<void> loadModel(String source, {Map<String, Object?>? modelConfig}) => run(() async {
    switch (connection) {
      case OnDeviceConnection(:final client):
        final config = modelConfig ?? defaultModelConfig;
        final registry = QvacModels.byName[source];
        final String id;
        if (registry != null) {
          final check = fit = await QvacSupport.checkFit(client, [registry]);
          if (check.level == QvacSupportLevel.unsupported) {
            throw QvacException(check.reason, code: 'MODEL_DOES_NOT_FIT');
          }
          id = await client.loadRegistryModel(
            registry,
            modelConfig: config,
            onProgress: (p) {
              progress = p.percentage;
              notifyListeners();
            },
          );
        } else {
          id = await client.loadModel(modelSrc: source, modelType: modelType, modelConfig: config);
        }
        final previous = modelId;
        modelId = id;
        if (previous != null) unawaited(client.unloadModel(previous).catchError((Object _) {}));
      case ServerConnection(:final server):
        final aliases = await server.models();
        if (!aliases.contains(source)) {
          throw unknownServerModel(source, aliases);
        }
        modelId = source;
    }
    modelSource = source;
  });

  /// Runs [action] as this controller's busy work: clears [error] first, and
  /// keeps the error's message in plain words if it fails.
  @protected
  Future<void> run(Future<void> Function() action) async {
    busy = true;
    error = null;
    notifyListeners();
    try {
      await action();
    } on Object catch (e) {
      error = plainError(e);
    } finally {
      busy = false;
      progress = null;
      notifyListeners();
    }
  }
}

/// An error as a person should read it: QVAC's errors and connection errors
/// already carry a plain sentence in `message`; anything else gets one.
String plainError(Object e) => switch (e) {
  QvacException(:final message) || RpcException(:final message) => message,
  FormatException(:final message) => message,
  ArgumentError(:final message) => '$message',
  _ => 'Something went wrong. Try again; if it keeps failing, restart the app.',
};

/// True for the error a cancelled run reports, which is not a failure.
bool isCancelled(Object e) => e is QvacException && e.code == 'CANCELLED';

/// The QVAC server has no model alias [source]: say which ones it has.
QvacException unknownServerModel(String source, List<String> aliases) => QvacException(
  'The QVAC server has no model called "$source". Choose one it offers: ${aliases.join(', ')}.',
  code: 'UNKNOWN_MODEL',
  details: {'model': source, 'offered': aliases},
);
