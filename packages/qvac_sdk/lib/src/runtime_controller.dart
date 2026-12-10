import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:qvac/qvac.dart';

import 'connection.dart';
import 'feature_controller.dart' show plainError;

/// The on-device worker's state, for a status screen: the device as the
/// worker sees it (`getSystemResources`), what it can do
/// (`getRuntimeCapabilities`), each loaded model (`getLoadedModelInfo`), and
/// whether it is paused (`state`, `suspend`, `resume`).
///
/// With [pauseInBackground] the worker is paused while the app is hidden and
/// resumed when it shows again, as QVAC's own clients do: downloads stall,
/// work already running finishes, and new calls wait for the app to return.
/// On Android and iOS the plugin also suspends Bare Kit itself.
///
/// A QVAC server reports none of this: on a [ServerConnection] [refresh]
/// says so in plain words.
class QvacRuntimeController extends ChangeNotifier {
  QvacRuntimeController(this.connection, {bool pauseInBackground = false}) {
    if (pauseInBackground && connection is OnDeviceConnection) {
      _lifecycle = AppLifecycleListener(onHide: () => unawaited(suspend()), onShow: () => unawaited(resume()));
    }
  }

  /// Shared with other controllers; this one never closes it.
  final QvacConnection connection;
  AppLifecycleListener? _lifecycle;
  bool _disposed = false;

  /// The device as the worker read it at the last [refresh], with a sample
  /// of how busy it was.
  SystemResources? resources;

  /// What the worker can do.
  List<RuntimeCapability> capabilities = const [];

  /// Each model loaded through this connection's controllers, by id.
  Map<String, LoadedModelInfo> models = const {};

  /// Whether the worker is active, or pausing, paused or resuming.
  LifecycleState? state;

  /// When [refresh] last finished.
  DateTime? updatedAt;

  bool busy = false;
  String? error;

  /// Reads everything again.
  Future<void> refresh() => _run(() async {
    final client = _client();
    resources = await client.getSystemResources(sample: true);
    capabilities = await client.getRuntimeCapabilities();
    state = await client.state();
    models = {
      for (final id in connection.loadedModels.keys)
        id: await client.getLoadedModelInfo(modelId: id).catchError((Object _) => LoadedModelInfo({'modelId': id})),
    };
    updatedAt = DateTime.now();
  });

  /// Pauses the worker (see the class comment).
  Future<void> suspend() => _run(() async {
    final client = _client();
    await client.suspend();
    state = await client.state();
  });

  /// Resumes a paused worker.
  Future<void> resume() => _run(() async {
    final client = _client();
    await client.resume();
    state = await client.state();
  });

  QvacClient _client() => switch (connection) {
    OnDeviceConnection(:final client) => client,
    ServerConnection() => throw const QvacException(
      'A QVAC server does not report its device or models. This shows the worker on this device.',
      code: 'NOT_ON_SERVER',
    ),
  };

  Future<void> _run(Future<void> Function() action) async {
    if (_disposed) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      await action();
    } on Object catch (e) {
      error = plainError(e);
    } finally {
      busy = false;
      if (!_disposed) notifyListeners();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _lifecycle?.dispose();
    super.dispose();
  }
}
