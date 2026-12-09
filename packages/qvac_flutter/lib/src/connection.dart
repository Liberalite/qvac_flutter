import 'package:qvac/qvac.dart';

import 'backend.dart';

/// Where QVAC runs for this app: in a worker on this device, or on a QVAC
/// server. `connectQvac` makes one after asking [QvacSupport], and falls back
/// to the server when this device cannot run QVAC.
///
/// Make one per app and hand it to every controller; the controllers never
/// close it. Whoever made it closes it.
sealed class QvacConnection {
  QvacConnection(this.support);

  /// Why this route was taken: the device check, plus why the worker did not
  /// start when that sent the app to the server.
  final QvacSupport support;

  /// Shown to the user: where the models run.
  String get description;

  /// True when inference happens on this device.
  bool get onDevice;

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

/// A `qvac serve --openai` server, through [server].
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
