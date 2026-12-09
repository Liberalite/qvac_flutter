import 'package:qvac/qvac.dart';

import 'backend.dart';
import 'connection.dart';

/// A web browser: no QVAC worker can run here.
QvacDevice get currentDevice => const QvacDevice.web();

QvacSupport get onDeviceSupport => QvacSupport.check(currentDevice);

String get onDeviceStatus => onDeviceSupport.reason;

bool get onDeviceSupported => false;

/// A browser cannot run the QVAC worker, so this always throws
/// [QvacNotSupportedException] with the reason. A web app reaches QVAC only
/// through a server it chooses itself: [connectQvacServer].
Future<OnDeviceConnection> connectQvac({
  bool allowUntested = false,
  void Function(String line)? onOutput,
  QvacDevice? device,
}) async => throw QvacNotSupportedException(QvacSupport.check(device ?? currentDevice));

Future<QvacChatBackend> startOnDevice({void Function(String line)? onOutput, bool allowUntested = false}) async =>
    (await connectQvac(allowUntested: allowUntested, onOutput: onOutput)).chatBackend(ownsConnection: true);
