import 'package:qvac/qvac.dart';

import 'backend.dart';
import 'connection.dart';

/// A web browser: no QVAC worker can run here.
QvacDevice get currentDevice => const QvacDevice.web();

QvacSupport get onDeviceSupport => QvacSupport.check(currentDevice);

String get onDeviceStatus => onDeviceSupport.reason;

bool get onDeviceSupported => false;

/// On the web QVAC always runs on a [server]; without one this throws.
Future<QvacConnection> connectQvac({
  Uri? server,
  String? apiKey,
  bool allowUntested = false,
  void Function(String line)? onOutput,
  QvacDevice? device,
}) async {
  final support = QvacSupport.check(device ?? currentDevice);
  if (server == null) {
    throw QvacException('${support.reason} No QVAC server is set.', code: 'UNSUPPORTED_PLATFORM');
  }
  return ServerConnection(QvacServerClient(server, apiKey: apiKey), support: support);
}

Future<QvacChatBackend> startOnDevice({
  void Function(String line)? onOutput,
  Uri? fallbackServer,
  String? apiKey,
  bool allowUntested = false,
}) async => (await connectQvac(server: fallbackServer, apiKey: apiKey)).chatBackend(ownsConnection: true);
