// A new platform for qvac_sdk: extend QvacSdkPlatform and register it from
// the package's `registerWith` (named as `dartPluginClass` in its pubspec).
// Apps never do this: they depend on qvac_sdk and call connectQvac().
import 'package:flutter/foundation.dart';
import 'package:qvac/qvac.dart' show QvacTransport;
import 'package:qvac_sdk_platform_interface/qvac_sdk_platform_interface.dart';

/// A platform whose QVAC worker runs inside the app, behind a byte pipe: the
/// native side starts it and moves its bytes; qvac_sdk runs the rest in Dart.
class MyPlatformQvac extends QvacSdkPlatform {
  /// Flutter calls this at startup.
  static void registerWith() => QvacSdkPlatform.instance = MyPlatformQvac();

  /// Gets every byte the worklet sends.
  void Function(Uint8List bytes)? onBytes;

  @override
  Future<QvacTransport?> startProcessWorker({required String appName, void Function(String line)? onOutput}) async =>
      null; // not a process: the worker runs inside the app

  @override
  Future<Map<Object?, Object?>> startPipe({
    required int startTimeoutMs,
    required int graceMs,
    required int memoryLimitBytes,
    required bool allowSimulator,
  }) async {
    // Start the worklet here, then answer what the device is.
    return {'id': 1, 'platform': 'myos', 'homeDir': '/data/qvac', 'deviceBrand': 'Acme', 'deviceModel': 'One'};
  }

  @override
  void writePipe(Uint8List bytes) {
    // Hand the bytes to the worklet, in order.
  }

  @override
  void setPipeHandlers({
    required void Function(Uint8List bytes) onBytes,
    required void Function(int? id, int? code, String? message) onExit,
  }) => this.onBytes = onBytes;

  @override
  Future<int?> stopPipe() async => 0;

  @override
  Future<void> suspendPipe({required int lingerMs}) async {}

  @override
  Future<void> resumePipe() async {}
}

void main() {
  MyPlatformQvac.registerWith();
  debugPrint('qvac_sdk now runs on ${QvacSdkPlatform.instance.runtimeType}');
}
