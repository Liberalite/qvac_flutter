// Screenshots of the example app, one per screen, each with a result the QVAC
// worker made on this machine. Off unless asked for:
//
//   flutter test integration_test/on_device_test.dart -d macos \
//     --dart-define=QVAC_SHOWCASE=1 --plain-name showcase
//
// It drives the whole app the way a person would: a screen from the side
// menu, Run on this device, Load, then the screen's own button, and waits
// for the result. Models come from the app's model store (on macOS its
// container, ~/Library/Containers/io.github.liberalite.qvacSdkExample/Data/
// .qvac/models); one that is not there downloads when its screen loads it.
// Chat needs a GGUF the sandbox can read: QVAC_SHOWCASE_CHAT, by default
// <container>/models/qwen3-4b-instruct-2507-q4_k_m.gguf.
//
// The system file picker is answered by the test, with: the speech made on
// Voice out, at 16 kHz (Voice in); the track made on Music (its Describe);
// the picture made on Images (Upscale); a picture of printed text it draws
// (Read text); and <app tmp>/showcase/photo.jpg if there is one (Classify),
// such as QVAC's own test photo @qvac/classification-ggml/test/images/
// meal_1.jpg, else the picture made on Images.
//
// The PNGs go to <app tmp>/showcase (on macOS the container's tmp), 2400 x
// 2160: the app at 1200 x 1080, drawn at 2x. Each screen prints one line,
// `showcase: <screen>: <what came back>`. Video and World are left out: a
// clip takes about 14 minutes and at this size most come out broken
// (docs/BENCHMARKS.md), and World needs ABot World's 13.4 GB of files.
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qvac_sdk/qvac_sdk.dart';
import 'package:qvac_sdk_example/features.dart';
import 'package:qvac_sdk_example/main.dart';

const _showcase = String.fromEnvironment('QVAC_SHOWCASE') == '1';
const _chatModel = String.fromEnvironment('QVAC_SHOWCASE_CHAT');
const _picker = MethodChannel('qvac_sdk/files');
const _app = Key('showcase');

void showcaseTest() {
  testWidgets(
    'showcase: every screen with a result made on this machine, saved as PNG',
    (tester) async {
      final tmp = Directory.systemTemp.path;
      final out = Directory('$tmp/showcase')..createSync(recursive: true);
      final messenger = tester.binding.defaultBinaryMessenger;

      // The file picker, answered with the file the next step names.
      String? nextPick;
      messenger.setMockMethodCallHandler(_picker, (call) async {
        if (call.method != 'pick') return null;
        final path = nextPick!;
        return {'path': path, 'name': path.split('/').last, 'size': File(path).lengthSync()};
      });
      addTearDown(() => messenger.setMockMethodCallHandler(_picker, null));
      String keep(String name, Uint8List bytes) => (File('${out.path}/$name')..writeAsBytesSync(bytes)).path;

      tester.view.physicalSize = const Size(2400, 2160);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      WidgetsApp.debugAllowBannerOverride = false;
      addTearDown(() => WidgetsApp.debugAllowBannerOverride = true);
      await tester.pumpWidget(const RepaintBoundary(key: _app, child: QvacExampleApp()));

      Finder onScreen(Finder f) => find.descendant(of: find.byType(IndexedStack), matching: f);
      Future<void> tap(Finder f) async {
        await tester.tap(onScreen(f));
        await tester.pump();
      }

      // Waits for [done], or for [error] to say what went wrong.
      Future<void> wait(bool Function() done, String what, {String? Function()? error, int minutes = 5}) async {
        final clock = Stopwatch()..start();
        while (!done() && error?.call() == null) {
          if (clock.elapsed > Duration(minutes: minutes)) fail('$what: still waiting after $minutes minutes');
          await tester.pump(const Duration(milliseconds: 100));
        }
        await tester.pump();
        expect(error?.call(), isNull, reason: what);
      }

      // The controller the screen on show listens to.
      T shown<T extends Listenable>() => tester
          .widgetList<ListenableBuilder>(onScreen(find.byType(ListenableBuilder)))
          .map((b) => b.listenable)
          .whereType<T>()
          .first;

      Future<void> open(String screen) async {
        final menu = find.byType(NavigationDrawer);
        final item = find.descendant(of: menu, matching: find.text(screen));
        await tester.scrollUntilVisible(
          item,
          100,
          scrollable: find.descendant(of: menu, matching: find.byType(Scrollable)),
        );
        await tester.tap(item);
        await tester.pump(const Duration(milliseconds: 300));
        if (onScreen(find.text('Run on this device')).evaluate().isEmpty) return;
        await tap(find.text('Run on this device'));
        final holder = shown<ConnectionHolder>();
        await wait(() => holder.connection != null || holder.error != null, 'connect');
        expect(holder.error, isNull);
        await tester.pump(const Duration(milliseconds: 300));
      }

      // Presses Load and waits for the model, then returns the seconds it took.
      Future<String> load(QvacFeatureController c, Finder button) async {
        final clock = Stopwatch()..start();
        await tap(button);
        await wait(() => c.ready || c.error != null, 'load');
        expect(c.error, isNull);
        return _s(clock);
      }

      Future<void> shot(String name, String said) async {
        FocusManager.instance.primaryFocus?.unfocus();
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 50));
        }
        final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(_app));
        final image = await boundary.toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        keep('screen-$name.png', png!.buffer.asUint8List());
        debugPrint('showcase: $name: $said');
      }

      await open('Device');
      await shot('device', 'QvacSupport says ${onDeviceSupport.level.name}: ${onDeviceSupport.reason}');

      await open('Chat');
      final chat = shown<QvacChatController>();
      final model = _chatModel.isNotEmpty
          ? _chatModel
          : '${Directory(tmp).parent.path}/models/qwen3-4b-instruct-2507-q4_k_m.gguf';
      await tester.enterText(find.widgetWithText(TextField, 'Model file (.gguf)'), model);
      var clock = Stopwatch()..start();
      await tap(find.text('Load'));
      await wait(() => (chat.ready && chat.modelSource != null) || chat.error != null, 'chat load');
      expect(chat.error, isNull);
      final chatLoad = _s(clock);
      await tester.enterText(
        find.byWidgetPredicate((w) => w is TextField && w.decoration?.hintText == 'Message'),
        'Why run AI on the user\'s own device? Answer in three short sentences.',
      );
      clock = Stopwatch()..start();
      await tap(find.byTooltip('Send'));
      await wait(() => !chat.generating && chat.lastStats != null, 'chat reply', error: () => chat.error);
      final s = chat.lastStats!;
      await shot(
        'chat',
        'load $chatLoad, reply ${_s(clock)}: ${s.tokens} tokens, ${s.tokensPerSecond} tok/s, '
            'first token ${s.firstTokenMs} ms',
      );

      await open('Translate');
      final translate = shown<QvacTranslateController>();
      final translateLoad = await load(translate, find.text('Load'));
      clock = Stopwatch()..start();
      await tap(find.descendant(of: find.byType(QvacTranslateView), matching: find.text('Translate')));
      await wait(() => translate.output.isNotEmpty && !translate.running, 'translate', error: () => translate.error);
      await shot('translate', 'load $translateLoad, translated in ${_s(clock)}: "${translate.output}"');

      await open('Search');
      final search = shown<QvacSearchController>();
      final searchLoad = await load(search, find.text('Load'));
      clock = Stopwatch()..start();
      await tap(find.text('Index the documents'));
      await wait(() => search.documents.isNotEmpty && !search.busy, 'index', error: () => search.error);
      await tap(find.widgetWithText(FilledButton, 'Search'));
      await wait(() => search.results.isNotEmpty && !search.busy, 'search', error: () => search.error);
      await shot('search', 'load $searchLoad, indexed and searched in ${_s(clock)}: ${search.results}');

      await open('Voice out');
      final speaker = shown<QvacVoiceOutController>();
      final speakLoad = await load(speaker, find.text('Load'));
      clock = Stopwatch()..start();
      await tap(find.text('Speak'));
      await wait(() => speaker.speech != null && !speaker.speaking, 'speak', error: () => speaker.error);
      final speech = speaker.speech!;
      final heard = keep('speech-16k.wav', _at16k(speech));
      await shot(
        'voice-out',
        'load $speakLoad, ${speech.seconds} s of audio at ${speech.sampleRate} Hz in ${_s(clock)}',
      );

      await open('Voice in');
      final voice = shown<QvacVoiceInController>();
      final voiceLoad = await load(voice, find.text('Load'));
      nextPick = heard;
      await tap(find.text('Choose a 16 kHz mono WAV file'));
      await wait(() => onScreen(find.text('WAV file chosen')).evaluate().isNotEmpty, 'pick the speech');
      clock = Stopwatch()..start();
      await tap(find.text('Transcribe the file'));
      await wait(() => voice.transcript.isNotEmpty && !voice.busy, 'transcribe', error: () => voice.error);
      await shot('voice-in', 'load $voiceLoad, heard in ${_s(clock)}: "${voice.transcript.trim()}"');

      await open('Music');
      final music = shown<QvacMusicController>();
      final musicLoad = await load(music, find.textContaining('Load ACE-Step'));
      clock = Stopwatch()..start();
      await tap(find.text('Make music'));
      await wait(() => music.audio != null && !music.running, 'music', error: () => music.error, minutes: 10);
      final made = _s(clock);
      nextPick = keep('music.wav', music.wav!);
      clock = Stopwatch()..start();
      await tap(find.text('Choose a WAV file'));
      await wait(() => music.description != null && !music.running, 'describe', error: () => music.error);
      final d = music.description!;
      await shot(
        'music',
        'load $musicLoad, ${music.audio!.seconds} s made in $made, described in ${_s(clock)}: '
            '${d.caption}, ${d.bpm} bpm, ${d.keyScale}',
      );

      await open('Images');
      final images = shown<QvacImageController>();
      await tester.enterText(
        find.widgetWithText(TextField, 'Model: a QvacModels name or a file'),
        QvacModels.SD_V2_1_1B_Q4_0.name,
      );
      final imageLoad = await load(images, find.text('Load'));
      clock = Stopwatch()..start();
      await tap(find.text('Generate'));
      await wait(() => images.images.isNotEmpty && !images.running, 'image', error: () => images.error, minutes: 10);
      final picture = keep('image.png', images.images.first);
      await shot('images', 'load $imageLoad, 512 x 512 in 20 steps, ${_s(clock)}');

      await open('Upscale');
      final upscale = shown<QvacUpscaleController>();
      final upscaleLoad = await load(upscale, find.text('Load'));
      nextPick = picture;
      clock = Stopwatch()..start();
      await tap(find.text('Choose an image to enlarge'));
      await wait(() => upscale.output != null && !upscale.running, 'upscale', error: () => upscale.error);
      final u = upscale.stats;
      await shot(
        'upscale',
        'load $upscaleLoad, ${u?.width} x ${u?.height} in ${u?.upscaleMs} ms (${_s(clock)} in all)',
      );

      await open('Read text');
      final ocr = shown<QvacOcrController>();
      final ocrLoad = await load(ocr, find.text('Load'));
      nextPick = keep('text.png', await _printedText());
      clock = Stopwatch()..start();
      await tap(find.text('Choose an image with text'));
      await wait(() => ocr.blocks.isNotEmpty && !ocr.running, 'read text', error: () => ocr.error);
      await shot('read-text', 'load $ocrLoad, read in ${_s(clock)}: ${[for (final b in ocr.blocks) b.text]}');

      await open('Classify');
      final classify = shown<QvacClassifyController>();
      final classifyLoad = await load(classify, find.text('Load'));
      final photo = File('${out.path}/photo.jpg');
      nextPick = photo.existsSync() ? photo.path : picture;
      clock = Stopwatch()..start();
      await tap(find.text('Choose an image to classify'));
      await wait(() => classify.results.isNotEmpty && !classify.running, 'classify', error: () => classify.error);
      await shot('classify', 'load $classifyLoad, ${nextPick.split('/').last} in ${_s(clock)}: ${classify.results}');

      await open('Models');
      final catalog = shown<QvacModelsController>();
      await tester.enterText(
        onScreen(find.byWidgetPredicate((w) => w is TextField && (w.decoration?.prefixIcon != null))),
        'whisper tiny',
      );
      await tester.pump();
      final whisper = onScreen(find.text(QvacModels.WHISPER_TINY.name));
      await tester.scrollUntilVisible(
        whisper,
        100,
        scrollable: find.descendant(of: onScreen(find.byType(ListView)), matching: find.byType(Scrollable)).first,
      );
      await tester.tap(whisper);
      await tester.pump();
      await wait(
        () => catalog.status(QvacModels.WHISPER_TINY).info != null,
        'model info',
        error: () => catalog.status(QvacModels.WHISPER_TINY).error,
      );
      await shot(
        'models',
        '${catalog.catalog.length} matches; WHISPER_TINY: ${catalog.status(QvacModels.WHISPER_TINY).fit?.reason}',
      );

      await open('Status');
      final status = shown<QvacRuntimeController>();
      await wait(() => status.resources != null && !status.busy, 'status', error: () => status.error);
      await shot('status', '${status.models.length} models loaded, ${status.capabilities.length} capabilities');

      // Closes both workers: the chat's and the one the other screens share.
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(const Duration(seconds: 2));
    },
    skip: !_showcase,
    timeout: const Timeout(Duration(minutes: 40)),
  );
}

String _s(Stopwatch clock) => '${(clock.elapsedMilliseconds / 1000).toStringAsFixed(1)} s';

/// [speech] as a 16 kHz mono WAV, what Whisper takes.
Uint8List _at16k(Speech speech) {
  final rate = speech.sampleRate ?? 16000;
  final from = speech.samples;
  final to = Int16List((from.length * 16000 / rate).floor());
  for (var i = 0; i < to.length; i++) {
    final x = i * rate / 16000;
    final j = x.floor();
    final next = j + 1 < from.length ? from[j + 1] : from[j];
    to[i] = (from[j] + (next - from[j]) * (x - j)).round();
  }
  return wavBytes(to, 16000);
}

/// A white card with three lines of printed text, as a PNG.
Future<Uint8List> _printedText() async {
  const lines = ['QVAC reads this text', 'on this Mac, offline.', 'qvac_sdk for Dart and Flutter'];
  const width = 960, height = 360;
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder)
    ..drawRect(Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()), Paint()..color = const Color(0xFFFFFFFF));
  for (final (i, line) in lines.indexed) {
    (TextPainter(
      text: TextSpan(
        text: line,
        style: const TextStyle(color: Color(0xFF111111), fontSize: 60),
      ),
      textDirection: TextDirection.ltr,
    )..layout()).paint(canvas, Offset(48, 40.0 + i * 100));
  }
  final image = await recorder.endRecording().toImage(width, height);
  return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}
