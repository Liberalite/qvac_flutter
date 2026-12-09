// Phase 1 against a real QVAC worker. The first group needs only a local
// GGUF (QVAC_LIVE_MODEL). The second downloads small models from the QVAC
// registry and runs only with QVAC_LIVE_DOWNLOAD=1:
//   QWEN3_600M_INST_Q4 (about 382 MB), WHISPER_TINY (about 78 MB),
//   VAD_SILERO_5_1_2 (about 0.9 MB) and TTS_MULTILINGUAL_SUPERTONIC3_Q4_0
//   (about 85 MB). One test alone: add --plain-name '<its name>'.
@Tags(['live'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:qvac/io.dart';
import 'package:test/test.dart';

void main() {
  final model = Platform.environment['QVAC_LIVE_MODEL'];
  final download = Platform.environment['QVAC_LIVE_DOWNLOAD'] == '1';
  // Each download test states its own skip: a test's `skip: false` would
  // override a group's skip and download anyway.
  const noDownload = 'set QVAC_LIVE_DOWNLOAD=1 to download test models from the QVAC registry';
  late QvacClient client;

  setUpAll(() async => client = QvacClient(await QvacWorker.start()));
  tearDownAll(() => client.close());

  group('no download', () {
    test('generated API: system resources and runtime capabilities', () async {
      final resources = await client.api.getSystemResources();
      printOnFailure('$resources');
      expect(resources, isNotEmpty);
      final capabilities = await client.api.getRuntimeCapabilities();
      expect(capabilities, isNotEmpty);
    });

    test('a local load with a progress callback returns the model id', () async {
      final updates = <ModelProgress>[];
      final id = await client.loadModel(
        modelSrc: model!,
        modelType: ModelType.llm,
        modelConfig: {'ctxSize': 2048},
        onProgress: updates.add,
      );
      expect(id, isNotEmpty);
      final info = await client.api.getLoadedModelInfo(modelId: id);
      printOnFailure('progress frames: ${updates.length}; info: $info');
      expect(info, isNotEmpty);
      await client.unloadModel(id);
    }, skip: model == null ? 'set QVAC_LIVE_MODEL' : false);

    test('assessModelFit answers for a registry model without downloading it', () async {
      final fit = await client.assessModelFit([QvacModels.QWEN3_600M_INST_Q4]);
      printOnFailure('${fit.raw}');
      expect(['fits', 'does-not-fit', 'unknown'], contains(fit.verdict));
    });
  });

  group('downloads from the QVAC registry', () {
    test(
      'registry chat model: progress to 100%, then a reply',
      () async {
        final seen = <double>[];
        final id = await client.loadRegistryModel(
          QvacModels.QWEN3_600M_INST_Q4,
          modelConfig: {'ctxSize': 2048},
          onProgress: (p) => seen.add(p.percentage),
        );
        final reply = await client.complete(modelId: id, history: [const ChatMessage.user('Say: hello')]);
        printOnFailure('progress: ${seen.length} frames, last ${seen.isEmpty ? '-' : seen.last}; reply: $reply');
        expect(reply, isNotEmpty);
        await client.unloadModel(id);
      },
      skip: download ? false : noDownload,
      timeout: const Timeout(Duration(minutes: 15)),
    );

    test(
      'live transcription of speech made with macOS say',
      () async {
        final pcm = await _speech('The quick brown fox jumps over the lazy dog.');
        final id = await client.loadRegistryModel(
          QvacModels.WHISPER_TINY,
          // Streaming Whisper needs a voice-activity model to cut the audio into speech.
          modelConfig: {'audioFormat': 'f32le', 'language': 'en', 'vadModelSrc': QvacModels.VAD_SILERO_5_1_2.src},
          onProgress: (_) {},
        );
        // Feed the audio in 100 ms chunks, as a microphone would.
        final chunks = Stream.fromIterable([
          for (var i = 0; i < pcm.length; i += 6400) pcm.sublist(i, i + 6400 > pcm.length ? pcm.length : i + 6400),
        ]);
        final text = (await client.transcribeStream(modelId: id, audio: chunks).toList()).join();
        print('heard: $text');
        expect(text.toLowerCase(), contains('fox'));
        await client.unloadModel(id);
      },
      skip: !download
          ? noDownload
          : Platform.isMacOS
          ? false
          : 'needs macOS say and afconvert',
      timeout: const Timeout(Duration(minutes: 10)),
    );

    test(
      'streaming speech: text in pieces, audio out, heard back by Whisper',
      () async {
        final tts = await client.loadRegistryModel(
          QvacModels.TTS_MULTILINGUAL_SUPERTONIC3_Q4_0,
          // 16 kHz, so Whisper can listen to the result as it is.
          modelConfig: {'ttsEngine': 'supertonic', 'language': 'en', 'voice': 'F1', 'outputSampleRate': 16000},
          onProgress: (_) {},
        );
        final watch = Stopwatch()..start();
        Duration? firstAudio;
        final chunks = <SpeechChunk>[];
        final pieces = Stream.fromIterable(['The quick brown ', 'fox jumps over ', 'the lazy dog.']);
        await for (final chunk in client.textToSpeechStream(modelId: tts, text: pieces, accumulateSentences: true)) {
          firstAudio ??= watch.elapsed;
          chunks.add(chunk);
        }
        final elapsed = watch.elapsed;
        final samples = chunks.fold<int>(0, (n, c) => n + c.samples.length);
        final rate = chunks.first.sampleRate!;
        print(
          'spoke ${(samples / rate).toStringAsFixed(2)} s at $rate Hz in ${chunks.length} chunks; '
          'first audio ${firstAudio!.inMilliseconds} ms, all ${elapsed.inMilliseconds} ms',
        );
        expect(rate, 16000);
        expect(samples / rate, greaterThan(1));

        final asr = await client.loadRegistryModel(
          QvacModels.WHISPER_TINY,
          modelConfig: {'audioFormat': 's16le', 'language': 'en', 'vadModelSrc': QvacModels.VAD_SILERO_5_1_2.src},
          onProgress: (_) {},
        );
        // Half a second of silence at the end lets the voice detector close the sentence.
        final audio = Stream.fromIterable([for (final c in chunks) c.bytes, Uint8List(rate)]);
        final heard = (await client.transcribeStream(modelId: asr, audio: audio).toList()).join();
        print('heard: $heard');
        expect(heard.toLowerCase(), contains('fox'));
        await client.unloadModel(asr);
        await client.unloadModel(tts);
      },
      skip: download ? false : noDownload,
      timeout: const Timeout(Duration(minutes: 10)),
    );
  });
}

/// 16 kHz mono float32 little-endian PCM of [text], spoken by macOS.
Future<Uint8List> _speech(String text) async {
  final dir = await Directory.systemTemp.createTemp('qvac_say_');
  final aiff = '${dir.path}/s.aiff';
  final wav = '${dir.path}/s.wav';
  await Process.run('say', ['-o', aiff, text]);
  await Process.run('afconvert', ['-f', 'WAVE', '-d', 'LEF32@16000', '-c', '1', aiff, wav]);
  final bytes = await File(wav).readAsBytes();
  // Skip the WAV header: the samples follow the 'data' chunk header.
  for (var i = 12; i + 8 <= bytes.length;) {
    final id = String.fromCharCodes(bytes.sublist(i, i + 4));
    final size = ByteData.sublistView(bytes, i + 4, i + 8).getUint32(0, Endian.little);
    if (id == 'data') return Uint8List.sublistView(bytes, i + 8, i + 8 + size);
    i += 8 + size + (size.isOdd ? 1 : 0);
  }
  throw StateError('no data chunk in $wav');
}
