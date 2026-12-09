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

/// Runs QVAC on this device, and only here.
///
/// Starts the worker when [QvacSupport] says this device runs QVAC (or it is
/// untested and [allowUntested] is set). Anywhere else it throws
/// [QvacNotSupportedException] with the plain reason; on Android that
/// includes the plugin's own check (API level, 64-bit ARM, emulator). A
/// worker that fails to start throws its [QvacWorkerException].
///
/// It never switches to a QVAC server: prompts would then leave the device,
/// so that route is only ever the app's explicit choice ([connectQvacServer]).
Future<OnDeviceConnection> connectQvac({
  bool allowUntested = false,
  void Function(String line)? onOutput,
  QvacDevice? device,
}) async {
  final here = device ?? currentDevice;
  final support = QvacSupport.check(here);
  if (!support.allows(allowUntested: allowUntested)) throw QvacNotSupportedException(support);
  if (here.os == QvacOs.android) {
    // Inside the app on Bare Kit; the worker's output goes to logcat.
    final QvacAndroidWorker worker;
    try {
      worker = await QvacAndroidWorker.start(appName: 'qvac_flutter');
    } on QvacWorkerException catch (e) {
      if (e.code != 'UNSUPPORTED_DEVICE') rethrow;
      throw QvacNotSupportedException(_refused(e, here));
    }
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
}

/// Starts chat on this device, as [connectQvac] does: no server, ever. The
/// backend owns its connection: closing it stops the worker.
Future<QvacChatBackend> startOnDevice({void Function(String line)? onOutput, bool allowUntested = false}) async {
  final connection = await connectQvac(allowUntested: allowUntested, onOutput: onOutput);
  return connection.chatBackend(ownsConnection: true);
}

/// The plugin's refusal, worded by [QvacSupport] from the facts it read on
/// the phone (`Build`), so people see one wording; its own sentence otherwise.
QvacSupport _refused(QvacWorkerException e, QvacDevice here) {
  final facts = e.details['reason'];
  if (facts is Map) {
    final phone = QvacDevice(
      os: QvacOs.android,
      cpu: facts['is64Bit'] != true
          ? QvacCpu.arm
          : facts['arm64'] == true
          ? QvacCpu.arm64
          : QvacCpu.x64,
      osVersion: '${facts['sdkInt']}',
      ramBytes: here.ramBytes,
      isPhysicalDevice: facts['emulator'] != true,
    );
    final support = QvacSupport.check(phone);
    if (!support.onDevice) return support;
  }
  return QvacSupport(level: QvacSupportLevel.unsupported, reason: e.message, device: here);
}
