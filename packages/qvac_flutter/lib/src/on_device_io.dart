import 'dart:io';

import 'package:qvac/io.dart';

import 'backend.dart';

/// Why on-device inference is or is not available on this platform.
String get onDeviceStatus {
  if (Platform.isMacOS || Platform.isWindows || Platform.isLinux) {
    return 'Runs the QVAC worker on this computer through Bare.';
  }
  if (Platform.isAndroid) return 'Android: planned through QVAC\'s Kotlin SDK (docs/ROADMAP.md, phase 2).';
  if (Platform.isIOS) return 'iOS: planned through Bare Kit for Swift (docs/ROADMAP.md, phase 3).';
  return 'Not supported on ${Platform.operatingSystem}.';
}

bool get onDeviceSupported => Platform.isMacOS || Platform.isWindows || Platform.isLinux;

/// Starts the QVAC worker on this computer.
Future<QvacChatBackend> startOnDevice({void Function(String line)? onOutput}) async {
  if (!onDeviceSupported) throw QvacException(onDeviceStatus, code: 'UNSUPPORTED_PLATFORM');
  final worker = await QvacWorker.start(onOutput: onOutput, appName: 'qvac_flutter');
  final from = worker.runtime.bridgeBundle != null ? 'bundled runtime' : 'installed runtime';
  return ClientChatBackend(
    QvacClient(worker),
    description: 'On this device: QVAC ${worker.runtime.sdkVersion} worker, $from',
  );
}
