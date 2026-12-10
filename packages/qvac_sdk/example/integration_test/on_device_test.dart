// The real QVAC worker inside the app, on the computer, phone or simulator it
// runs on. Downloads and loads no model:
//
//   flutter test integration_test -d <device id from `flutter devices`>
//
// On a phone the worker runs in the app on Bare Kit, through the plugin's
// native side; on macOS, Windows and Linux in a Bare process started from the
// runtime folder the app carries. On a simulator QVAC is untested, so the
// test opts in (allowUntested).
//
// With --dart-define=QVAC_LIVE_DOWNLOAD=1 the classify and upscale screens
// also run in the app, with the small models the owner approved on
// 2026-12-10 (MOBILENETV3_3CLASS_V3_FP16, 3.1 MB; REALESRGAN_X4PLUS_ANIME_6B,
// 17.9 MB). A sandboxed macOS app keeps its own model store, so they download
// into the app's container; the picture is drawn here, since the sandbox reads
// no file outside the app. One file on purpose: on the desktop CI runners a
// second integration test file fails to start the app again.
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:qvac/io.dart' show QvacWorker;
import 'package:qvac_sdk/qvac_sdk.dart';

const _download = String.fromEnvironment('QVAC_LIVE_DOWNLOAD') == '1';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the worker starts in the app, answers, and stops', (tester) async {
    final support = onDeviceSupport;
    debugPrint('device: ${support.device}; ${support.level.name}: ${support.reason}');
    final clock = Stopwatch()..start();
    final connection = await connectQvac(allowUntested: true);
    final started = clock.elapsedMilliseconds;
    // A full bare-rpc round trip: Dart to the worker and back.
    final beat = await connection.client.transport.call({'type': 'heartbeat'});
    debugPrint('started in $started ms: ${connection.description}; heartbeat reply: $beat');
    expect(beat['type'], 'heartbeat');
    await connection.close();
    final exit = switch (connection.client.transport) {
      QvacMobileWorker(:final exitCode) || QvacWorker(:final exitCode) => exitCode,
      final other => fail('unexpected transport ${other.runtimeType}'),
    };
    debugPrint('stopped, exit code $exit');
    expect(exit, 0, reason: 'the worker stops cleanly; on a phone one that reports no exit blocks the next start');
  });

  testWidgets('on a simulator the plugin itself refuses, unless the app opts in', (tester) async {
    await expectLater(
      QvacMobileWorker.start(),
      throwsA(isA<QvacWorkerException>().having((e) => e.code, 'code', 'UNSUPPORTED_DEVICE')),
    );
  }, skip: onDeviceSupport.device?.isPhysicalDevice != false);

  Future<void> show(WidgetTester tester, Widget view) => tester.pumpWidget(MaterialApp(home: Scaffold(body: view)));

  Future<void> until(WidgetTester tester, bool Function() done) async {
    final clock = Stopwatch()..start();
    while (!done()) {
      if (clock.elapsed > const Duration(minutes: 5)) fail('still waiting after 5 minutes');
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump();
  }

  testWidgets('classify and upscale screens in the app, with the worker it carries', (tester) async {
    final connection = await connectQvac(allowUntested: true);
    addTearDown(connection.close);
    final picture = await _drawPng(200, 100);
    debugPrint('live screens: ${connection.description}');

    final classify = QvacClassifyController(connection);
    await show(tester, QvacClassifyView(controller: classify, pickImage: () async => picture));
    await tester.tap(find.widgetWithText(FilledButton, 'Load'));
    await until(tester, () => !classify.busy);
    expect(classify.error, isNull);
    await tester.tap(find.text('Choose an image to classify'));
    await until(tester, () => classify.results.isNotEmpty || classify.error != null);
    debugPrint('live screens: classify ${classify.results}');
    expect(classify.error, isNull);
    expect(classify.results, hasLength(3));
    expect(find.byType(LinearProgressIndicator), findsNWidgets(3));
    classify.dispose();

    final upscale = QvacUpscaleController(connection);
    await show(tester, QvacUpscaleView(controller: upscale, pickImage: () async => picture));
    await tester.tap(find.widgetWithText(FilledButton, 'Load'));
    await until(tester, () => !upscale.busy);
    expect(upscale.error, isNull, reason: 'the fit check and the load');
    await tester.tap(find.text('Choose an image to enlarge'));
    await until(tester, () => upscale.output != null || upscale.error != null);
    debugPrint('live screens: upscale ${upscale.stats?.raw}');
    expect(upscale.error, isNull);
    expect(find.textContaining('800 x 400 px in'), findsOneWidget);
    upscale.dispose();
  }, skip: !_download);
}

/// A [width] x [height] PNG: a sky, a sun and a hill.
Future<Uint8List> _drawPng(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  final w = width.toDouble(), h = height.toDouble();
  canvas.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()..color = const Color(0xFF87CEEB));
  canvas.drawCircle(Offset(w * 0.8, h * 0.3), h * 0.15, Paint()..color = const Color(0xFFFFD700));
  canvas.drawOval(Rect.fromLTWH(-w * 0.2, h * 0.6, w * 1.4, h * 0.9), Paint()..color = const Color(0xFF2E8B57));
  final image = await recorder.endRecording().toImage(width, height);
  final png = await image.toByteData(format: ui.ImageByteFormat.png);
  return png!.buffer.asUint8List();
}
