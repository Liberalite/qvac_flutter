/// The contract between `qvac_sdk` and its platform packages. Unofficial,
/// community-built.
///
/// Apps use `package:qvac_sdk`; this package is for a new platform's
/// implementation of it. [QvacSdkPlatform] has three parts: starting the
/// QVAC worker as a process of its own (macOS, Windows, Linux, in
/// `qvac_sdk_desktop`), the byte pipe to a worker that runs inside the app
/// (Android, iOS: `qvac_sdk_android`, `qvac_sdk_ios`), and the system's file
/// picker. [MethodChannelQvacSdk] is the platform-channel implementation the
/// native packages share.
library;

export 'src/method_channel.dart';
export 'src/platform.dart';
