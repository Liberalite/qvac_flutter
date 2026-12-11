import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:qvac_sdk/qvac_sdk.dart';

import 'fake_worker.dart';

final _png = base64Decode(tinyPngBase64);

ServerConnection _server() => ServerConnection(
  QvacServerClient(
    Uri.parse('http://127.0.0.1:11435/v1/'),
    httpClient: MockClient((_) async => http.Response('{"object":"list","data":[{"id":"sd"}]}', 200)),
  ),
  support: const QvacSupport(level: QvacSupportLevel.unsupported, reason: 'web'),
);

/// The types of the calls [worker] got, in order.
List<Object?> _types(FakeWorker worker) => worker.sent.map((p) => p['type']).toList();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('every on-device controller', () {
    test('on a QVAC server: a plain sentence that it runs on this device only, and no request', () async {
      final server = _server();
      final controllers = <QvacFeatureController>[
        QvacImageController(server),
        QvacUpscaleController(server),
        QvacOcrController(server),
        QvacClassifyController(server),
        QvacTranslateController(server),
        QvacMusicController(server),
        QvacVideoController(server),
        QvacWorldController(server),
      ];
      for (final c in controllers) {
        await c.loadModel('sd');
        expect(c.modelId, isNull, reason: '${c.runtimeType}');
        expect(c.error, allOf(contains('runs only on this device'), contains('a QVAC server does not offer it')));
      }
      final music = controllers[5] as QvacMusicController;
      await music.loadAceStep();
      expect(music.error, startsWith('Music runs only on this device'));
    });

    test('dispose unloads the model the controller loaded, and the connection forgets it', () async {
      final worker = FakeWorker(reply: baseReply);
      final connection = onDevice(worker);
      final ocr = QvacOcrController(connection);
      await ocr.loadModel('/models/ocr.gguf');
      expect(connection.loadedModels, {'id-ggml-ocr': '/models/ocr.gguf'});
      ocr.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(_types(worker), ['loadModel', 'unloadModel']);
      expect(connection.loadedModels, isEmpty);
    });

    test('disposing while a call runs stops it in the worker, and nothing is heard after', () async {
      final worker = FakeWorker(reply: baseReply, frames: (_) => null);
      final c = QvacImageController(onDevice(worker));
      await c.loadModel('/models/sd.gguf');
      final running = c.generate('a fox');
      await Future<void>.delayed(Duration.zero);
      c.dispose();
      await running.timeout(const Duration(milliseconds: 200));
      expect(worker.cancelled, 1);
      expect(_types(worker), ['loadModel', 'diffusionStream', 'unloadModel']);
    });

    test('disposing voice in while it listens throws nothing', () async {
      final worker = FakeWorker(reply: baseReply, frames: (_) => null);
      final voice = QvacVoiceInController(onDevice(worker));
      await voice.loadModel('/models/ggml-tiny.bin');
      final mic = StreamController<List<int>>();
      final listening = voice.listen(mic.stream);
      await Future<void>.delayed(Duration.zero);
      voice.dispose();
      await Future<void>.delayed(Duration.zero);
      expect(worker.cancelled, 1);
      await mic.close();
      listening.ignore();
    });

    test('loading another model unloads the first', () async {
      final worker = FakeWorker(
        reply: (p) =>
            p['type'] == 'loadModel' ? {'type': 'loadModel', 'success': true, 'modelId': p['modelSrc']} : baseReply(p),
      );
      final c = QvacClassifyController(onDevice(worker));
      await c.loadModel('/a.gguf');
      await c.loadModel('/b.gguf');
      await Future<void>.delayed(Duration.zero);
      expect(_types(worker), ['loadModel', 'loadModel', 'unloadModel']);
      expect(worker.sent.last['modelId'], '/a.gguf');
      expect(c.connection.loadedModels.keys, ['/b.gguf']);
    });

    test('a call before any model is loaded says to load one, in plain words', () async {
      final c = QvacImageController(onDevice(FakeWorker(reply: baseReply)));
      await c.generate('a fox');
      expect(c.error, 'Load a model for this first.');
      expect(c.running, isFalse);
    });
  });

  group('image generation', () {
    test('steps stream in, then the images and their numbers', () async {
      final worker = FakeWorker(
        reply: baseReply,
        frames: (p) => [
          {'step': 1, 'totalSteps': 2, 'elapsedMs': 10},
          {'step': 2, 'totalSteps': 2, 'elapsedMs': 20},
          {'data': tinyPngBase64},
          {
            'done': true,
            'stats': {'generationMs': 30},
          },
        ],
      );
      final c = QvacImageController(onDevice(worker));
      await c.loadModel('/models/sd.gguf');
      expect(worker.sent.first['modelType'], 'sdcpp-generation');
      final fractions = <double?>[];
      c.addListener(() => fractions.add(c.fraction));
      await c.generate('a red fox in snow', width: 256, height: 256, steps: 2, seed: 7);
      final request = worker.sent.last;
      expect(request['type'], 'diffusionStream');
      expect(request['prompt'], 'a red fox in snow');
      expect([request['width'], request['height'], request['steps'], request['seed']], [256, 256, 2, 7]);
      expect(fractions, containsAllInOrder([0.5, 1.0]));
      expect(c.images.single, _png);
      expect(c.stats, {'generationMs': 30});
      expect(c.step, isNull);
      expect(c.error, isNull);
    });

    test('stop ends the run in the worker; what was made stays, and it is no error', () async {
      final worker = FakeWorker(reply: baseReply, frames: (_) => null);
      final c = QvacImageController(onDevice(worker));
      await c.loadModel('/models/sd.gguf');
      c.images = [_png];
      final running = c.generate('a fox');
      await Future<void>.delayed(Duration.zero);
      expect(c.running, isTrue);
      await c.stop();
      await running.timeout(const Duration(milliseconds: 200));
      expect(worker.cancelled, 1);
      expect(c.running, isFalse);
      expect(c.error, isNull);
      expect(c.images.single, _png);
    });

    test('an error the worker reports mid-run reads plainly', () async {
      final worker = FakeWorker(
        reply: baseReply,
        frames: (_) => [
          {'error': 'ggml_metal: out of memory'},
        ],
      );
      final c = QvacImageController(onDevice(worker));
      await c.loadModel('/models/sd.gguf');
      await c.generate('a fox');
      expect(c.error, 'The image could not be made. Try again, or ask for a smaller size.');
    });
  });

  group('upscaling', () {
    test('loads in upscale mode with its tile size, and returns the enlarged PNG with its numbers', () async {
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
      final c = QvacUpscaleController(onDevice(worker), tileSize: 64);
      await c.loadModel('REALESRGAN_X4PLUS_ANIME_6B');
      expect(_types(worker), ['assessModelFit', 'loadModel']);
      // The fit check carries the upscale mode too: measured 2026-12-10, the
      // worker cannot check this upscaler without it.
      final fit = (worker.sent.first['models'] as List).single as Map;
      expect(fit['modelConfig'], worker.sent[1]['modelConfig']);
      expect(worker.sent[1]['modelConfig'], {
        'mode': 'upscale',
        'upscaler': {'tileSize': 64},
      });
      expect(worker.sent[1]['modelSrc'], QvacModels.REALESRGAN_X4PLUS_ANIME_6B.src);
      await c.upscale(_png);
      expect(worker.sent.last['image'], tinyPngBase64);
      expect(c.source, _png);
      expect(c.output, _png);
      expect(c.stats?.width, 4);
      expect(c.stats?.backendDevice, 'gpu');
    });
  });

  group('reading text', () {
    test('blocks arrive as they are found, then all of them with the numbers', () async {
      final worker = FakeWorker(
        reply: baseReply,
        frames: (_) => [
          {
            'blocks': [
              {'text': 'QVAC', 'confidence': 0.99},
            ],
          },
          {
            'blocks': [
              {'text': 'on device', 'confidence': 0.9},
            ],
          },
          {
            'done': true,
            'stats': {'totalTime': 40},
          },
        ],
      );
      final c = QvacOcrController(onDevice(worker));
      await c.loadModel('/models/ocr.gguf');
      final seen = <int>[];
      c.addListener(() => seen.add(c.blocks.length));
      await c.read(_png, paragraph: true);
      expect(seen, containsAllInOrder([1, 2]));
      expect(c.text, 'QVAC\non device');
      expect(c.stats, {'totalTime': 40});
      expect(worker.sent.last['options'], {'paragraph': true});
      expect((worker.sent.last['image'] as Map)['type'], 'base64');
    });
  });

  group('classification', () {
    test('the results, most likely first; stop cancels by the request id it sent', () async {
      final worker = FakeWorker(
        reply: baseReply,
        frames: (p) => [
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
      await c.loadModel('/models/mobilenet.gguf');
      expect(worker.sent.first['modelType'], 'ggml-classification');
      await c.classify(_png, topK: 2);
      expect(c.results.map((r) => r.label), ['cat', 'dog']);
      expect(worker.sent.last['topK'], 2);

      final quiet = FakeWorker(reply: baseReply, frames: (_) => null);
      final waiting = QvacClassifyController(onDevice(quiet));
      await waiting.loadModel('/m.gguf');
      final running = waiting.classify(_png);
      await Future<void>.delayed(Duration.zero);
      final requestId = quiet.sent.last['requestId'];
      await waiting.stop();
      expect(quiet.sent.last, {'type': 'cancel', 'operation': 'request', 'requestId': requestId});
      running.ignore();
    });
  });

  group('translation', () {
    test('a Bergamot model gets its language pair when it loads, and none per call', () async {
      final worker = FakeWorker(
        reply: baseReply,
        frames: (_) => [
          {'token': 'Hola'},
          {'token': ' mundo'},
          {
            'done': true,
            'stats': {'tokensPerSecond': 90},
          },
        ],
      );
      final c = QvacTranslateController(onDevice(worker), from: 'en', to: 'es');
      await c.loadModel('BERGAMOT_EN_ES');
      final load = worker.sent[1];
      expect(load['modelType'], 'nmtcpp-translation');
      expect(load['modelConfig'], {'engine': 'Bergamot', 'from': 'en', 'to': 'es'});
      final outputs = <String>[];
      c.addListener(() => outputs.add(c.output));
      await c.translate('Hello world');
      final request = worker.sent.last;
      expect(request['modelType'], 'nmt');
      expect(request.containsKey('from') || request.containsKey('to'), isFalse);
      expect(outputs, containsAllInOrder(['Hola', 'Hola mundo']));
      expect(c.output, 'Hola mundo');
      expect(c.stats, {'tokensPerSecond': 90});
    });

    test('a chat model takes the pair with each call', () async {
      final worker = FakeWorker(
        reply: baseReply,
        frames: (_) => [
          {'token': 'Bonjour'},
          {'done': true},
        ],
      );
      final c = QvacTranslateController(onDevice(worker), from: 'en', to: 'fr');
      await c.loadModel('QWEN3_600M_INST_Q4');
      expect(c.chatModel, isTrue);
      expect(worker.sent[1]['modelConfig'], isNull);
      await c.translate('Hello');
      expect(worker.sent.last['modelType'], 'llm');
      expect([worker.sent.last['from'], worker.sent.last['to']], ['en', 'fr']);
      expect(c.output, 'Bonjour');
    });
  });

  group('music', () {
    test('ACE-Step: the four files checked for fit as one load, then loaded by their config keys', () async {
      final worker = FakeWorker(reply: baseReply);
      final c = QvacMusicController(onDevice(worker));
      await c.loadAceStep();
      expect(_types(worker), ['assessModelFit', 'loadModel']);
      // Measured 2026-12-10: the worker refuses the four files checked one by
      // one; it checks them as the load that names them in its config.
      final fit = (worker.sent.first['models'] as List).single as Map;
      expect(fit.containsKey('modelSrc'), isFalse);
      expect(fit['modelConfig'], worker.sent[1]['modelConfig']);
      final load = worker.sent[1];
      // Measured 2026-12-10: the worker refuses a load with no modelSrc; the
      // JS SDK sends '' for a model named only in its config.
      expect(load['modelSrc'], '');
      expect(load['modelType'], 'audiogen-ggml');
      expect((load['modelConfig'] as Map)['useGpu'], isTrue);
      expect(
        (load['modelConfig'] as Map).keys,
        containsAll(['textEncModelSrc', 'lmModelSrc', 'ditModelSrc', 'vaeModelSrc']),
      );
      expect(c.modelSource, 'ACE-Step 1.5 Turbo');
    });

    test('a set that does not fit is refused before anything downloads', () async {
      final worker = FakeWorker(
        reply: (p) => p['type'] == 'assessModelFit' ? doesNotFit('needs 6 GB, 3 GB free') : baseReply(p),
      );
      final c = QvacMusicController(onDevice(worker));
      await c.loadAceStep();
      expect(_types(worker), ['assessModelFit']);
      expect(c.error, allOf(contains('needs 6 GB, 3 GB free'), contains('Choose a smaller model')));
    });

    test('a track: progress by stage, then the audio as WAV; a description of a recording', () async {
      final pcm = Uint8List(48000 * 2 * 2); // one second, stereo, 16-bit
      final worker = FakeWorker(
        reply: baseReply,
        frames: (p) => switch (p['type']) {
          'audioGenStream' => [
            {
              'type': 'audioGenStream',
              'progress': {'stage': 'diffusion', 'step': 4, 'total': 8},
            },
            {
              'type': 'audioGenStream',
              'data': base64Encode(pcm),
              'sampleRate': 48000,
              'channels': 2,
              'bitsPerSample': 16,
            },
            {
              'type': 'audioGenStream',
              'done': true,
              'stats': {
                'metadata': {'seed': 42},
              },
            },
          ],
          _ => [
            {
              'type': 'audioUnderstand',
              'done': true,
              'understand': {'caption': 'calm piano', 'bpm': 72, 'keyScale': 'C major'},
            },
          ],
        },
      );
      final c = QvacMusicController(onDevice(worker));
      await c.loadAceStep();
      final stages = <String?>[];
      c.addListener(() => stages.add(c.stage?.toString()));
      await c.generate('calm piano', lyrics: '  ', seconds: 1);
      final request = worker.sent.last;
      expect(request['caption'], 'calm piano');
      expect(request.containsKey('lyrics'), isFalse, reason: 'blank lyrics are not sent');
      expect(request['duration'], 1.0);
      expect(stages, contains('diffusion 4 of 8'));
      expect(c.audio?.seconds, 1.0);
      expect(c.stats?.metadata?.seed, 42);
      expect(String.fromCharCodes(c.wav!.sublist(0, 4)), 'RIFF');

      // A WAV file's bytes go out as the 48 kHz stereo float samples the
      // worker takes (measured 2026-12-10: it refuses the WAV file itself).
      await c.describeWav(c.wav!);
      final sent = worker.sent.last['sourceAudio']! as Map;
      expect(sent['type'], 'base64');
      expect(base64Decode(sent['value']! as String).length, 48000 * 2 * 4);
      expect(c.description?.caption, 'calm piano');
      expect(c.description?.bpm, 72);

      await c.describeWav(utf8.encode('not audio'));
      expect(c.error, 'This file is not a WAV file. Choose a .wav file.');
    });
  });

  group('video and worlds', () {
    test('Wan 2.2: three files checked as one load, then the clip with Tether\'s Turbo recipe', () async {
      final worker = FakeWorker(
        reply: baseReply,
        frames: (_) => [
          {'type': 'videoStream', 'step': 1, 'totalSteps': 4, 'elapsedMs': 5},
          {'type': 'videoStream', 'data': base64Encode(utf8.encode('RIFF....AVI '))},
          {
            'type': 'videoStream',
            'done': true,
            'stats': {'videoFrames': 49, 'width': 640, 'height': 352},
          },
        ],
      );
      final c = QvacVideoController(onDevice(worker));
      expect(c.isWan, isFalse);
      await c.loadWan();
      expect(c.isWan, isTrue);
      final fit = (worker.sent.first['models'] as List).single as Map;
      expect((fit['modelSrc'] as Map)['name'], 'WAN2_2_TI2V_5B_Q5_K_S');
      expect(fit['modelConfig'], worker.sent[1]['modelConfig']);
      expect(worker.sent[1]['modelSrc'], QvacModels.WAN2_2_TI2V_5B_Q5_K_S.src);
      // As Tether's example (diffusion-txt2vid-wan22.js) loads it.
      expect(worker.sent[1]['modelConfig'], {
        'mode': 'video',
        't5XxlModelSrc': QvacModels.UMT5_XXL_FP16.src,
        'vaeModelSrc': QvacModels.WAN_2_2_COMFYUI_REPACKAGED_VAE.src,
        'device': 'gpu',
        'threads': 4,
        'diffusionFlashAttention': true,
        'offloadToCpu': true,
        'vaeTiling': true,
      });
      final fractions = <double?>[];
      c.addListener(() => fractions.add(c.fraction));
      await c.generate('waves');
      final run = worker.sent.last;
      expect(run['mode'], 'txt2vid');
      // At 17 frames the clip comes out smeared; Turbo runs 4 steps, guidance 1.
      expect(
        [run['videoFrames'], run['fps'], run['width'], run['height'], run['steps'], run['cfgScale'], run['flowShift']],
        [49, 24.0, 640, 352, 4, 1.0, 5.0],
      );
      expect(run['negativePrompt'], QvacVideoController.wanNegativePrompt);
      expect(fractions, contains(0.25));
      expect(utf8.decode(c.video!), 'RIFF....AVI ');
      expect(c.stats?.videoFrames, 49);

      await c.generate('waves', frames: 81, steps: 8);
      expect([worker.sent.last['videoFrames'], worker.sent.last['steps']], [81, 8]);

      await c.generate('waves', initImage: _png);
      expect(worker.sent.last['mode'], 'img2vid');
    });

    test('a world: created from a picture, then walked with the keys held, frame by frame', () async {
      final worker = FakeWorker(
        reply: baseReply,
        frames: (p) => switch (p['type']) {
          'worldSceneStream' => [
            {
              'type': 'worldSceneStream',
              'done': true,
              'stats': {'sceneCreateMs': 900},
            },
          ],
          _ => [
            {'type': 'worldStepStream', 'data': tinyPngBase64},
            {'type': 'worldStepStream', 'data': tinyPngBase64},
            {'type': 'worldStepStream', 'step': 1, 'totalSteps': 2, 'elapsedMs': 30},
            {
              'type': 'worldStepStream',
              'done': true,
              'stats': {'frames': 2, 'stepMs': 30},
            },
          ],
        },
      );
      final c = QvacWorldController(onDevice(worker));
      await c.loadAbotWorld();
      final fit = (worker.sent.first['models'] as List).single as Map;
      expect((fit['modelSrc'] as Map)['name'], 'ABOT_WORLD_0_5B_Q8_0');
      expect(fit['modelConfig'], worker.sent[1]['modelConfig']);
      expect((worker.sent[1]['modelConfig'] as Map)['mode'], 'world');

      await c.step({WalkKey.w});
      expect(c.error, 'Create a world first.');

      await c.create('a forest path', _png);
      expect(c.hasWorld, isTrue);
      expect(c.scene?.stats?.sceneCreateMs, 900);
      expect(c.frame, _png);

      await c.step({WalkKey.a, WalkKey.w});
      expect(worker.sent.last['keys'], ['W', 'A'], reason: 'in contract order');
      expect(c.frames, hasLength(2));
      expect(c.stats?.stepMs, 30);
      expect(c.error, isNull);
    });
  });

  group('runtime', () {
    Map<String, Object?> ok(Object value) => {
      'status': 'supported',
      'value': value,
      'provenance': {'source': 'test'},
    };

    Map<String, Object?> runtimeReply(Map<String, Object?> p) => switch (p['type']) {
      'getSystemResources' => {
        'type': 'getSystemResources',
        'capabilities': {
          'cpu': ok({'name': ok('Apple M5 Max'), 'logicalCores': ok(18)}),
          'memory': {'totalBytes': ok(137438953472)},
          'gpus': ok([
            {
              'id': 'gpu0',
              'name': ok('Apple M5 Max'),
              'drivers': {'metal': ok(true)},
            },
          ]),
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
          {'id': 'completion', 'version': 1, 'operations': <Object?>[]},
          {'id': 'ocr', 'version': 1, 'operations': <Object?>[]},
        ],
      },
      'state' => {'type': 'state', 'state': 'active'},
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

    test('refresh reads the device, the capabilities, the state and each loaded model', () async {
      final worker = FakeWorker(reply: runtimeReply);
      final connection = onDevice(worker);
      final ocr = QvacOcrController(connection);
      await ocr.loadModel('/models/ocr.gguf');
      final runtime = QvacRuntimeController(connection);
      await runtime.refresh();
      expect(runtime.error, isNull);
      expect(runtime.resources?.cpu.value?.name.value, 'Apple M5 Max');
      expect(runtime.resources?.sample?.cpu.value, 0.25);
      expect(runtime.capabilities.map((c) => c.id), ['completion', 'ocr']);
      expect(runtime.state, LifecycleState.active);
      expect(runtime.models.keys, ['id-ggml-ocr']);
      expect(runtime.models['id-ggml-ocr']?.handlers, ['ocrStream']);
      expect(worker.sent.firstWhere((p) => p['type'] == 'getSystemResources')['sample'], true);
      runtime.dispose();
    });

    test('pause and resume, by hand and with the app hidden and shown', () async {
      var paused = false;
      final worker = FakeWorker(
        reply: (p) {
          if (p['type'] == 'suspend') paused = true;
          if (p['type'] == 'resume') paused = false;
          return p['type'] == 'state' ? {'type': 'state', 'state': paused ? 'suspended' : 'active'} : runtimeReply(p);
        },
      );
      final binding = TestWidgetsFlutterBinding.instance;
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final runtime = QvacRuntimeController(onDevice(worker), pauseInBackground: true);
      await runtime.suspend();
      expect(_types(worker), ['suspend', 'state']);
      expect(runtime.state, LifecycleState.suspended);
      await runtime.resume();
      expect(runtime.state, LifecycleState.active);
      worker.sent.clear();

      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await Future<void>.delayed(Duration.zero);
      expect(paused, isTrue, reason: 'hidden: the worker pauses');
      binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      expect(paused, isFalse, reason: 'shown: it resumes');
      expect(_types(worker).where((t) => t == 'suspend' || t == 'resume'), ['suspend', 'resume']);
      runtime.dispose();
    });

    test('a QVAC server reports none of it: said plainly', () async {
      final runtime = QvacRuntimeController(_server());
      await runtime.refresh();
      expect(runtime.error, contains('A QVAC server does not report its device or models'));
    });
  });

  group('model downloads', () {
    Map<String, Object?> modelsReply(Map<String, Object?> p) => switch (p['type']) {
      'getModelInfo' => {
        'type': 'getModelInfo',
        'modelInfo': {'name': p['name'], 'isCached': false, 'isLoaded': false, 'expectedSize': 15396512},
      },
      _ => baseReply(p),
    };

    test('the catalog filters by engine and words, smallest first, without renamed models', () {
      final c = QvacModelsController(onDevice(FakeWorker(reply: baseReply)), engines: {ModelType.ocr});
      expect(c.catalog, isNotEmpty);
      expect(c.catalog.every((m) => m.engine == ModelType.ocr && !m.deprecated), isTrue);
      final sizes = [for (final m in c.catalog) m.expectedSize];
      expect(sizes, [...sizes]..sort());
      c.query = 'latin';
      expect(c.catalog.map((m) => m.name), contains('OCR_LATIN'));
      c.query = 'no such model anywhere';
      expect(c.catalog, isEmpty);
    });

    test('inspect: downloaded or not, and whether it fits', () async {
      final worker = FakeWorker(reply: modelsReply);
      final c = QvacModelsController(onDevice(worker));
      await c.inspect(QvacModels.OCR_LATIN);
      final s = c.status(QvacModels.OCR_LATIN);
      expect(s.cached, isFalse);
      expect(s.fit?.reason, 'OCR_LATIN fits in this device\'s memory.');
      expect(_types(worker), ['getModelInfo', 'assessModelFit']);
    });

    test('download and load with progress; the loaded model is tracked and can be unloaded', () async {
      final worker = FakeWorker(
        reply: modelsReply,
        scriptsLoads: true,
        frames: (p) => switch (p['type']) {
          'downloadAsset' => [
            {'type': 'modelProgress', 'percentage': 40, 'downloaded': 4, 'total': 10},
            {'type': 'downloadAsset', 'success': true, 'assetId': 'a1'},
          ],
          _ => [
            {'type': 'modelProgress', 'percentage': 60, 'downloaded': 6, 'total': 10},
            {'type': 'loadModel', 'success': true, 'modelId': 'ocr-1'},
          ],
        },
      );
      final connection = onDevice(worker);
      final c = QvacModelsController(connection);
      final progress = <double?>[];
      c.addListener(() => progress.add(c.status(QvacModels.OCR_LATIN).progress));
      await c.download(QvacModels.OCR_LATIN);
      expect(progress, contains(40.0));
      final id = await c.load(QvacModels.OCR_LATIN);
      expect(id, 'ocr-1');
      expect(progress, contains(60.0));
      expect(connection.loadedModels, {'ocr-1': 'OCR_LATIN'});
      final load = worker.sent.firstWhere((p) => p['type'] == 'loadModel');
      expect(load['withProgress'], true);
      expect(load['modelSrc'], QvacModels.OCR_LATIN.src);
      await c.unload(QvacModels.OCR_LATIN);
      expect(connection.loadedModels, isEmpty);
      expect(c.status(QvacModels.OCR_LATIN).modelId, isNull);
    });

    test('a model that does not fit is not downloaded', () async {
      final worker = FakeWorker(
        reply: (p) => p['type'] == 'assessModelFit' ? doesNotFit('needs 9 GB') : modelsReply(p),
      );
      final c = QvacModelsController(onDevice(worker));
      await c.download(QvacModels.OCR_LATIN);
      expect(await c.load(QvacModels.OCR_LATIN), isNull);
      expect(_types(worker), ['assessModelFit', 'assessModelFit']);
      expect(c.status(QvacModels.OCR_LATIN).error, contains('needs 9 GB'));
    });

    test('on a QVAC server: said plainly', () async {
      final c = QvacModelsController(_server());
      await c.inspect(QvacModels.OCR_LATIN);
      expect(c.status(QvacModels.OCR_LATIN).error, contains('A QVAC server keeps its own models'));
    });
  });
}
