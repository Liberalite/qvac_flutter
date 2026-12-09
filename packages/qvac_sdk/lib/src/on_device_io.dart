import 'package:qvac/io.dart';
import 'package:qvac_sdk_desktop/qvac_sdk_desktop.dart';
import 'package:qvac_sdk_platform_interface/qvac_sdk_platform_interface.dart';

import 'backend.dart';
import 'connection.dart';
import 'mobile_worker.dart';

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
/// untested and [allowUntested] is set, such as the iOS Simulator). Anywhere
/// else it throws [QvacNotSupportedException] with the plain reason; on
/// Android and iOS that includes the plugin's own check (Android: API level,
/// 64-bit ARM, emulator; iOS: version, simulator). A worker that fails to
/// start throws its [QvacWorkerException].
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
  if (here.os == QvacOs.android || here.os == QvacOs.ios) {
    // Inside the app on Bare Kit; the worker's output goes to logcat or the
    // Xcode console.
    final QvacMobileWorker worker;
    try {
      worker = await QvacMobileWorker.start(appName: 'qvac_sdk', allowSimulator: allowUntested);
    } on QvacWorkerException catch (e) {
      if (e.code != 'UNSUPPORTED_DEVICE') rethrow;
      throw QvacNotSupportedException(_refused(e, here));
    }
    final os = here.os == QvacOs.ios ? 'iOS' : 'Android';
    return OnDeviceConnection(
      QvacClient(worker),
      support: support,
      description:
          'On this device: QVAC ${worker.runtime.sdkVersion} worker, $os ${worker.runtime.profileName} runtime',
    );
  }
  // A process of its own, from the registered platform package
  // (qvac_sdk_desktop), or from it directly where no plugin was registered,
  // as in a test run.
  final worker =
      await QvacSdkPlatform.instance.startProcessWorker(appName: 'qvac_sdk', onOutput: onOutput) ??
      await QvacSdkDesktop.startWorker(appName: 'qvac_sdk', onOutput: onOutput);
  return OnDeviceConnection(
    QvacClient(worker),
    support: support,
    description: switch (worker) {
      QvacWorker(:final runtime) =>
        'On this device: QVAC ${runtime.sdkVersion} worker, '
            '${runtime.bridgeBundle != null ? 'bundled runtime' : 'installed runtime'}',
      _ => 'On this device: QVAC worker',
    },
  );
}

/// Starts chat on this device, as [connectQvac] does: no server, ever. The
/// backend owns its connection: closing it stops the worker.
Future<QvacChatBackend> startOnDevice({void Function(String line)? onOutput, bool allowUntested = false}) async {
  final connection = await connectQvac(allowUntested: allowUntested, onOutput: onOutput);
  return connection.chatBackend(ownsConnection: true);
}

/// The plugin's refusal, worded by [QvacSupport] from the facts it read on
/// the device (Android's `Build`, iOS's `UIDevice`), so people see one
/// wording; its own sentence otherwise.
QvacSupport _refused(QvacWorkerException e, QvacDevice here) {
  final facts = e.details['reason'];
  if (facts is Map) {
    final device = here.os == QvacOs.ios
        ? QvacDevice(
            os: QvacOs.ios,
            cpu: here.cpu,
            osVersion: facts['osVersion'] as String?,
            ramBytes: (facts['physicalMemory'] as num?)?.toInt() ?? here.ramBytes,
            isPhysicalDevice: facts['simulator'] != true,
          )
        : QvacDevice(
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
    final support = QvacSupport.check(device);
    if (!support.onDevice) return support;
  }
  return QvacSupport(level: QvacSupportLevel.unsupported, reason: e.message, device: here);
}
