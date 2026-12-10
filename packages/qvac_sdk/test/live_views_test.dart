// The ready-made screens with the real QVAC worker on this computer and the
// models the owner approved on 2026-12-10: each screen loads its model with
// its own button, runs, and shows what came back. The picker hands the
// screen a file's bytes, as the example app's picker does.
//
// Needs the runtime (`dart run qvac:install_runtime`) and runs only with
// QVAC_LIVE_DOWNLOAD=1; a model set of 1 GB or more that is not cached yet
// downloads only with QVAC_LIVE_DOWNLOAD_LARGE=1 as well:
//
//   QVAC_LIVE_DOWNLOAD=1 flutter test -t live test/live_views_test.dart
@Tags(['live'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qvac/io.dart' show QvacRuntime, QvacWorker;
import 'package:qvac_sdk/qvac_sdk.dart';

final _download = Platform.environment['QVAC_LIVE_DOWNLOAD'] == '1';
final _large = Platform.environment['QVAC_LIVE_DOWNLOAD_LARGE'] == '1';
// testWidgets takes no skip reason: without QVAC_LIVE_DOWNLOAD=1 every test here skips.
final bool _skip = !_download;

/// Tether's sample pictures, installed with the runtime.
String get _samples => '${QvacRuntime.locate().nodeModulesDir}/@qvac/classification-ggml/test';

Future<OnDeviceConnection> _connect(WidgetTester tester) async {
  final worker = (await tester.runAsync(QvacWorker.start))!;
  final connection = OnDeviceConnection(
    QvacClient(worker),
    support: onDeviceSupport,
    description: 'On this device: live test',
  );
  addTearDown(() => tester.runAsync(connection.close));
  return connection;
}

Future<void> _show(WidgetTester tester, Widget view) async {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: Scaffold(body: view)));
}

/// Lets the real worker work until [done], pumping frames, for at most [limit].
Future<void> _until(WidgetTester tester, bool Function() done, {Duration limit = const Duration(minutes: 20)}) async {
  final clock = Stopwatch()..start();
  while (!done()) {
    if (clock.elapsed > limit) fail('still waiting after $limit');
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump();
  }
  await tester.pump();
}

/// Taps [label] and waits for the controller to finish loading.
Future<void> _load(WidgetTester tester, QvacFeatureController c, Finder button) async {
  await tester.tap(button);
  await tester.pump();
  await _until(tester, () => !c.busy);
  expect(c.error, isNull, reason: 'load: ${c.error}');
  expect(c.modelId, isNotNull);
}

Future<void> _run(WidgetTester tester, QvacFeatureController c, Finder button) async {
  await tester.tap(button);
  await tester.pump();
  await _until(tester, () => !c.running);
  expect(c.error, isNull, reason: 'run: ${c.error}');
}

Future<bool> _cachedOrAllowed(WidgetTester tester, OnDeviceConnection connection, List<QvacModel> models) async {
  final total = models.fold<int>(0, (s, m) => s + m.expectedSize);
  if (_large || total < 1000000000) return true;
  for (final m in models) {
    final info = (await tester.runAsync(() => connection.client.getModelInfo(name: m.name)))!;
    if (!info.isCached) {
      markTestSkipped('${m.name} is not cached: set QVAC_LIVE_DOWNLOAD_LARGE=1 to download it');
      return false;
    }
  }
  return true;
}

void main() {
  testWidgets('classify screen: a meal photo comes back as food', (tester) async {
    final c = QvacClassifyController(await _connect(tester));
    final photo = File('$_samples/images/meal_1.jpg').readAsBytesSync();
    await _show(tester, QvacClassifyView(controller: c, pickImage: () async => photo));
    await _load(tester, c, find.widgetWithText(FilledButton, 'Load'));
    await tester.tap(find.text('Choose an image to classify'));
    await tester.pump();
    await _until(tester, () => c.results.isNotEmpty || c.error != null);
    expect(c.error, isNull);
    debugPrint('classify screen: ${c.results}');
    expect(c.results.first.label, 'food');
    expect(find.text('food'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNWidgets(3));
  }, skip: _skip);

  testWidgets('upscale screen: a 200 x 100 picture comes back 800 x 400', (tester) async {
    final c = QvacUpscaleController(await _connect(tester));
    final picture = File('$_samples/fixtures/bridgedepth-left.png').readAsBytesSync();
    await _show(tester, QvacUpscaleView(controller: c, pickImage: () async => picture));
    await _load(tester, c, find.widgetWithText(FilledButton, 'Load'));
    await tester.tap(find.text('Choose an image to enlarge'));
    await tester.pump();
    await _until(tester, () => c.output != null || c.error != null);
    expect(c.error, isNull);
    debugPrint('upscale screen: ${c.stats?.raw}');
    expect(find.textContaining('800 x 400 px in'), findsOneWidget);
  }, skip: _skip);

  testWidgets('image screen: SD 2.1 makes a 512 x 512 picture', (tester) async {
    final connection = await _connect(tester);
    if (!await _cachedOrAllowed(tester, connection, [QvacModels.SD_V2_1_1B_Q4_0])) return;
    final c = QvacImageController(connection);
    await _show(tester, QvacImageView(controller: c, initialModel: 'SD_V2_1_1B_Q4_0'));
    await _load(tester, c, find.widgetWithText(FilledButton, 'Load'));
    await tester.enterText(find.widgetWithText(TextField, 'Describe the image'), 'a quiet forest path, photo');
    await tester.tap(find.text('512'));
    await _run(tester, c, find.widgetWithText(FilledButton, 'Generate'));
    debugPrint('image screen: ${c.images.length} image(s), ${c.images.first.length} B, stats ${c.stats}');
    final out = Platform.environment['QVAC_LIVE_OUT'];
    if (out != null) File('$out/screen_sd21.png').writeAsBytesSync(c.images.first);
    expect(c.images, hasLength(1));
    expect(find.byType(Image), findsOneWidget);
  }, skip: _skip);

  testWidgets('music screen: ACE-Step from its button, a track, then the track described from its WAV file', (
    tester,
  ) async {
    final connection = await _connect(tester);
    if (!await _cachedOrAllowed(tester, connection, QvacMusicController.aceStep.values.toList())) return;
    final c = QvacMusicController(connection);
    Uint8List? saved;
    await _show(
      tester,
      QvacMusicView(
        controller: c,
        pickAudio: () async => saved,
        onSave: (name, bytes) async {
          saved = bytes;
          return null;
        },
      ),
    );
    await _load(tester, c, find.textContaining('Load ACE-Step ('));
    final clock = Stopwatch()..start();
    await _run(tester, c, find.widgetWithText(FilledButton, 'Make music'));
    debugPrint(
      'music screen: ${c.audio?.seconds} s at ${c.audio?.sampleRate} Hz in ${clock.elapsed}, '
      'backend ${c.stats?.raw['backendDevice']} rtf ${c.stats?.realTimeFactor}',
    );
    // ACE-Step makes about the length asked (measured: 9.2 s for 10 s).
    expect(c.audio!.seconds, closeTo(10, 1.5));
    expect(find.textContaining('${c.audio!.seconds.toStringAsFixed(1)} s at 48000 Hz'), findsOneWidget);
    await tester.tap(find.text('Save as WAV'));
    await tester.pump();
    await _until(tester, () => saved != null);
    await tester.tap(find.text('Choose a WAV file'));
    await tester.pump();
    await _until(tester, () => !c.running && (c.description != null || c.error != null));
    debugPrint('music screen describe: ${c.description?.raw ?? c.error}');
    expect(c.error, isNull);
    expect(c.description?.caption, isNotEmpty);
  }, skip: _skip);

  testWidgets('world screen: ABot World from its button, a world from a picture, one block walked', (tester) async {
    final connection = await _connect(tester);
    final parts = [QvacWorldController.abot, ...QvacWorldController.abotParts.values];
    if (!await _cachedOrAllowed(tester, connection, parts)) return;
    final c = QvacWorldController(connection);
    final picture = File('$_samples/images/other_1.jpg').readAsBytesSync();
    await _show(tester, QvacWorldView(controller: c, pickImage: () async => picture));
    await _load(tester, c, find.textContaining('Load ABot World ('));
    await tester.tap(find.text('Its first picture'));
    await tester.pump();
    await _until(tester, () => c.busy == false);
    await _run(tester, c, find.widgetWithText(FilledButton, 'Create world'));
    expect(c.hasWorld, isTrue);
    await tester.tap(find.widgetWithText(FilterChip, 'W'));
    await tester.pump();
    await _run(tester, c, find.text('Walk one block'));
    debugPrint('world screen: ${c.frames.length} frames, ${c.stats?.raw}');
    expect(c.frames, isNotEmpty);
    expect(find.textContaining('frames in'), findsOneWidget);
  }, skip: _skip);

  testWidgets('video screen: Wan 2.2 from its button, a clip from a prompt', (tester) async {
    final connection = await _connect(tester);
    final parts = [QvacVideoController.wan, ...QvacVideoController.wanParts.values];
    if (!await _cachedOrAllowed(tester, connection, parts)) return;
    final c = QvacVideoController(connection);
    await _show(tester, QvacVideoView(controller: c));
    await _load(tester, c, find.textContaining('Load Wan 2.2 ('));
    await _run(tester, c, find.widgetWithText(FilledButton, 'Make video'));
    debugPrint('video screen: ${c.video?.length} B, ${c.stats?.raw}');
    expect(c.video, isNotNull);
    expect(find.textContaining('17 frames'), findsOneWidget);
  }, skip: _skip);
}
