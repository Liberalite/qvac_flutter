import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qvac/io.dart' show supportedSdkVersion;
import 'package:qvac_sdk_ios/qvac_sdk_ios.dart';
import 'package:qvac_sdk_platform_interface/qvac_sdk_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('registers itself as the qvac_sdk implementation, over platform channels', () {
    QvacSdkIOS.registerWith();
    expect(QvacSdkPlatform.instance, isA<QvacSdkIOS>());
    expect(QvacSdkPlatform.instance, isA<MethodChannelQvacSdk>());
  });

  test('the worker runs inside the app: no worker process', () async {
    expect(await QvacSdkIOS().startProcessWorker(appName: 'test'), isNull);
  });

  test('the iOS build looks for the runtime of the same QVAC SDK version as package:qvac', () {
    final manifest = File('ios/qvac_sdk_ios/Package.swift').readAsStringSync();
    expect(manifest, contains('let qvacSdkVersion = "$supportedSdkVersion"'));
  });

  test('the Swift package is named as Flutter looks for it, with the plugin and the file picker', () {
    final manifest = File('ios/qvac_sdk_ios/Package.swift').readAsStringSync();
    expect(manifest, contains('.library(name: "qvac-sdk-ios", targets: ["qvac_sdk_ios"])'));
    for (final f in ['QvacSdkPlugin.swift', 'QvacFiles.swift']) {
      expect(File('ios/qvac_sdk_ios/Sources/qvac_sdk_ios/$f').existsSync(), isTrue, reason: f);
    }
  });
}
