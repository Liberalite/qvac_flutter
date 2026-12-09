import 'package:qvac/io.dart';

import 'android_worker.dart';
import 'backend.dart';
import 'connection.dart';

/// This device as [QvacSupport] reads it (OS, version, CPU, memory).
QvacDevice get currentDevice => detectQvacDevice();

/// Whether QVAC can run on this device, how sure that is, and why.
QvacSupport get onDeviceSupport => QvacSupport.check(currentDevice);

/// Why on-device inference is or is not available here, in plain words.
String get onDeviceStatus => onDeviceSupport.reason;

/// True when QVAC is measured or documented to run on this device.
bool get onDeviceSupported => onDeviceSupport.onDevice;

/// Connects to QVAC the best way this device allows.
///
/// When [QvacSupport] says this device runs QVAC (or it is untested and
/// [allowUntested] is set), starts the worker here. Otherwise, or when the
/// worker fails to start, uses the QVAC [server]. Without a [server] those
/// cases throw a [QvacException] (`UNSUPPORTED_PLATFORM`, or the worker's
/// own error) whose message says why.
Future<QvacConnection> connectQvac({
  Uri? server,
  String? apiKey,
  bool allowUntested = false,
  void Function(String line)? onOutput,
  QvacDevice? device,
}) async {
  final here = device ?? currentDevice;
  final support = QvacSupport.check(here);
  if (support.allows(allowUntested: allowUntested)) {
    try {
      if (here.os == QvacOs.android) {
        // Inside the app on Bare Kit; the worker's output goes to logcat.
        final worker = await QvacAndroidWorker.start(appName: 'qvac_flutter');
        return OnDeviceConnection(
          QvacClient(worker),
          support: support,
          description:
              'On this device: QVAC ${worker.runtime.sdkVersion} worker, Android ${worker.runtime.profileName} runtime',
        );
      }
      final worker = await QvacWorker.start(onOutput: onOutput, appName: 'qvac_flutter');
      final from = worker.runtime.bridgeBundle != null ? 'bundled runtime' : 'installed runtime';
      return OnDeviceConnection(
        QvacClient(worker),
        support: support,
        description: 'On this device: QVAC ${worker.runtime.sdkVersion} worker, $from',
      );
    } on QvacException catch (e) {
      if (server == null) rethrow;
      return ServerConnection(
        QvacServerClient(server, apiKey: apiKey),
        support: QvacSupport(
          level: QvacSupportLevel.unsupported,
          reason: 'The QVAC worker did not start here (${e.code}: ${e.message}), so this app uses the QVAC server.',
          device: support.device,
        ),
      );
    }
  }
  if (server == null) {
    throw QvacException('${support.reason} No QVAC server is set.', code: 'UNSUPPORTED_PLATFORM');
  }
  return ServerConnection(QvacServerClient(server, apiKey: apiKey), support: support);
}

/// Starts chat the best way this device allows: the QVAC worker here when
/// [QvacSupport] says it runs, otherwise (or if the worker fails) the
/// [fallbackServer]. The backend owns its connection: closing it stops the
/// worker.
Future<QvacChatBackend> startOnDevice({
  void Function(String line)? onOutput,
  Uri? fallbackServer,
  String? apiKey,
  bool allowUntested = false,
}) async {
  final connection = await connectQvac(
    server: fallbackServer,
    apiKey: apiKey,
    allowUntested: allowUntested,
    onOutput: onOutput,
  );
  return connection.chatBackend(ownsConnection: true);
}
