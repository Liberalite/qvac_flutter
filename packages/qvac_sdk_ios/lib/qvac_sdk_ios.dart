/// The iOS implementation of `qvac_sdk`. Unofficial, community-built. Apps
/// depend on `qvac_sdk`, which uses this package by itself on iOS.
library;

import 'package:qvac_sdk_platform_interface/qvac_sdk_platform_interface.dart';

/// The iOS side of `qvac_sdk`: the Swift plugin (`QvacSdkPlugin`) runs the
/// QVAC worker in the app on Bare Kit with JavaScriptCore, from the Swift
/// package `dart run qvac:install_ios_runtime` builds, pipes its bytes over
/// platform channels ([MethodChannelQvacSdk]), and shows the Files picker.
/// Flutter calls [registerWith] at startup.
class QvacSdkIOS extends MethodChannelQvacSdk {
  /// Makes this the `qvac_sdk` implementation in use.
  static void registerWith() => QvacSdkPlatform.instance = QvacSdkIOS();
}
