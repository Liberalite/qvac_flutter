import 'package:qvac/qvac.dart';

import 'backend.dart';

/// The web cannot start a QVAC worker: a browser has no Bare runtime.
String get onDeviceStatus => 'The web cannot run the QVAC worker; connect to a QVAC server instead.';

bool get onDeviceSupported => false;

Future<QvacChatBackend> startOnDevice({void Function(String line)? onOutput}) async =>
    throw QvacException(onDeviceStatus, code: 'UNSUPPORTED_PLATFORM');
