// QvacMobileWorker and connectQvac's Android and iOS routes, against a
// scripted native side (Kotlin or Swift): the two platform channels the
// plugin opens, answered here with real bare-rpc frames.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qvac/io.dart' show supportedSdkVersion;
import 'package:qvac_flutter/qvac_flutter.dart';

const _control = MethodChannel('qvac_flutter/worker');
const _ipc = 'qvac_flutter/ipc';

const _phone = QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm64, osVersion: '35', isPhysicalDevice: true);

const _iphone = QvacDevice(
  os: QvacOs.ios,
  cpu: QvacCpu.arm64,
  osVersion: '17.4',
  isPhysicalDevice: true,
  ramBytes: 3976200192, // an iPhone 11 is sold as 4 GB
);

/// Plays the plugin's native side: answers `start` and `stop` as the Kotlin
/// side does (or the Swift side, with [ios]), decodes every bare-rpc request
/// Dart writes, and answers it as the worker would.
class FakeNative {
  FakeNative({this.ios = false});

  final bool ios;
  final calls = <MethodCall>[];
  final requests = <Map<String, Object?>>[];
  PlatformException? startError;
  bool answer = true;
  var _id = 0;

  int get id => _id;

  TestDefaultBinaryMessenger get _messenger => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  void install() {
    _messenger.setMockMethodCallHandler(_control, (call) async {
      calls.add(call);
      switch (call.method) {
        case 'start':
          if (startError != null) throw startError!;
          _id++;
          final profile = jsonEncode({
            'name': 'aio',
            'sdkVersion': '0.26.0',
            'capabilities': ['LLM', 'EMBEDDINGS'],
          });
          return ios
              ? {
                  'id': _id,
                  'platform': 'ios',
                  'homeDir': '/var/mobile/Containers/Data/Application/X/Library/Application Support/qvac',
                  'deviceBrand': 'Apple',
                  'deviceModel': 'iPhone12,1',
                  'osVersion': '17.4',
                  'profile': profile,
                }
              : {
                  'id': _id,
                  'homeDir': '/data/user/0/io.example/files',
                  'deviceBrand': 'Google',
                  'deviceModel': 'Pixel 8a',
                  'sdkInt': 35,
                  'profile': profile,
                };
        case 'stop':
          return 0;
      }
      return null;
    });
    _messenger.setMockMessageHandler(_ipc, (data) async {
      final message = decodeFrame(Uint8List.fromList(data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes)));
      if (message is RequestMessage) {
        final payload = jsonDecode(utf8.decode(message.data!)) as Map<String, Object?>;
        requests.add(payload);
        if (answer) {
          final reply = {'type': payload['type'], 'success': true};
          Future.microtask(() => send(encodeResponse(message.id, data: utf8.encode(jsonEncode(reply)))));
        }
      }
      return null;
    });
  }

  void uninstall() {
    _messenger.setMockMethodCallHandler(_control, null);
    _messenger.setMockMessageHandler(_ipc, null);
  }

  Future<void> send(Uint8List bytes) => _messenger.handlePlatformMessage(_ipc, ByteData.sublistView(bytes), (_) {});

  Future<void> exited(int id, {int? code, String? message}) => _messenger.handlePlatformMessage(
    _control.name,
    const StandardMethodCodec().encodeMethodCall(MethodCall('exited', {'id': id, 'code': code, 'message': message})),
    (_) {},
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FakeNative fake;
  setUp(() => fake = FakeNative()..install());
  tearDown(() => fake.uninstall());

  group('QvacMobileWorker on Android', () {
    test('starts, configures the worker as QVAC\'s Kotlin transport does, calls, stops', () async {
      final worker = await QvacMobileWorker.start(suspendInBackground: false);
      expect(fake.calls.first.method, 'start');
      expect(fake.calls.first.arguments, {
        'startTimeoutMs': 60000,
        'graceMs': 10000,
        'memoryLimitBytes': 0,
        'allowSimulator': false,
      });
      final init = fake.requests.single;
      expect(init['type'], '__init_config');
      expect(init['homeDir'], '/data/user/0/io.example/files');
      expect(init['runtimeContext'], {'platform': 'android', 'deviceBrand': 'Google', 'deviceModel': 'Pixel 8a'});
      expect((init['config'] as Map)['appName'], 'qvac_flutter');
      expect(worker.runtime.profileName, 'aio');
      expect(worker.runtime.capabilities, ['LLM', 'EMBEDDINGS']);

      final reply = await worker.call({'type': 'heartbeat'});
      expect(reply['success'], isTrue);
      expect(fake.requests.last['type'], 'heartbeat');

      await worker.close();
      expect(fake.calls.last.method, 'stop');
      expect(worker.exitCode, 0);
      await expectLater(worker.call({'type': 'heartbeat'}), throwsA(isA<RpcException>()));
    });

    test('a refusal from the Kotlin side becomes a QvacWorkerException with its code and words', () async {
      fake.startError = PlatformException(
        code: 'UNSUPPORTED_DEVICE',
        message: 'This is an Android emulator; QVAC runs on physical phones only.',
      );
      await expectLater(
        QvacMobileWorker.start(suspendInBackground: false),
        throwsA(
          isA<QvacWorkerException>()
              .having((e) => e.code, 'code', 'UNSUPPORTED_DEVICE')
              .having((e) => e.message, 'message', contains('emulator')),
        ),
      );
    });

    test('a worker that exits fails what is pending; a late exit of an older worker is ignored', () async {
      final first = await QvacMobileWorker.start(suspendInBackground: false);
      final firstId = fake.id;
      await first.close();

      final worker = await QvacMobileWorker.start(suspendInBackground: false);
      await fake.exited(firstId, code: 0);
      expect((await worker.call({'type': 'heartbeat'}))['success'], isTrue);

      fake.answer = false;
      final pending = expectLater(
        worker.call({'type': 'heartbeat'}),
        throwsA(
          isA<RpcException>()
              .having((e) => e.code, 'code', 'WORKER_CRASHED')
              .having(
                (e) => plainError(e),
                'shown',
                'On-device AI stopped unexpectedly. Close the app fully and open it again to restart it.',
              ),
        ),
      );
      await fake.exited(fake.id, code: 3, message: 'addon crashed');
      await pending;
      await worker.lost;
      expect(worker.exitCode, 3);
      await worker.close();
    });

    test('one worker at a time', () async {
      final worker = await QvacMobileWorker.start(suspendInBackground: false);
      await expectLater(
        QvacMobileWorker.start(suspendInBackground: false),
        throwsA(isA<QvacWorkerException>().having((e) => e.code, 'code', 'ALREADY_RUNNING')),
      );
      await worker.close();
    });

    testWidgets('suspends when the app is hidden and resumes when it is shown', (tester) async {
      final worker = (await tester.runAsync(QvacMobileWorker.start))!;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(fake.calls.last.method, 'suspend');
      expect(fake.calls.last.arguments, {'lingerMs': 30000});
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(fake.calls.last.method, 'resume');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.runAsync(worker.close);
    });
  });

  group('connectQvac on Android: on the phone or not at all', () {
    test('a supported phone runs QVAC in the app', () async {
      final c = await connectQvac(device: _phone);
      expect(c.onDevice, isTrue);
      expect(c.description, contains('Android aio runtime'));
      await c.close();
      expect(fake.calls.map((c) => c.method), ['start', 'stop']);
    });

    test('a phone the plugin refuses gets QvacNotSupportedException with the plugin\'s words', () async {
      // getprop said Android 15; the plugin's own Build check found Android 8.
      fake.startError = PlatformException(
        code: 'UNSUPPORTED_DEVICE',
        message: 'On-device AI needs Android 10 or newer on a 64-bit phone. This phone runs Android 8.0.0.',
        details: {'sdkInt': 26, 'release': '8.0.0', 'is64Bit': true, 'arm64': true, 'emulator': false},
      );
      await expectLater(
        connectQvac(device: _phone),
        throwsA(
          isA<QvacNotSupportedException>()
              .having((e) => e.support.level, 'level', QvacSupportLevel.unsupported)
              .having(
                (e) => e.message,
                'message',
                'On-device AI needs Android 10 or newer on a 64-bit phone. This phone runs Android 8.',
              ),
        ),
      );
    });

    test('a worker that fails to start throws its own error', () async {
      fake.startError = PlatformException(code: 'WORKER_TIMEOUT', details: 'Worker timed out before ready');
      await expectLater(
        connectQvac(device: _phone),
        throwsA(
          isA<QvacWorkerException>()
              .having((e) => e.code, 'code', 'WORKER_TIMEOUT')
              .having(
                (e) => e.message,
                'message',
                'On-device AI took too long to start. Close other apps to free memory, then try again.',
              )
              .having((e) => e.details['reason'], 'reason', 'Worker timed out before ready'),
        ),
      );
    });

    final unsupported = {
      'Android 9 (API 28)': (
        const QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm64, osVersion: '28', isPhysicalDevice: true),
        'On-device AI needs Android 10 or newer on a 64-bit phone. This phone runs Android 9.',
      ),
      'a 32-bit phone': (
        const QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm, osVersion: '31', isPhysicalDevice: true),
        'On-device AI needs Android 10 or newer on a 64-bit phone. This phone is 32-bit.',
      ),
      'an emulator': (
        const QvacDevice(os: QvacOs.android, cpu: QvacCpu.arm64, osVersion: '35', isPhysicalDevice: false),
        'On-device AI runs on real phones only, not on an emulator. Try it on a phone with Android 10 or newer.',
      ),
    };
    for (final MapEntry(key: name, value: (device, words)) in unsupported.entries) {
      test('$name is told in plain words, and no worker starts', () async {
        await expectLater(
          connectQvac(device: device),
          throwsA(isA<QvacNotSupportedException>().having((e) => e.message, 'message', words)),
        );
        expect(fake.calls, isEmpty);
      });
    }
  });

  group('on iOS', () {
    setUp(() {
      fake.uninstall();
      fake = FakeNative(ios: true)..install();
    });

    test('configures the worker as QVAC\'s Expo client does, so its phone limits apply', () async {
      final worker = await QvacMobileWorker.start(suspendInBackground: false);
      final init = fake.requests.single;
      expect(init['homeDir'], endsWith('Library/Application Support/qvac'));
      expect(init['runtimeContext'], {
        'runtime': 'react-native',
        'platform': 'ios',
        'deviceBrand': 'Apple',
        'deviceModel': 'iPhone12,1',
      });
      expect(worker.runtime.platform, 'ios');
      expect(worker.runtime.osVersion, '17.4');
      expect((await worker.call({'type': 'heartbeat'}))['success'], isTrue);
      await worker.close();
      expect(fake.calls.map((c) => c.method), ['start', 'stop']);
    });

    test('an iPhone on iOS 17 with 4 GB runs QVAC in the app', () async {
      final c = await connectQvac(device: _iphone);
      expect(c.onDevice, isTrue);
      expect(c.description, 'On this device: QVAC 0.26.0 worker, iOS aio runtime');
      await c.close();
    });

    test('the simulator is untested: no worker unless the app opts in', () async {
      const simulator = QvacDevice(os: QvacOs.ios, cpu: QvacCpu.arm64, osVersion: '27.1', isPhysicalDevice: false);
      await expectLater(
        connectQvac(device: simulator),
        throwsA(
          isA<QvacNotSupportedException>()
              .having((e) => e.support.level, 'level', QvacSupportLevel.untested)
              .having(
                (e) => e.message,
                'message',
                'On-device AI is untested on the iOS Simulator. Try it on an iPhone or iPad with iOS 17 or newer.',
              ),
        ),
      );
      expect(fake.calls, isEmpty);
      final c = await connectQvac(device: simulator, allowUntested: true);
      expect(fake.calls.first.arguments, containsPair('allowSimulator', true));
      await c.close();
    });

    test('a refusal from the Swift side is worded by QvacSupport from the facts it read', () async {
      // Dart read iOS 17.4; the plugin's own check found iOS 16.7.
      fake.startError = PlatformException(
        code: 'UNSUPPORTED_DEVICE',
        message: 'On-device AI needs iOS 17 or newer. This iPhone runs iOS 16.7.',
        details: {'osVersion': '16.7', 'simulator': false, 'physicalMemory': 3976200192, 'machine': 'iPhone12,1'},
      );
      await expectLater(
        connectQvac(device: _iphone),
        throwsA(
          isA<QvacNotSupportedException>().having(
            (e) => e.message,
            'message',
            'On-device AI needs iOS 17 or newer. This device runs iOS 16.',
          ),
        ),
      );
    });

    test('an app built without the iOS runtime says how to add it', () async {
      fake.startError = PlatformException(
        code: 'RUNTIME_NOT_FOUND',
        details: 'this app was built without QVAC\'s iOS runtime',
      );
      await expectLater(
        connectQvac(device: _iphone),
        throwsA(
          isA<QvacWorkerException>()
              .having((e) => e.code, 'code', 'RUNTIME_NOT_FOUND')
              .having((e) => e.message, 'message', plainErrorMessage('RUNTIME_NOT_FOUND')),
        ),
      );
    });

    for (final (name, device, words) in [
      (
        'iOS 16',
        const QvacDevice(os: QvacOs.ios, cpu: QvacCpu.arm64, osVersion: '16.7', isPhysicalDevice: true),
        'On-device AI needs iOS 17 or newer. This device runs iOS 16.',
      ),
      (
        'an iPhone with 3 GB',
        const QvacDevice(
          os: QvacOs.ios,
          cpu: QvacCpu.arm64,
          osVersion: '17.4',
          isPhysicalDevice: true,
          ramBytes: 2988146688,
        ),
        'On-device AI needs about 4 GB of memory. This device has 3 GB, so it is untested here; '
            'small models may still work.',
      ),
    ]) {
      test('$name is told in plain words, and no worker starts', () async {
        await expectLater(
          connectQvac(device: device),
          throwsA(isA<QvacNotSupportedException>().having((e) => e.message, 'message', words)),
        );
        expect(fake.calls, isEmpty);
      });
    }
  });

  test('the Android build pins the same QVAC SDK version as package:qvac', () {
    final gradle = File('android/build.gradle.kts').readAsStringSync();
    expect(gradle, contains('val qvacSdkVersion = "$supportedSdkVersion"'));
  });

  test('the iOS build looks for the runtime of the same QVAC SDK version as package:qvac', () {
    final manifest = File('ios/qvac_flutter/Package.swift').readAsStringSync();
    expect(manifest, contains('let qvacSdkVersion = "$supportedSdkVersion"'));
  });
}
