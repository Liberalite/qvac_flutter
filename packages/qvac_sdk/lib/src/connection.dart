import 'package:qvac/qvac.dart';

import 'backend.dart';
import 'on_device_stub.dart' if (dart.library.io) 'on_device_io.dart' show currentDevice;

/// Where QVAC runs for this app: in a worker on this device (`connectQvac`),
/// or on a QVAC server the app chose itself ([connectQvacServer]). Nothing
/// switches from one to the other by itself.
///
/// Make one per app and hand it to every controller; the controllers never
/// close it. Whoever made it closes it.
sealed class QvacConnection {
  QvacConnection(this.support);

  /// What [QvacSupport] says about this device. For a server connection it
  /// is information only: the server route does not depend on it.
  final QvacSupport support;

  /// Shown to the user: where the models run.
  String get description;

  /// True when inference happens on this device.
  bool get onDevice;

  /// The models the controllers on this connection have loaded: model id to
  /// what it was loaded from (a registry name, a file, a server alias). The
  /// runtime controller reads it to describe each one.
  Map<String, String> get loadedModels => Map.unmodifiable(_loaded);
  final Map<String, String> _loaded = {};

  /// Records that [modelId] was loaded from [source]; [source] null forgets it.
  void trackModel(String modelId, String? source) =>
      source == null ? _loaded.remove(modelId) : _loaded[modelId] = source;

  /// A chat backend on this connection. With [ownsConnection], closing the
  /// backend closes the connection too.
  QvacChatBackend chatBackend({bool ownsConnection = false});

  Future<void> close();
}

/// The QVAC worker on this device, through [client].
final class OnDeviceConnection extends QvacConnection {
  OnDeviceConnection(this.client, {required QvacSupport support, required this.description}) : super(support);

  final QvacClient client;

  @override
  final String description;

  @override
  bool get onDevice => true;

  @override
  QvacChatBackend chatBackend({bool ownsConnection = false}) =>
      ClientChatBackend(client, description: description, closeClient: ownsConnection);

  @override
  Future<void> close() => client.close();
}

/// A server the app chose explicitly. Prompts, audio and documents go to
/// that machine, so this is never picked for the app: QVAC's own promise is
/// that no data leaves the device. A browser has no other route.
///
/// No request is made until the first call.
ServerConnection connectQvacServer(Uri server, {String? apiKey}) =>
    ServerConnection(QvacServerClient(server, apiKey: apiKey), support: QvacSupport.check(currentDevice));

/// A `qvac serve --openai` server, through [server]: see [connectQvacServer].
final class ServerConnection extends QvacConnection {
  ServerConnection(this.server, {required QvacSupport support}) : super(support);

  final QvacServerClient server;

  @override
  String get description => 'QVAC server at ${server.baseUrl.origin}';

  @override
  bool get onDevice => false;

  @override
  QvacChatBackend chatBackend({bool ownsConnection = false}) =>
      ServerChatBackend.client(server, closeClient: ownsConnection);

  @override
  Future<void> close() async => server.close();
}
