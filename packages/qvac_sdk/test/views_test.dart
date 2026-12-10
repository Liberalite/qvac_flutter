import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qvac_sdk/qvac_sdk.dart';

import 'fake_worker.dart';

final _png = base64Decode(tinyPngBase64);

Future<void> _show(WidgetTester tester, Widget view) async {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: view)));
}

Future<void> _load(WidgetTester tester, {String? source}) async {
  if (source != null) await tester.enterText(find.byType(TextField).first, source);
  await tester.tap(find.widgetWithText(FilledButton, 'Load'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('model loader: a registry suggestion, its size, the download in percent, then what loaded', (
    tester,
  ) async {
    final worker = FakeWorker(
      reply: baseReply,
      scriptsLoads: true,
      frames: (p) => [
        {'type': 'modelProgress', 'percentage': 42.0, 'downloaded': 42, 'total': 100},
        {'type': 'loadModel', 'success': true, 'modelId': 'ocr-1'},
      ],
    );
    final c = QvacOcrController(onDevice(worker));
    await _show(tester, QvacModelLoader(controller: c, suggestions: const ['OCR_LATIN']));
    expect(find.text('OCR_LATIN · 15.4 MB'), findsOneWidget);
    await tester.tap(find.text('OCR_LATIN · 15.4 MB'));
    await tester.pump();
    expect(find.widgetWithText(TextField, 'OCR_LATIN'), findsOneWidget);
    await _load(tester);
    expect(find.text('Loaded: OCR_LATIN'), findsOneWidget);
    expect(find.text('OCR_LATIN fits in this device\'s memory.'), findsOneWidget);
    expect(c.modelId, 'ocr-1');
  });

  testWidgets('model loader: a model that does not fit shows the reason, and nothing loads', (tester) async {
    final worker = FakeWorker(reply: (p) => p['type'] == 'assessModelFit' ? doesNotFit('needs 9 GB') : baseReply(p));
    final c = QvacOcrController(onDevice(worker));
    await _show(tester, QvacModelLoader(controller: c, initialSource: 'OCR_LATIN'));
    await _load(tester);
    expect(find.textContaining('needs 9 GB'), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsOneWidget);
    expect(worker.sent.map((p) => p['type']), ['assessModelFit']);
  });

  testWidgets('image generation: prompt, size and steps go out; the image comes back', (tester) async {
    final worker = FakeWorker(
      reply: baseReply,
      frames: (_) => [
        {'step': 1, 'totalSteps': 8, 'elapsedMs': 1},
        {'data': tinyPngBase64},
        {'done': true},
      ],
    );
    final c = QvacImageController(onDevice(worker));
    Uint8List? saved;
    await _show(
      tester,
      QvacImageView(
        controller: c,
        initialModel: '/models/sd.gguf',
        onSave: (name, bytes) async {
          saved = bytes;
          return 'Saved $name';
        },
      ),
    );
    expect(find.widgetWithText(FilledButton, 'Generate'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Generate')).onPressed, isNull);
    await _load(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Describe the image'), 'a fox');
    await tester.tap(find.text('256'));
    await tester.tap(find.widgetWithText(FilledButton, 'Generate'));
    await tester.pumpAndSettle();
    final request = worker.sent.last;
    expect(request['prompt'], 'a fox');
    expect([request['width'], request['height'], request['steps']], [256, 256, 20]);
    expect(find.byType(Image), findsOneWidget);
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(saved, _png);
    expect(find.text('Saved qvac_image_1.png'), findsOneWidget);
  });

  testWidgets('image generation: Stop while it runs; the bar shows the step', (tester) async {
    final worker = FakeWorker(reply: baseReply, frames: (_) => null);
    final c = QvacImageController(onDevice(worker));
    await _show(tester, QvacImageView(controller: c, initialModel: '/models/sd.gguf'));
    await _load(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Generate'));
    await tester.pump();
    expect(find.text('Starting'), findsOneWidget);
    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    expect(worker.cancelled, 1);
    expect(find.widgetWithText(FilledButton, 'Generate'), findsOneWidget);
    expect(find.byIcon(Icons.error_outline), findsNothing, reason: 'a stop is not an error');
  });

  testWidgets('upscale: choose an image, see the bigger one and its numbers', (tester) async {
    final worker = FakeWorker(
      reply: baseReply,
      frames: (_) => [
        {'type': 'upscaleStream', 'data': tinyPngBase64},
        {
          'type': 'upscaleStream',
          'done': true,
          'stats': {'width': 4, 'height': 4, 'upscaleMs': 12, 'backendDevice': 'gpu'},
        },
      ],
    );
    final c = QvacUpscaleController(onDevice(worker));
    await _show(
      tester,
      QvacUpscaleView(controller: c, pickImage: () async => _png, initialModel: '/models/esrgan.gguf'),
    );
    await _load(tester);
    await tester.tap(find.text('Choose an image to enlarge'));
    await tester.pumpAndSettle();
    expect(find.text('4 x 4 px in 12 ms on the GPU'), findsOneWidget);
    expect(c.output, _png);
  });

  testWidgets('upscale: with no way to choose a file the button stays off', (tester) async {
    final c = QvacUpscaleController(onDevice(FakeWorker(reply: baseReply)));
    await _show(tester, QvacUpscaleView(controller: c, pickImage: null, initialModel: '/m.gguf'));
    await _load(tester);
    final button = tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Choose an image to enlarge'));
    expect(button.onPressed, isNull);
  });

  testWidgets('OCR: each block with its confidence; Copy all puts the text on the clipboard', (tester) async {
    final worker = FakeWorker(
      reply: baseReply,
      frames: (_) => [
        {
          'blocks': [
            {'text': 'QVAC', 'confidence': 0.99},
            {'text': 'on device', 'confidence': 0.5},
          ],
        },
        {'done': true, 'stats': <String, Object?>{}},
      ],
    );
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    final c = QvacOcrController(onDevice(worker));
    await _show(tester, QvacOcrView(controller: c, pickImage: () async => _png, initialModel: '/m.gguf'));
    await _load(tester);
    await tester.tap(find.text('Choose an image with text'));
    await tester.pumpAndSettle();
    expect(find.text('2 blocks of text'), findsOneWidget);
    expect(find.text('99%'), findsOneWidget);
    expect(find.text('50%'), findsOneWidget);
    await tester.tap(find.text('Copy all'));
    expect(copied, 'QVAC\non device');
  });

  testWidgets('classify: labels with confidence bars, most likely first', (tester) async {
    final worker = FakeWorker(
      reply: baseReply,
      frames: (_) => [
        {
          'type': 'classify',
          'done': true,
          'results': [
            {'label': 'cat', 'confidence': 0.8},
            {'label': 'dog', 'confidence': 0.15},
          ],
        },
      ],
    );
    final c = QvacClassifyController(onDevice(worker));
    await _show(tester, QvacClassifyView(controller: c, pickImage: () async => _png, initialModel: '/m.gguf'));
    await _load(tester);
    await tester.tap(find.text('Choose an image to classify'));
    await tester.pumpAndSettle();
    expect(find.text('80.0%'), findsOneWidget);
    expect(find.text('15.0%'), findsOneWidget);
    expect(tester.getTopLeft(find.text('cat')).dy, lessThan(tester.getTopLeft(find.text('dog')).dy));
    expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
  });

  testWidgets('translate: the pair is shown, the translation streams in', (tester) async {
    final worker = FakeWorker(
      reply: baseReply,
      frames: (_) => [
        {'token': 'Hola'},
        {'token': ' mundo'},
        {'done': true},
      ],
    );
    final c = QvacTranslateController(onDevice(worker));
    await _show(tester, QvacTranslateView(controller: c, initialModel: '/models/bergamot', initialText: 'Hello world'));
    expect(find.textContaining('turns en into es'), findsOneWidget);
    await _load(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Translate'));
    await tester.pumpAndSettle();
    expect(find.text('Hola mundo'), findsOneWidget);
    expect(worker.sent.last['text'], 'Hello world');
  });

  testWidgets('music: one button loads ACE-Step, a track comes back and saves as WAV', (tester) async {
    final worker = FakeWorker(
      reply: baseReply,
      frames: (p) => [
        {
          'type': 'audioGenStream',
          'progress': {'stage': 'lm', 'step': 1, 'total': 2},
        },
        {
          'type': 'audioGenStream',
          'data': base64Encode(Uint8List(48000 * 4 * 2)),
          'sampleRate': 48000,
          'channels': 2,
          'bitsPerSample': 16,
        },
        {'type': 'audioGenStream', 'done': true},
      ],
    );
    final c = QvacMusicController(onDevice(worker));
    String? savedName;
    await _show(
      tester,
      QvacMusicView(
        controller: c,
        onSave: (name, bytes) async {
          savedName = name;
          return null;
        },
      ),
    );
    expect(find.text('Load ACE-Step (3.3 GB)'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2), reason: 'no model field: the button loads the set');
    await tester.tap(find.text('Load ACE-Step (3.3 GB)'));
    await tester.pumpAndSettle();
    expect(find.text('Loaded: ACE-Step 1.5 Turbo'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Make music'));
    await tester.pumpAndSettle();
    expect(find.text('2.0 s at 48000 Hz'), findsOneWidget);
    await tester.tap(find.text('Save as WAV'));
    await tester.pumpAndSettle();
    expect(savedName, 'qvac_music.wav');
  });

  testWidgets('video: Wan loads from one button, the wait is shown, the long last stage is named, the clip saves', (
    tester,
  ) async {
    final worker = _HeldVideo();
    final c = QvacVideoController(onDevice(worker));
    Uint8List? saved;
    await _show(
      tester,
      QvacVideoView(
        controller: c,
        onSave: (name, bytes) async {
          saved = bytes;
          return null;
        },
      ),
    );
    await tester.tap(find.textContaining('Load Wan 2.2 ('));
    await tester.pumpAndSettle();
    expect(find.text(QvacVideoView.expectedTime), findsOneWidget);
    expect(find.byType(SegmentedButton<int>), findsNothing, reason: '17 frames came out smeared');
    expect(find.text(QvacVideoView.promptTip), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Make video'));
    await tester.pump();
    await tester.pump();
    final run = worker.sent.last;
    expect([run['type'], run['videoFrames'], run['steps'], run['cfgScale']], ['videoStream', 49, 4, 1.0]);
    expect(run['prompt'], QvacVideoView.tetherPrompt, reason: "Tether's own example prompt");
    worker.video.add({'type': 'videoStream', 'step': 4, 'totalSteps': 4, 'elapsedMs': 19333});
    await tester.pump();
    expect(find.text('Step 4 of 4'), findsOneWidget);
    // Measured: after its steps the worker reports the frames being made as 0 of 1.
    worker.video.add({'type': 'videoStream', 'step': 0, 'totalSteps': 1, 'elapsedMs': 19334});
    await tester.pump();
    expect(find.text('Making the frames: the longest part'), findsOneWidget);
    worker.video
      ..add({'type': 'videoStream', 'data': base64Encode(utf8.encode('AVI'))})
      ..add({
        'type': 'videoStream',
        'done': true,
        'stats': {'videoFrames': 49, 'width': 640, 'height': 352},
      });
    await tester.pumpAndSettle();
    expect(find.text('49 frames, 640 x 352, 3 B'), findsOneWidget);
    await tester.tap(find.text('Save video'));
    await tester.pumpAndSettle();
    expect(utf8.decode(saved!), 'AVI');
  });

  testWidgets('world: create from a picture, then walk with a chip and with the keyboard', (tester) async {
    final worker = FakeWorker(
      reply: baseReply,
      frames: (p) => switch (p['type']) {
        'worldSceneStream' => [
          {'type': 'worldSceneStream', 'done': true},
        ],
        _ => [
          {'type': 'worldStepStream', 'data': tinyPngBase64},
          {
            'type': 'worldStepStream',
            'done': true,
            'stats': {'frames': 1, 'stepMs': 25},
          },
        ],
      },
    );
    final c = QvacWorldController(onDevice(worker));
    await _show(tester, QvacWorldView(controller: c, pickImage: () async => _png));
    await tester.tap(find.textContaining('Load ABot World ('));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Create world')).onPressed, isNull);
    await tester.tap(find.text('Its first picture'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Create world'));
    await tester.pumpAndSettle();
    expect(c.hasWorld, isTrue);

    await tester.tap(find.widgetWithText(FilterChip, 'W'));
    await tester.pump();
    await tester.tap(find.text('Walk one block'));
    await tester.pumpAndSettle();
    expect(worker.sent.last['keys'], ['W']);
    expect(find.text('1 frames in 25 ms'), findsOneWidget);

    Focus.of(tester.element(find.text('Walk one block'))).requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.keyD);
    await tester.pumpAndSettle();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyD);
    expect(worker.sent.last['keys'], ['D']);
  });

  testWidgets('runtime: the device, what the worker can do, each model, and Pause and Resume', (tester) async {
    Map<String, Object?> ok(Object value) => {
      'status': 'supported',
      'value': value,
      'provenance': {'source': 'test'},
    };
    var paused = false;
    final worker = FakeWorker(
      reply: (p) {
        switch (p['type']) {
          case 'suspend':
            paused = true;
          case 'resume':
            paused = false;
        }
        return switch (p['type']) {
          'getSystemResources' => {
            'type': 'getSystemResources',
            'capabilities': {
              'cpu': ok({'name': ok('Apple M5 Max'), 'logicalCores': ok(18)}),
              'memory': {'totalBytes': ok(128e9)},
              'gpus': ok(<Object?>[]),
            },
            'sample': {
              'sampledAt': 1,
              'cpu': ok(0.25),
              'memory': {'usedBytes': ok(64e9)},
              'gpus': {'status': 'unavailable'},
            },
          },
          'getRuntimeCapabilities' => {
            'type': 'getRuntimeCapabilities',
            'capabilities': [
              {'id': 'ocr', 'version': 1, 'operations': <Object?>[]},
            ],
          },
          'state' => {'type': 'state', 'state': paused ? 'suspended' : 'active'},
          'getLoadedModelInfo' => {
            'type': 'getLoadedModelInfo',
            'info': {
              'modelId': p['modelId'],
              'modelType': 'ggml-ocr',
              'handlers': ['ocrStream'],
            },
          },
          'suspend' || 'resume' => {'type': p['type']},
          _ => baseReply(p),
        };
      },
    );
    final connection = onDevice(worker);
    final ocr = QvacOcrController(connection);
    await ocr.loadModel('/models/ocr.gguf');
    final runtime = QvacRuntimeController(connection);
    await _show(tester, QvacRuntimeView(controller: runtime));
    await tester.pumpAndSettle();
    expect(find.text('Apple M5 Max, 18 cores'), findsOneWidget);
    expect(find.text('64.0 GB of 128.0 GB in use'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget);
    expect(find.widgetWithText(Chip, 'ocr'), findsOneWidget);
    expect(find.text('/models/ocr.gguf'), findsOneWidget);
    expect(find.textContaining('answers ocrStream'), findsOneWidget);
    expect(find.text('Active'), findsOneWidget);
    await tester.tap(find.text('Pause'));
    await tester.pumpAndSettle();
    expect(find.text('Paused'), findsOneWidget);
    await tester.tap(find.text('Resume'));
    await tester.pumpAndSettle();
    expect(find.text('Active'), findsOneWidget);
    runtime.dispose();
  });

  testWidgets('model catalog: search, open a model, see that it fits, download and load it with progress', (
    tester,
  ) async {
    var cached = false;
    final worker = FakeWorker(
      reply: (p) => switch (p['type']) {
        'getModelInfo' => {
          'type': 'getModelInfo',
          'modelInfo': {'name': p['name'], 'isCached': cached, 'isLoaded': false, 'expectedSize': 15396512},
        },
        _ => baseReply(p),
      },
      scriptsLoads: true,
      frames: (p) {
        cached = true;
        return [
          {'type': 'modelProgress', 'percentage': 100, 'downloaded': 1, 'total': 1},
          {'type': 'loadModel', 'success': true, 'modelId': 'ocr-1'},
        ];
      },
    );
    final loaded = <String>[];
    final c = QvacModelsController(onDevice(worker), engines: {ModelType.ocr});
    await _show(tester, QvacModelCatalogView(controller: c, onLoaded: (m, id) => loaded.add('${m.name} $id')));
    await tester.enterText(find.byType(TextField), 'latin');
    await tester.pumpAndSettle();
    expect(find.text('OCR_LATIN'), findsOneWidget);
    await tester.tap(find.text('OCR_LATIN'));
    await tester.pumpAndSettle();
    expect(find.text('Not downloaded'), findsOneWidget);
    expect(find.text('OCR_LATIN fits in this device\'s memory.'), findsOneWidget);
    await tester.tap(find.text('Download and load'));
    await tester.pumpAndSettle();
    expect(loaded, ['OCR_LATIN ocr-1']);
    expect(find.textContaining('Loaded'), findsOneWidget);
    expect(find.text('Unload'), findsOneWidget);
  });
}

/// A worker whose video stream the test feeds frame by frame, so the screen
/// can be checked while a clip is still being made.
class _HeldVideo extends FakeWorker {
  _HeldVideo() : super(reply: baseReply);
  final video = StreamController<Map<String, Object?>>();

  @override
  Stream<Map<String, Object?>> callStream(Map<String, Object?> p) {
    if (p['type'] != 'videoStream') return super.callStream(p);
    sent.add(p);
    return video.stream;
  }
}
