/// The macOS, Windows and Linux side of the plugin. It needs no native code:
/// on these systems [connectQvac] starts the QVAC worker in a Bare process
/// from Dart, from the runtime folder the app carries. Flutter calls
/// [registerWith] at startup.
///
/// [connectQvac]: https://pub.dev/documentation/qvac_sdk/latest/qvac_sdk/connectQvac.html
abstract final class QvacSdkDesktop {
  /// Nothing to register.
  static void registerWith() {}
}
