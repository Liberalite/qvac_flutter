import 'package:qvac/io.dart';
import 'package:qvac_sdk_platform_interface/qvac_sdk_platform_interface.dart';

/// The macOS, Windows and Linux side of `qvac_sdk`. The QVAC worker runs in
/// a Bare process started from Dart, from the runtime folder the app carries
/// (`dart run qvac:bundle_runtime`), so that part needs no native code. On
/// macOS a small Swift plugin adds the file picker a sandboxed app needs.
/// Flutter calls [registerWith] at startup.
class QvacSdkDesktop extends MethodChannelQvacSdk {
  /// Makes this the `qvac_sdk` implementation in use.
  static void registerWith() => QvacSdkPlatform.instance = QvacSdkDesktop();

  /// Starts the worker in a Bare process: from the runtime folder inside the
  /// app, or the one `dart run qvac:install_runtime` installed.
  static Future<QvacWorker> startWorker({required String appName, void Function(String line)? onOutput}) =>
      QvacWorker.start(onOutput: onOutput, appName: appName);

  @override
  Future<QvacTransport?> startProcessWorker({required String appName, void Function(String line)? onOutput}) =>
      startWorker(appName: appName, onOutput: onOutput);
}
