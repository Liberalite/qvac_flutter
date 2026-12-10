import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:qvac/qvac.dart';

import 'connection.dart';

/// What every feature controller shares: the [connection] it runs on, the
/// model it loaded, its download progress, whether it is busy, and the last
/// error in plain words.
///
/// A controller never closes [connection]. When it is disposed it unloads
/// the model it loaded, so a page that goes away frees its memory.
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

  /// For a feature a QVAC server does not offer: its name as a sentence
  /// starts, such as `Image generation`. On a [ServerConnection] such a
  /// controller then says, in plain words, that it runs on this device only.
  @protected
  String? get onDeviceOnly => null;

  /// What the model was loaded from: a registry name, a file, a server alias.
  String? modelSource;

  /// The name calls use: the worker's model id, or the server's alias.
  String? modelId;

  /// Loading a model.
  bool busy = false;

  /// A call is running; [stop] ends it.
  bool running = false;
  String? error;

  /// Download progress (0 to 100) of the model being loaded.
  double? progress;

  /// The worker's fit check of the last registry model loaded on device.
  QvacSupport? fit;

  Future<void> Function()? _stop;
  bool _disposed = false;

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
        if (registry != null) {
          await _checkFit(client, QvacLoad.of(registry, modelConfig: config));
          _replace(await client.loadRegistryModel(registry, modelConfig: config, onProgress: _onProgress), source);
        } else {
          _replace(await client.loadModel(modelSrc: source, modelType: modelType, modelConfig: config), source);
        }
      case ServerConnection(:final server):
        if (onDeviceOnly != null) throw notOnServer();
        final aliases = await server.models();
        if (!aliases.contains(source)) {
          throw unknownServerModel(source, aliases);
        }
        modelId = source;
        modelSource = source;
    }
  });

  /// Loads a model made of several registry files, such as an AudioGen or
  /// video model: [model] (or nothing, when every file is named in
  /// [modelConfig]) with its companions in [modelConfig], checked for fit as
  /// that one load before anything is downloaded, then loaded as [label].
  @protected
  Future<void> loadParts({QvacModel? model, required Map<String, Object?> modelConfig, required String label}) =>
      run(() async {
        final client = deviceClient();
        await _checkFit(client, QvacLoad(model: model, modelType: modelType, modelConfig: modelConfig, label: label));
        _replace(
          await client.loadModel(
            modelSrc: model?.src,
            modelType: modelType,
            modelConfig: modelConfig,
            onProgress: _onProgress,
          ),
          label,
        );
      });

  /// Unloads the model this controller loaded, if any.
  Future<void> unloadModel() async {
    final id = modelId;
    if (id == null) return;
    modelId = null;
    modelSource = null;
    connection.trackModel(id, null);
    notifyListeners();
    if (connection case OnDeviceConnection(:final client)) {
      await client.unloadModel(id).catchError((Object _) {});
    }
  }

  /// The worker on this device, or a plain error on a QVAC server for a
  /// feature it does not offer.
  @protected
  QvacClient deviceClient() => switch (connection) {
    OnDeviceConnection(:final client) => client,
    ServerConnection() => throw notOnServer(),
  };

  /// The error a server connection gets for an on-device-only feature.
  @protected
  QvacException notOnServer() => QvacException(
    '${onDeviceOnly ?? 'This'} runs only on this device: a QVAC server does not offer it. '
    'Run QVAC on this device to use it.',
    code: 'NOT_ON_SERVER',
  );

  /// The loaded model's id, or a plain error saying to load one first.
  @protected
  String requireModel() => modelId ?? (throw const QvacException('Load a model for this first.', code: 'NO_MODEL'));

  /// Checks [load] as the worker will load it: a companion file, or an
  /// upscaler without its mode, cannot be checked on its own.
  Future<void> _checkFit(QvacClient client, QvacLoad load) async {
    final check = fit = await QvacSupport.checkFit(client, const [], loads: [load]);
    if (check.level == QvacSupportLevel.unsupported) {
      throw QvacException(check.reason, code: 'MODEL_DOES_NOT_FIT');
    }
  }

  void _onProgress(ModelProgress p) {
    progress = p.percentage;
    notifyListeners();
  }

  void _replace(String id, String source) {
    final previous = modelId;
    modelId = id;
    modelSource = source;
    connection.trackModel(id, source);
    if (previous != null && previous != id) {
      connection.trackModel(previous, null);
      if (connection case OnDeviceConnection(:final client)) {
        unawaited(client.unloadModel(previous).catchError((Object _) {}));
      }
    }
  }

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

  /// Runs one long call of the loaded model on this device: [start] begins
  /// it, each item it streams goes to [onItem] (then listeners hear of it),
  /// and its result is returned. [stop] cancels it in the worker; a stop is
  /// not an error. Returns null when it failed or was stopped, with [error]
  /// set for a failure.
  @protected
  Future<R?> runCall<E, R>(
    QvacRun<E, R> Function(QvacClient client, String modelId) start, {
    void Function(E item)? onItem,
  }) => _guard(() async {
    final run = start(deviceClient(), requireModel());
    final sub = run.listen((item) {
      onItem?.call(item);
      notifyListeners();
    }, onError: (Object _) {}); // the result carries the same error
    _stop = sub.cancel;
    return run.result;
  });

  /// As [runCall], for a call that answers once: [start] gets the request id
  /// it should send, so [stop] can cancel it by that id.
  @protected
  Future<R?> runRequest<R>(Future<R> Function(QvacClient client, String modelId, String requestId) start) => _guard(() {
    final client = deviceClient();
    final requestId = newRequestId();
    _stop = () => client.cancel(requestId: requestId).catchError((Object _) {});
    return start(client, requireModel(), requestId);
  });

  Future<R?> _guard<R>(Future<R> Function() call) async {
    if (running || busy) return null;
    error = null;
    running = true;
    notifyListeners();
    try {
      return await call();
    } on Object catch (e) {
      if (!isCancelled(e)) error = plainError(e);
      return null;
    } finally {
      _stop = null;
      running = false;
      notifyListeners();
    }
  }

  /// Stops the running call, keeping what it made so far.
  Future<void> stop() async {
    final stop = _stop;
    _stop = null;
    await stop?.call();
  }

  /// Tells listeners, unless this controller was disposed: a call that
  /// ends after its page went away changes nothing on screen.
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  /// Clears [error].
  void clearError() {
    error = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    // This controller's own run only: a subclass ends what it started itself.
    final stop = _stop;
    _stop = null;
    if (stop != null) unawaited(stop());
    unawaited(unloadModel());
    super.dispose();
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
