import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:qvac/io.dart' show supportedSdkVersion;
import 'package:qvac_sdk_android/qvac_sdk_android.dart';
import 'package:qvac_sdk_platform_interface/qvac_sdk_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('registers itself as the qvac_sdk implementation, over platform channels', () {
    QvacSdkAndroid.registerWith();
    expect(QvacSdkPlatform.instance, isA<QvacSdkAndroid>());
    expect(QvacSdkPlatform.instance, isA<MethodChannelQvacSdk>());
  });

  test('the worker runs inside the app: no worker process', () async {
    expect(await QvacSdkAndroid().startProcessWorker(appName: 'test'), isNull);
  });

  test('the Android build pins the same QVAC SDK version as package:qvac', () {
    final gradle = File('android/build.gradle.kts').readAsStringSync();
    expect(gradle, contains('val qvacSdkVersion = "$supportedSdkVersion"'));
  });

  test('the Kotlin plugin is where the pubspec says', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    expect(pubspec, contains('package: io.github.liberalite.qvac_sdk'));
    expect(File('android/src/main/kotlin/io/github/liberalite/qvac_sdk/QvacSdkPlugin.kt').existsSync(), isTrue);
  });
}
