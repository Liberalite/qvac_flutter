import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qvac_sdk/qvac_sdk.dart';

const _files = MethodChannel('qvac_sdk/files');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(_files, null);
  });

  test('on Android, Windows, Linux and the web: no picker, said plainly', () async {
    for (final p in [TargetPlatform.android, TargetPlatform.windows, TargetPlatform.linux]) {
      debugDefaultTargetPlatformOverride = p;
      expect(QvacFilePicker.isSupported, isFalse, reason: '$p');
      await expectLater(
        QvacFilePicker.pick(),
        throwsA(
          isA<QvacException>()
              .having((e) => e.code, 'code', 'PICKER_UNAVAILABLE')
              .having((e) => e.message, 'message', contains('enter the file\'s path')),
        ),
      );
    }
  });

  test('macOS: a picked model comes back with its path, size and bookmark; reopened later; released', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(_files, (call) async {
      calls.add(call);
      return switch (call.method) {
        'pick' => {
          'path': '/Users/me/Library/Application Support/app/qvac_sdk/picked/ab/q.gguf',
          'originalPath': '/Volumes/Models/q.gguf',
          'name': 'q.gguf',
          'size': 2497280480,
          'bookmark': 'b1',
        },
        'reopen' => {'path': '/Users/me/models/q.gguf', 'name': 'q.gguf', 'size': 2497280480, 'bookmark': 'b2'},
        _ => null,
      };
    });
    final file = await QvacFilePicker.pick(extensions: QvacFilePicker.modelExtensions, title: 'Choose a model');
    expect(
      [file?.path, file?.originalPath, file?.name, file?.size, file?.bookmark],
      [
        '/Users/me/Library/Application Support/app/qvac_sdk/picked/ab/q.gguf',
        '/Volumes/Models/q.gguf',
        'q.gguf',
        2497280480,
        'b1',
      ],
      reason: 'the path QVAC loads is a link in the app\'s own folder; the original is for people',
    );
    expect(calls.single.arguments, {
      'extensions': ['gguf', 'bin'],
      'title': 'Choose a model',
    });
    final again = await QvacFilePicker.reopen('b1');
    expect(again.originalPath, again.path, reason: 'no link reported: the path is the file itself');
    expect(again.bookmark, 'b2', reason: 'a stale bookmark comes back renewed: keep the new one');
    await QvacFilePicker.release(again);
    expect(calls.last.arguments, {'path': '/Users/me/models/q.gguf'});
  });

  test('a cancelled pick is null', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    messenger.setMockMethodCallHandler(_files, (call) async => null);
    expect(await QvacFilePicker.pick(), isNull);
    expect(await QvacFilePicker.pickBytes(), isNull);
  });

  test('a file moved since: a plain sentence and code FILE_ACCESS_LOST', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    messenger.setMockMethodCallHandler(_files, (call) async {
      throw PlatformException(code: 'FILE_ACCESS_LOST', details: 'NSCocoaErrorDomain 259');
    });
    await expectLater(
      QvacFilePicker.reopen('b1'),
      throwsA(
        isA<QvacException>()
            .having((e) => e.code, 'code', 'FILE_ACCESS_LOST')
            .having((e) => e.message, 'message', contains('moved, renamed or deleted. Choose it again.'))
            .having((e) => e.details['reason'], 'reason', 'NSCocoaErrorDomain 259'),
      ),
    );
  });

  test('an app built without the plugin: a plain sentence', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    await expectLater(
      QvacFilePicker.pick(),
      throwsA(isA<QvacException>().having((e) => e.message, 'message', contains('Rebuild the app'))),
    );
  });

  test('pickBytes reads the file, then releases it', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final dir = await Directory.systemTemp.createTemp('qvac_pick');
    addTearDown(() => dir.delete(recursive: true));
    final image = File('${dir.path}/a.png')..writeAsBytesSync([137, 80, 78, 71]);
    final calls = <String>[];
    messenger.setMockMethodCallHandler(_files, (call) async {
      calls.add(call.method);
      return call.method == 'pick' ? {'path': image.path, 'name': 'a.png'} : null;
    });
    expect(await QvacFilePicker.pickBytes(extensions: QvacFilePicker.imageExtensions), [137, 80, 78, 71]);
    expect(calls, ['pick', 'release']);
  });
}
