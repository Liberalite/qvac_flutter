// The features whose models the owner approved on 2026-12-10, against a real
// QVAC worker. Each feature starts a worker of its own, so the peak memory it
// prints is that feature's alone: the worker's peak physical footprint, read
// with macOS `footprint` (on Apple silicon it counts GPU memory too).
//
// Each test has its own skip and runs only with QVAC_LIVE_DOWNLOAD=1. A model
// set of 1 GB or more that is not in the QVAC cache yet is downloaded only
// with QVAC_LIVE_DOWNLOAD_LARGE=1 as well; without it that test says so and
// skips.
//
//   MOBILENETV3_3CLASS_V3_FP16 (3.1 MB): classify
//   REALESRGAN_X4PLUS_ANIME_6B (17.9 MB): upscale
//   LAYA_MULTILINGUAL_322M_Q8_0 (348.4 MB): decide
//   BCI_WINDOWED (87.8 MB): bciTranscribe and bciTranscribeStream, on a
//     made-up signal (no recording of brain signals ships with QVAC), so
//     they prove the calls, not what the model reads
//   SD_V2_1_1B_Q4_0 (2,185.5 MB): diffusion
//   ACE-Step 1.5 Turbo (3,277 MB, four files): audioGen, audioUnderstand,
//     audioEdit
//   ABot World 0.5B (13,353.8 MB, four files): worldCreateScene, worldStep
//   Wan 2.2 TI2V 5B (16,340.5 MB, three files): video, 49 frames; about 15
//     minutes on an M5 Max, nearly all of it the VAE decode;
//     QVAC_LIVE_WAN_ENCODER=UMT5_XXL_ENC_Q8_0 swaps its 11.4 GB text encoder
//     for ABot World's 6.0 GB one
//
// Inputs are Tether's own sample pictures, installed with the runtime
// (@qvac/classification-ggml/test), and what earlier tests here made. What
// the tests make is written to QVAC_LIVE_OUT (default: a temporary folder).
@Tags(['live'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:qvac/io.dart';
import 'package:test/test.dart';

final _download = Platform.environment['QVAC_LIVE_DOWNLOAD'] == '1';
final _large = Platform.environment['QVAC_LIVE_DOWNLOAD_LARGE'] == '1';
const _noDownload = 'set QVAC_LIVE_DOWNLOAD=1 to download test models from the QVAC registry';
final Object _skip = _download ? false : _noDownload;

/// Loading a large model and running it takes minutes, not the default 30 s.
const _long = Timeout(Duration(minutes: 30));
final _out = Directory(
  Platform.environment['QVAC_LIVE_OUT'] ?? Directory.systemTemp.createTempSync('qvac_live_models_').path,
)..createSync(recursive: true);

void main() {
  final samples = '${QvacRuntime.locate().nodeModulesDir}/@qvac/classification-ggml/test';

  group('small models', () {
    test(
      'classify: Tether\'s six sample photos, each in its own class (MOBILENETV3_3CLASS_V3_FP16)',
      () async {
        await _measured('classify', (client, timer) async {
          final id = await client.loadRegistryModel(QvacModels.MOBILENETV3_3CLASS_V3_FP16, onProgress: (_) {});
          timer.loaded();
          const expected = {
            'meal_1': 'food',
            'meal_2': 'food',
            'report_1': 'report',
            'report_2': 'report',
            'other_1': 'other',
            'other_2': 'other',
          };
          final seen = <String, String>{};
          for (final MapEntry(key: name, value: label) in expected.entries) {
            final r = await client.classify(modelId: id, image: File('$samples/images/$name.jpg').readAsBytesSync());
            seen[name] = '${r.first.label} ${(r.first.confidence * 100).toStringAsFixed(1)}%';
            expect(r, hasLength(3), reason: name);
            expect(r.first.label, label, reason: name);
          }
          timer.ran();
          return 'top class per photo: $seen';
        });
      },
      skip: _skip,
      timeout: _long,
    );

    test(
      'upscale: a 200 x 100 PNG comes back 800 x 400 (REALESRGAN_X4PLUS_ANIME_6B)',
      () async {
        await _measured('upscale', (client, timer) async {
          final id = await client.loadRegistryModel(
            QvacModels.REALESRGAN_X4PLUS_ANIME_6B,
            modelConfig: {
              'mode': 'upscale',
              'upscaler': {'tileSize': 128},
            },
            onProgress: (_) {},
          );
          timer.loaded();
          final source = File('$samples/fixtures/bridgedepth-left.png').readAsBytesSync();
          final run = client.upscale(modelId: id, image: source);
          final streamed = await run.toList();
          final done = await run.result;
          timer.ran();
          final png = done.outputs.single;
          File('${_out.path}/upscaled.png').writeAsBytesSync(png);
          expect(streamed, hasLength(1));
          expect(_pngSize(source), (200, 100));
          expect(_pngSize(png), (800, 400));
          expect(done.stats?.width, 800);
          return '${_pngSize(png)} PNG, ${png.length} B, ${done.stats?.upscaleMs} ms on ${done.stats?.backendDevice}';
        });
      },
      skip: _skip,
      timeout: _long,
    );

    test(
      'decide: one ticket, three kinds of question, and a batch of two (LAYA_MULTILINGUAL_322M_Q8_0)',
      () async {
        await _measured('decide', (client, timer) async {
          // Tether's example loads it on the CPU.
          final id = await client.loadRegistryModel(
            QvacModels.LAYA_MULTILINGUAL_322M_Q8_0,
            modelConfig: {'device': 'cpu'},
            onProgress: (_) {},
          );
          timer.loaded();
          final questions = {
            'department': DecisionQuestion.choice(
              instructions: 'Which team should handle this ticket?',
              criteria: ['billing', 'technical'],
            ),
            'urgency': DecisionQuestion.score(
              instructions: 'How urgent is this?',
              criteria: ['not urgent', 'somewhat urgent', 'very urgent'],
            ),
            'refund': DecisionQuestion.noul(instructions: 'The customer asks for a refund.'),
          };
          final one = await client.decide(
            modelId: id,
            state: 'My payment failed twice and I was charged both times. Please refund the duplicate.',
            questions: questions,
          );
          final batch = await client.decide(
            modelId: id,
            states: ['The app crashes when I open settings.', 'I was billed twice this month, please refund one.'],
            questions: questions,
          );
          timer.ran();
          final a = one.single.answers;
          expect(a['department']?.choice, 'billing');
          expect(a['refund']?.noul, greaterThan(0.5));
          expect(a['urgency']?.score, isNotNull);
          expect(batch, hasLength(2));
          expect(batch.first.answers['department']?.choice, 'technical');
          expect(batch.last.answers['department']?.choice, 'billing');
          return 'department ${a['department']?.choice} (${a['department']?.confidence.toStringAsFixed(3)}), '
              'urgency score ${a['urgency']?.score}, refund ${a['refund']?.noul?.toStringAsFixed(3)}; '
              'batch: ${batch.map((r) => r.answers['department']?.choice).join(', ')}';
        });
      },
      skip: _skip,
      timeout: _long,
    );

    test(
      'bciTranscribe and bciTranscribeStream run on a made-up signal (BCI_WINDOWED)',
      () async {
        await _measured('bci', (client, timer) async {
          final id = await client.loadRegistryModel(
            QvacModels.BCI_WINDOWED,
            modelConfig: {
              'whisperConfig': {'language': 'en', 'temperature': 0.0},
              'bciConfig': {'dayIdx': 1},
            },
            onProgress: (_) {},
          );
          timer.loaded();
          // 2,000 steps of 20 ms (40 s) on 512 channels, the documented layout:
          // [steps u32 LE][channels u32 LE] then float32 rows. Noise, not speech.
          final signal = _madeUpSignal(steps: 2000, channels: 512);
          final file = File('${_out.path}/made_up_signal.bin')..writeAsBytesSync(signal);
          final whole = await client.bciTranscribe(modelId: id, neuralData: QvacMedia.file(file.path), metadata: true);
          final fromBytes = await client.bciTranscribe(modelId: id, neuralData: QvacMedia.bytes(signal));
          final updates = await client
              .bciTranscribeStream(
                modelId: id,
                neuralData: Stream.fromIterable([
                  for (var i = 0; i < signal.length; i += 64 * 1024)
                    signal.sublist(i, i + 64 * 1024 > signal.length ? signal.length : i + 64 * 1024),
                ]),
                emit: 'full',
              )
              .toList();
          timer.ran();
          expect(whole.segments, isNotEmpty);
          expect(fromBytes.text, whole.text, reason: 'the same signal as a file and as bytes');
          return 'file: "${whole.text.trim()}" (${whole.segments.length} segments); bytes: "${fromBytes.text.trim()}"; '
              'stream: ${updates.length} updates, last "${updates.isEmpty ? '' : updates.last.text.trim()}" '
              '(noise in, so the words mean nothing)';
        });
      },
      skip: _skip,
      timeout: _long,
    );
  });

  group('medium models', () {
    test(
      'diffusion: a 512 x 512 picture from a prompt (SD_V2_1_1B_Q4_0)',
      () async {
        if (!await _cachedOrAllowed([QvacModels.SD_V2_1_1B_Q4_0])) return;
        await _measured('diffusion', (client, timer) async {
          // SD 2.1 predicts v, as Tether's diffusion examples load it.
          final id = await client.loadRegistryModel(
            QvacModels.SD_V2_1_1B_Q4_0,
            modelConfig: {'prediction': 'v'},
            onProgress: (_) {},
          );
          timer.loaded();
          final run = client.diffusion(
            modelId: id,
            prompt: 'a quiet forest path in morning light, photo',
            negativePrompt: 'blurry, low quality, watermark, text',
            width: 512,
            height: 512,
            steps: 20,
            seed: 42,
          );
          final ticks = await run.progressStream.toList();
          final done = await run.result;
          timer.ran();
          final png = done.outputs.single;
          File('${_out.path}/sd21.png').writeAsBytesSync(png);
          expect(ticks, isNotEmpty);
          expect(ticks.last.step, ticks.last.totalSteps);
          expect(_pngSize(png), (512, 512));
          return '512 x 512 PNG, ${png.length} B, ${ticks.length} ticks, stats ${done.stats}';
        });
      },
      skip: _skip,
      timeout: _long,
    );

    test(
      'audioGen, audioUnderstand and audioEdit on one track (ACE-Step 1.5 Turbo)',
      () async {
        final parts = {
          'textEncModelSrc': QvacModels.AUDIOGEN_QWEN3_EMBEDDING_0_6B_Q8_0,
          'lmModelSrc': QvacModels.AUDIOGEN_ACESTEP_5HZ_LM_0_6B_Q8_0,
          'ditModelSrc': QvacModels.AUDIOGEN_ACESTEP_V15_TURBO_Q4_K_M,
          'vaeModelSrc': QvacModels.AUDIOGEN_VAE_BF16,
        };
        if (!await _cachedOrAllowed(parts.values.toList())) return;
        await _measured('music', (client, timer) async {
          final id = await client.loadModel(
            modelType: QvacModelType.audiogenGgml,
            modelConfig: {
              for (final MapEntry(:key, :value) in parts.entries) key: value.src,
              'useGpu': true,
              'inferenceSteps': 8,
            },
            onProgress: (_) {},
          );
          timer.loaded();
          final gen = client.audioGen(
            modelId: id,
            caption: 'Lo-fi hip hop with mellow piano, soft drums and a warm bass line',
            lyrics: '[Instrumental]',
            seed: 42,
            duration: 10,
          );
          final stages = await gen.progressStream.map((p) => p.stage).toSet();
          final track = await gen.result;
          final wav = File('${_out.path}/track.wav')..writeAsBytesSync(track.audio.toWav());
          timer.mark('audioGen');
          expect(track.audio.sampleRate, 48000);
          expect(track.audio.channels, 2);
          // Measured 2026-12-10: 10 s asked, 9.2 s made (the 5 Hz LM's own length).
          expect(track.audio.seconds, closeTo(10, 1.5));

          final heard = await client
              .audioUnderstand(modelId: id, sourceAudio: QvacMedia.file(wav.path), seed: 11)
              .result;
          timer.mark('audioUnderstand');
          expect(heard.description.caption, isNotEmpty);

          // The WAV file's bytes, converted: the worker refuses them as they are.
          final edit = client.audioEdit(
            modelId: id,
            sourceAudio: audioGenSourceFromWav(wav.readAsBytesSync()),
            operations: [AudioEditOperation.repaint(caption: 'analog synth solo', start: 3, end: 7)],
            seed: 22883,
          );
          final edited = await edit.result;
          File('${_out.path}/edited.wav').writeAsBytesSync(edited.audio.toWav());
          timer.mark('audioEdit');
          expect(edited.audio.seconds, closeTo(track.audio.seconds, 0.1));
          final d = heard.description;
          return 'audioGen ${track.audio.seconds.toStringAsFixed(2)} s at ${track.audio.sampleRate} Hz x '
              '${track.audio.channels}, stages $stages, rtf ${track.stats?.realTimeFactor}; '
              'audioUnderstand "${d.caption}", ${d.bpm} bpm, ${d.keyScale}, ${d.timeSignature}, '
              '${d.audioCodes.length} codes; audioEdit ${edited.audio.seconds.toStringAsFixed(2)} s';
        });
      },
      skip: _skip,
      timeout: _long,
    );
  });

  group('large models', () {
    test(
      'worldCreateScene and worldStep: a world from one picture, walked three blocks (ABot World 0.5B)',
      () async {
        final parts = {
          'taehvModelSrc': QvacModels.ABOT_WORLD_0_5B_LF_TAEHV_VAE,
          't5XxlModelSrc': QvacModels.UMT5_XXL_ENC_Q8_0,
          'vaeModelSrc': QvacModels.ABOT_WORLD_0_5B_LF_WAN_VAE,
        };
        if (!await _cachedOrAllowed([QvacModels.ABOT_WORLD_0_5B_Q8_0, ...parts.values])) return;
        await _measured('world', (client, timer) async {
          final id = await client.loadRegistryModel(
            QvacModels.ABOT_WORLD_0_5B_Q8_0,
            modelConfig: {
              'mode': 'world',
              for (final MapEntry(:key, :value) in parts.entries) key: value.src,
              'world': {'seed': 42, 'kvCache': true, 'frameJpegQuality': 85},
            },
            onProgress: (_) {},
          );
          timer.loaded();
          // The diffusion test's picture when it ran first, else Tether's photo.
          final made = File('${_out.path}/sd21.png');
          final image = made.existsSync()
              ? made.readAsBytesSync()
              : File('$samples/images/other_1.jpg').readAsBytesSync();
          final scene = await client.worldCreateScene(
            modelId: id,
            prompt: '| unknown | A realistic outdoor world scene with a navigable path.',
            image: image,
            width: 448,
            height: 256,
            returnPack: true,
          );
          timer.mark('worldCreateScene');
          expect(scene.scene, isNotNull);
          final blocks = <String>[];
          for (final keys in [
            {WalkKey.w},
            {WalkKey.w, WalkKey.l},
            <WalkKey>{},
          ]) {
            final run = client.worldStep(modelId: id, keys: keys);
            final streamed = await run.frameStream.length;
            final done = await run.result;
            expect(done.frames, hasLength(streamed));
            expect(done.frames, isNotEmpty);
            expect(done.frames.first.sublist(0, 2), [0xFF, 0xD8], reason: 'JPEG frames (frameJpegQuality)');
            final name = keys.isEmpty ? 'idle' : keys.map((k) => k.wire).join('+');
            File('${_out.path}/world_${name.replaceAll('+', '')}_0.jpg').writeAsBytesSync(done.frames.first);
            blocks.add('$name ${done.frames.length} frames ${done.stats?.stepMs} ms mask ${done.stats?.actionMask}');
          }
          timer.mark('worldStep x3');
          return 'scene ${scene.stats?.width} x ${scene.stats?.height} in ${scene.stats?.sceneCreateMs} ms, '
              'pack ${scene.scene!.length} B; blocks: ${blocks.join('; ')}';
        });
      },
      skip: _skip,
      timeout: _long,
    );

    test(
      'video: a short clip from a prompt (Wan 2.2 TI2V 5B)',
      () async {
        // Tether's set names UMT5_XXL_FP16 (11.4 GB); QVAC_LIVE_WAN_ENCODER may
        // name the ABot set's UMT5_XXL_ENC_Q8_0 (6.0 GB) where disk is short.
        final encoder = QvacModels.byName[Platform.environment['QVAC_LIVE_WAN_ENCODER'] ?? 'UMT5_XXL_FP16']!;
        final parts = {'t5XxlModelSrc': encoder, 'vaeModelSrc': QvacModels.WAN_2_2_COMFYUI_REPACKAGED_VAE};
        if (!await _cachedOrAllowed([QvacModels.WAN2_2_TI2V_5B_Q5_K_S, ...parts.values])) return;
        await _measured('video', (client, timer) async {
          // As Tether's Wan 2.2 example loads it.
          final id = await client.loadRegistryModel(
            QvacModels.WAN2_2_TI2V_5B_Q5_K_S,
            modelConfig: {
              'mode': 'video',
              for (final MapEntry(:key, :value) in parts.entries) key: value.src,
              'diffusionFlashAttention': true,
              'offloadToCpu': true,
              'vaeTiling': true,
            },
            onProgress: (_) {},
          );
          timer.loaded();
          // Tether's cheap smoke-test shape: 640 x 352 (multiples of 32), 49
          // frames at 24 fps, Turbo's 4 steps with guidance off. At 17 frames
          // the same seed comes out smeared with either text encoder
          // (measured 2026-12-10, docs/BENCHMARKS.md).
          final run = client.video(
            modelId: id,
            prompt: 'A white porcelain cup on a wooden table, steam curling upward, slow camera move, warm light',
            width: 640,
            height: 352,
            videoFrames: 49,
            fps: 24,
            steps: 4,
            cfgScale: 1,
            seed: 42,
            options: {'flowShift': 5.0, 'vaeTiling': true},
          );
          final ticks = await run.progressStream.toList();
          final done = await run.result;
          timer.ran();
          final avi = done.outputs.single;
          File('${_out.path}/video.avi').writeAsBytesSync(avi);
          expect(ascii.decode(avi.sublist(0, 4)), 'RIFF');
          expect(ascii.decode(avi.sublist(8, 11)), 'AVI');
          expect(ticks, isNotEmpty);
          final s = done.stats?.raw ?? const {};
          return 'encoder ${encoder.name}; AVI ${avi.length} B, ${done.stats?.videoFrames} frames ${done.stats?.width} x ${done.stats?.height} '
              'at ${done.stats?.fps} fps, ${ticks.length} ticks, generation ${done.stats?.generationMs} ms '
              '(text ${s['conditionerMs']} ms, denoise ${s['denoiseMs']} ms, VAE decode ${s['vaeMs']} ms)';
        });
      },
      skip: _skip,
      timeout: _long,
    );
  });
}

/// Times a feature on a worker of its own.
class _Timer {
  final _clock = Stopwatch()..start();
  final marks = <String>[];
  var _last = Duration.zero;

  void mark(String what) {
    final now = _clock.elapsed;
    marks.add('$what ${_ms(now - _last)}');
    _last = now;
  }

  void loaded() => mark('start and load');
  void ran() => mark('call');
  static String _ms(Duration d) => '${(d.inMilliseconds / 1000).toStringAsFixed(1)} s';
}

/// Runs [body] on a fresh worker and prints its wall times, the worker's peak
/// memory and what [body] returns.
Future<void> _measured(String name, Future<String> Function(QvacClient client, _Timer timer) body) async {
  final before = _children();
  final timer = _Timer();
  final client = QvacClient(await QvacWorker.start());
  final worker = _children().difference(before);
  try {
    final summary = await body(client, timer);
    print('$name: ${timer.marks.join(', ')}; worker peak memory ${_peakFootprint(worker) ?? 'not measured'}');
    print('$name: $summary');
  } finally {
    await client.close();
  }
}

/// The process ids of this process's children.
Set<int> _children() {
  final r = Process.runSync('pgrep', ['-P', '$pid']);
  return {for (final line in (r.stdout as String).split('\n')) ?int.tryParse(line.trim())};
}

/// The largest physical footprint the worker process reached, macOS only.
String? _peakFootprint(Set<int> pids) {
  if (!Platform.isMacOS || pids.length != 1) return null;
  final r = Process.runSync('footprint', ['-p', '${pids.single}']);
  final m = RegExp(r'phys_footprint_peak:\s*([\d.]+)\s*([KMG]B)').firstMatch(r.stdout as String);
  return m == null ? null : '${m[1]} ${m[2]}';
}

/// Whether [models] may be used: cached already, or small enough to
/// download, or QVAC_LIVE_DOWNLOAD_LARGE=1. Otherwise the test says why and skips.
Future<bool> _cachedOrAllowed(List<QvacModel> models) async {
  final total = models.fold<int>(0, (sum, m) => sum + m.expectedSize);
  if (_large || total < 1000000000) return true;
  final client = QvacClient(await QvacWorker.start());
  try {
    for (final m in models) {
      if (!(await client.getModelInfo(name: m.name)).isCached) {
        markTestSkipped(
          '${m.name} is not cached and the set is ${(total / 1e6).toStringAsFixed(1)} MB: '
          'set QVAC_LIVE_DOWNLOAD_LARGE=1 to download it',
        );
        return false;
      }
    }
    return true;
  } finally {
    await client.close();
  }
}

/// A made-up neural recording in the BCI file layout: [steps] and [channels]
/// as little-endian uint32, then float32 values, row by row.
Uint8List _madeUpSignal({required int steps, required int channels}) {
  final data = ByteData(8 + steps * channels * 4)
    ..setUint32(0, steps, Endian.little)
    ..setUint32(4, channels, Endian.little);
  var seed = 7;
  for (var i = 0; i < steps * channels; i++) {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    data.setFloat32(8 + i * 4, seed / 0x7fffffff - 0.5, Endian.little);
  }
  return data.buffer.asUint8List();
}

/// A PNG's width and height, from its header.
(int, int) _pngSize(List<int> png) {
  expect(png.sublist(1, 4), ascii.encode('PNG'));
  final d = ByteData.sublistView(Uint8List.fromList(png.sublist(16, 24)));
  return (d.getUint32(0), d.getUint32(4));
}
