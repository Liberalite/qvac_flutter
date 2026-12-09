/// The Android implementation of `qvac_sdk`. Unofficial, community-built.
/// Apps depend on `qvac_sdk`, which uses this package by itself on Android.
library;

import 'package:qvac_sdk_platform_interface/qvac_sdk_platform_interface.dart';

/// The Android side of `qvac_sdk`: the Kotlin plugin (`QvacSdkPlugin`) runs
/// the QVAC worker in the app on Bare Kit, from Tether's own Android
/// archive, and pipes its bytes over platform channels
/// ([MethodChannelQvacSdk]). Flutter calls [registerWith] at startup.
class QvacSdkAndroid extends MethodChannelQvacSdk {
  /// Makes this the `qvac_sdk` implementation in use.
  static void registerWith() => QvacSdkPlatform.instance = QvacSdkAndroid();
}
