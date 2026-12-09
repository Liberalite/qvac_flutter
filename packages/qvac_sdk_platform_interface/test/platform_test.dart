import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qvac_sdk_platform_interface/qvac_sdk_platform_interface.dart';

class _Extends extends QvacSdkPlatform {}

class _Implements implements QvacSdkPlatform {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _control = MethodChannel('qvac_sdk/worker');
const _files = MethodChannel('qvac_sdk/files');
const _ipc = 'qvac_sdk/ipc';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    messenger.setMockMethodCallHandler(_control, null);
    messenger.setMockMethodCallHandler(_files, null);
    messenger.setMockMessageHandler(_ipc, null);
    QvacSdkPlatform.instance = MethodChannelQvacSdk();
  });

  test('platform channels until a platform package registers; only subclasses may', () {
    expect(QvacSdkPlatform.instance, isA<MethodChannelQvacSdk>());
    QvacSdkPlatform.instance = _Extends();
    expect(QvacSdkPlatform.instance, isA<_Extends>());
    expect(() => QvacSdkPlatform.instance = _Implements(), throwsA(isA<AssertionError>()));
  });

  test('a new platform says plainly what it has not implemented', () async {
    final p = _Extends();
    expect(await p.startProcessWorker(appName: 'a'), isNull, reason: 'no process: the worker runs in the app');
    expect(p.stopPipe, throwsA(isA<UnimplementedError>()));
    expect(() => p.writePipe(Uint8List(1)), throwsA(isA<UnimplementedError>()));
    expect(() => p.pickFile(), throwsA(isA<UnimplementedError>()));
  });

  test('the byte pipe: start, suspend, resume and stop on qvac_sdk/worker', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(_control, (call) async {
      calls.add(call);
      return switch (call.method) {
        'start' => {'id': 7, 'platform': 'ios'},
        'stop' => 0,
        _ => null,
      };
    });
    final p = MethodChannelQvacSdk();
    final reply = await p.startPipe(startTimeoutMs: 60000, graceMs: 10000, memoryLimitBytes: 0, allowSimulator: true);
    expect(reply, {'id': 7, 'platform': 'ios'});
    await p.suspendPipe(lingerMs: 30000);
    await p.resumePipe();
    expect(await p.stopPipe(), 0);
    expect(calls.map((c) => c.method), ['start', 'suspend', 'resume', 'stop']);
    expect(calls.first.arguments, {
      'startTimeoutMs': 60000,
      'graceMs': 10000,
      'memoryLimitBytes': 0,
      'allowSimulator': true,
    });
    expect(calls[1].arguments, {'lingerMs': 30000});
  });

  test('a native refusal reaches the caller as it was sent', () async {
    messenger.setMockMethodCallHandler(_control, (call) async {
      throw PlatformException(code: 'UNSUPPORTED_DEVICE', message: 'iOS 16', details: {'osVersion': '16.0'});
    });
    await expectLater(
      MethodChannelQvacSdk().startPipe(startTimeoutMs: 1, graceMs: 1, memoryLimitBytes: 0, allowSimulator: false),
      throwsA(isA<PlatformException>().having((e) => e.code, 'code', 'UNSUPPORTED_DEVICE')),
    );
  });

  test('bytes go out on qvac_sdk/ipc; bytes and the exit report come back to the handlers', () async {
    final sent = <List<int>>[];
    messenger.setMockMessageHandler(_ipc, (data) async {
      sent.add(data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes).toList());
      return null;
    });
    final p = MethodChannelQvacSdk();
    final received = <List<int>>[];
    final exits = <List<Object?>>[];
    p.setPipeHandlers(
      onBytes: (b) => received.add(b.toList()),
      onExit: (id, code, message) => exits.add([id, code, message]),
    );

    p.writePipe(Uint8List.fromList([1, 2, 3]));
    await Future<void>.delayed(Duration.zero);
    expect(sent, [
      [1, 2, 3],
    ]);

    await messenger.handlePlatformMessage(_ipc, ByteData.sublistView(Uint8List.fromList([9, 8])), (_) {});
    expect(received, [
      [9, 8],
    ]);

    const codec = StandardMethodCodec();
    await messenger.handlePlatformMessage(
      'qvac_sdk/worker',
      codec.encodeMethodCall(const MethodCall('exited', {'id': 7, 'code': 0, 'message': null})),
      (_) {},
    );
    await messenger.handlePlatformMessage(
      'qvac_sdk/worker',
      codec.encodeMethodCall(const MethodCall('something else')),
      (_) {},
    );
    expect(exits, [
      [7, 0, null],
    ]);
  });

  test('files: pick, reopen and release on qvac_sdk/files', () async {
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(_files, (call) async {
      calls.add(call);
      return switch (call.method) {
        'pick' || 'reopen' => {'path': '/Volumes/x/m.gguf', 'name': 'm.gguf', 'size': 3, 'bookmark': 'Ym0='},
        _ => null,
      };
    });
    final p = MethodChannelQvacSdk();
    expect((await p.pickFile(extensions: ['gguf'], title: 'Choose'))?['name'], 'm.gguf');
    expect((await p.reopenFile('Ym0='))['path'], '/Volumes/x/m.gguf');
    await p.releaseFile('/Volumes/x/m.gguf');
    expect(calls.map((c) => [c.method, c.arguments]), [
      [
        'pick',
        {
          'extensions': ['gguf'],
          'title': 'Choose',
        },
      ],
      [
        'reopen',
        {'bookmark': 'Ym0='},
      ],
      [
        'release',
        {'path': '/Volumes/x/m.gguf'},
      ],
    ]);
  });
}
