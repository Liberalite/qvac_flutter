import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qvac_sdk_desktop/qvac_sdk_desktop.dart';
import 'package:qvac_sdk_platform_interface/qvac_sdk_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('registers itself as the qvac_sdk implementation; the file picker goes over a channel', () {
    QvacSdkDesktop.registerWith();
    expect(QvacSdkPlatform.instance, isA<QvacSdkDesktop>());
    expect(QvacSdkPlatform.instance, isA<MethodChannelQvacSdk>());
  });

  test('the Swift package is named as Flutter looks for it, with the file picker', () {
    final manifest = File('macos/qvac_sdk_desktop/Package.swift').readAsStringSync();
    expect(manifest, contains('.library(name: "qvac-sdk-desktop", targets: ["qvac_sdk_desktop"])'));
    final plugin = File('macos/qvac_sdk_desktop/Sources/qvac_sdk_desktop/QvacSdkPlugin.swift').readAsStringSync();
    expect(plugin, contains('FlutterMethodChannel(name: "qvac_sdk/files"'));
  });
}
