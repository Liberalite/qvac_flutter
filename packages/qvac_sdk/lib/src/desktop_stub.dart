/// The macOS, Windows and Linux implementation (`qvac_sdk_desktop`). In a
/// browser there is none: QVAC runs only through a server the app chooses.
abstract final class QvacSdkDesktop {
  /// Nothing to register in a browser.
  static void registerWith() {}
}
