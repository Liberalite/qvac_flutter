// The calls added for full contract coverage, against a real QVAC worker.
//
// No model: runtime capabilities, system resources, the pause cycle,
// sessions, the storage listing, the log stream and a loopback RPC server.
// QVAC_LIVE_MODEL (a local chat GGUF): calcTokens, batchCompletion, the tool
// loop (completionOrchestrate), loaded-model info, a named KV cache deleted
// again, and a plugin handler.
// Downloads, each with its own skip, only with QVAC_LIVE_DOWNLOAD=1:
//   LLAMA_3_2_1B_INST_Q4_0 (773.0 MB): the same text calls with no local model;
//   TTS_MULTILINGUAL_SUPERTONIC3_Q4_0 (84.7 MB): textToSpeech;
//   EMBEDDINGGEMMA_300M_Q4_0 (280.5 MB): embed.
//   VAD_SILERO_5_1_2 (0.9 MB): downloadAsset.
// Cached only, never downloaded here: WHISPER_TINY (load, unload).
// Not run live (their models were not approved for download; each is tested
// against a scripted worker in calls_test.dart, and docs/COVERAGE.md lists
// the model it needs): decide, rerank, classify, estimateDisparity, upscale,
// video, worldCreateScene, worldStep, audioGen, audioEdit, audioUnderstand,
// bciTranscribe, bciTranscribeStream. discoverRpcServers asks the
// peer-to-peer network, so it leaves the device and is not run here.
@Tags(['live'])
library;

import 'dart:async';
import 'dart:io';

import 'package:qvac/io.dart';
import 'package:test/test.dart';

void main() {
  final model = Platform.environment['QVAC_LIVE_MODEL'];
  final download = Platform.environment['QVAC_LIVE_DOWNLOAD'] == '1';
  const noModel = 'set QVAC_LIVE_MODEL to a local chat .gguf';
  const noDownload = 'set QVAC_LIVE_DOWNLOAD=1 to download test models from the QVAC registry';
  late QvacClient client;

  setUpAll(() async => client = QvacClient(await QvacWorker.start()));
  tearDownAll(() => client.close());

  group('runtime, no model', () {
    test('getRuntimeCapabilities lists the contracts this worker answers', () async {
      final caps = await client.getRuntimeCapabilities();
      print('capabilities: ${caps.map((c) => '${c.id} v${c.version} (${c.operations.length} ops)').join(', ')}');
      expect(caps, isNotEmpty);
      expect(caps.map((c) => c.id), contains('completion'));
    });

    test('getSystemResources reads the CPU, memory and GPUs, with a sample', () async {
      final r = await client.getSystemResources(sample: true);
      final cpu = r.cpu.value;
      print(
        'cpu: ${cpu?.name} ${cpu?.logicalCores} cores | memory ${r.memoryTotalBytes} | '
        'gpus ${r.gpus.value?.map((g) => '${g.name} metal=${g.drivers['metal']}').join(', ') ?? r.gpus} | '
        'sample cpu ${r.sample?.cpu} memory used ${r.sample?.memoryUsedBytes}',
      );
      expect(r.cpu.isSupported, isTrue);
      expect(cpu!.logicalCores.value, greaterThan(0));
      expect(r.memoryTotalBytes.value, greaterThan(0));
      expect(r.sample, isNotNull);
    });

    test('suspend, state and resume', () async {
      expect(await client.state(), LifecycleState.active);
      await client.suspend();
      final paused = await client.state();
      await client.resume();
      final after = await client.state();
      print('state: active -> $paused -> $after');
      expect(paused, LifecycleState.suspended);
      expect(after, LifecycleState.active);
    });

    test('a session opens, runs a call as itself, and closes', () async {
      final session = client.openSession(name: 'live-test');
      await session.opened;
      expect(await session.heartbeat(), isA<num>());
      final closed = await session.close();
      print('session ${session.sessionId}: cancelled ${closed.cancelled}, released ${closed.releasedModels}');
      expect(closed.cancelled, 0);
      await expectLater(session.heartbeat(), throwsA(isA<QvacException>()));
    });

    test('a session may not pause the worker (owner only)', () async {
      final session = client.openSession();
      Object? error;
      try {
        await session.suspend();
      } on QvacException catch (e) {
        error = e;
      }
      await session.close();
      print('session suspend: $error');
      expect(error, isA<QvacException>().having((e) => e.code, 'code', 'OWNER_ONLY'));
      expect(await client.state(), LifecycleState.active);
    });

    test('cleanupStorage lists the model store and removes nothing', () async {
      final r = await client.cleanupStorage();
      print(
        'storage: ${r.apps.map((a) => '${a.appName}${a.current ? ' (this)' : ''}: ${a.models.length} models').join(', ')}'
        ' | unlinked ${r.unlinked.length} | removed ${r.removed}',
      );
      expect(r.removed, isEmpty);
    });

    test('loggingStream delivers the worker\'s lines', () async {
      final lines = <QvacLogMessage>[];
      final sub = client.loggingStream(id: sdkAllLogId).listen(lines.add);
      // Loading a missing file makes the worker log; the load itself fails.
      await expectLater(
        client.loadModel(modelSrc: '/nonexistent/qvac-live-test.gguf', modelType: ModelType.llm),
        throwsA(isA<QvacException>()),
      );
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await sub.cancel();
      print('log: ${lines.length} lines; first: ${lines.isEmpty ? '-' : lines.first}');
      expect(lines, isNotEmpty);
    });

    test('the registry: list, search, one model', () async {
      final all = await client.modelRegistryList();
      final whisper = await client.modelRegistrySearch(filter: 'tiny', engine: ModelType.whisper);
      final tiny = QvacModels.WHISPER_TINY;
      final one = await client.modelRegistryGetModel(tiny.registryPath!, tiny.registrySource!);
      print(
        'registry: ${all.length} models; ${whisper.length} tiny Whisper models; one: ${one.name} ${one.expectedSize} B',
      );
      expect(all.length, greaterThan(100));
      expect(whisper, isNotEmpty);
      expect(one.src, tiny.src);
    });

    test('downloadAsset of a cached file returns its id at once (VAD_SILERO_5_1_2, 0.9 MB)', () async {
      final seen = <double>[];
      final id = await client.downloadAsset(
        assetSrc: QvacModels.VAD_SILERO_5_1_2.src,
        onProgress: (p) => seen.add(p.percentage),
      );
      print('downloadAsset: $id, progress frames $seen');
      expect(id, isNotEmpty);
    }, skip: download ? false : noDownload);

    test('loadModel and unloadModel, a cached registry model (WHISPER_TINY)', () async {
      final info = await client.getModelInfo(name: QvacModels.WHISPER_TINY.name);
      if (!info.isCached) {
        markTestSkipped('WHISPER_TINY is not cached; nothing is downloaded here');
        return;
      }
      final id = await client.loadRegistryModel(QvacModels.WHISPER_TINY);
      expect((await client.getLoadedModelInfo(modelId: id)).modelType, ModelType.whisper);
      await client.unloadModel(id);
      Object? gone;
      try {
        await client.getLoadedModelInfo(modelId: id);
      } on QvacException catch (e) {
        gone = e.code;
      }
      print('unloaded $id; asking for it again: $gone');
      expect(gone, isNotNull);
    });

    test('startRpcServer on loopback, then stopRpcServer (or the worker says it has no RPC server)', () async {
      // A free loopback port (the worker takes 1 to 65535, not 0).
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();
      try {
        final server = await client.startRpcServer(host: '127.0.0.1', port: port);
        print('rpc server: ${server.serverId} at ${server.url}, rdma ${server.rdmaCapable}');
        expect(server.url, startsWith('127.0.0.1'));
        await client.stopRpcServer(serverId: server.serverId);
      } on QvacException catch (e) {
        // Measured 2026-12-09: SDK 0.26.0's default worker registers no RPC
        // server provider; only a worker bundled with
        // `rpcServerProvider: '@qvac/sdk/ggml-rpc-server/provider'` serves.
        print('rpc server: ${e.code}: ${e.message} [worker: ${e.details['message']}]');
        expect(e.code, 'RPC_SERVER_OPERATION_FAILED');
        expect('${e.details['message']}', contains('No RPC server provider'));
        await expectLater(
          client.stopRpcServer(serverId: 'not-started'),
          throwsA(isA<QvacException>().having((e) => e.code, 'code', 'RPC_SERVER_OPERATION_FAILED')),
        );
      }
    });
  });

  void textCalls(String Function() llm) {
    test('calcTokens counts a prompt', () async {
      final raw = await client.calcTokens(modelId: llm(), text: 'Hello there, general Kenobi.');
      final chat = await client.calcTokens(
        modelId: llm(),
        history: const [ChatMessage.system('Be brief.'), ChatMessage.user('Hello there, general Kenobi.')],
      );
      print('calcTokens: raw $raw, with the chat template $chat');
      expect(raw, greaterThan(3));
      expect(chat, greaterThan(raw));
    });

    test('batchCompletion answers two prompts at once, each as it would alone', () async {
      // Greedy decoding: a prompt's batch answer must equal its answer alone.
      // (Measured 2026-12-09: Llama 3.2 1B answers these prompts "Power" and
      // "Yes" alone too, so the words themselves are not the check.)
      const prompts = {'one': 'Reply with the single word: alpha', 'two': 'Reply with the single word: beta'};
      const params = {'temperature': 0, 'predict': 12};
      final alone = <String, String>{};
      for (final MapEntry(:key, :value) in prompts.entries) {
        final r = await client
            .completion(modelId: llm(), history: [ChatMessage.user(value)], generationParams: params)
            .result;
        alone[key] = r.contentText;
      }
      final run = client.batchCompletion(
        modelId: llm(),
        prompts: [
          for (final MapEntry(:key, :value) in prompts.entries)
            BatchPrompt(id: key, history: [ChatMessage.user(value)], generationParams: params),
        ],
      );
      final events = await run.events.length;
      final results = await run.results;
      print(
        'batch: $events events; ${results.map((r) => '${r.id}="${r.completion.contentText.trim()}"').join(', ')}; '
        'alone: $alone; stats ${(await run.stats)?.raw}',
      );
      expect(results.map((r) => r.id), ['one', 'two']);
      for (final r in results) {
        expect(r.completion.contentText, isNotEmpty);
        expect(r.completion.contentText, alone[r.id], reason: 'prompt ${r.id}');
      }
      expect((await run.stats)?.raw['avgConcurrentSeq'], 2);
    });

    test('getLoadedModelInfo describes the loaded model', () async {
      final info = await client.getLoadedModelInfo(modelId: llm());
      print(
        'loaded: ${info.modelType} handlers ${info.handlers} dialect ${info.toolDialect} '
        'leases ${info.leaseCount} at ${info.loadedAt} fit ${info.fitProbe?.verdict}',
      );
      expect(info.modelType, ModelType.llm);
      expect(info.handlers, contains('completionStream'));
    });

    test('invokePlugin and invokePluginStream call the model\'s plugin handlers by name', () async {
      final counted = await client.invokePlugin<Map<String, Object?>>(
        modelId: llm(),
        handler: 'calcTokens',
        // A handler takes the same request as its contract method, `type` included.
        params: {'type': 'calcTokens', 'modelId': llm(), 'text': 'Hello there, general Kenobi.'},
      );
      final pieces = await client
          .invokePluginStream<Map<String, Object?>>(
            modelId: llm(),
            handler: 'completionStream',
            params: {
              'type': 'completionStream',
              'modelId': llm(),
              'history': [
                {'role': 'user', 'content': 'Reply with the single word: ready'},
              ],
              'stream': true,
              'generationParams': {'temperature': 0, 'predict': 8},
            },
          )
          .toList();
      print('invokePlugin calcTokens: $counted | invokePluginStream completionStream: ${pieces.length} pieces');
      expect(counted['tokens'], greaterThan(3));
      expect(pieces, isNotEmpty);
    });

    test('a named KV cache is made by a completion and deleted again', () async {
      const key = 'qvac-dart-live-test-cache';
      await client
          .completion(
            modelId: llm(),
            history: [const ChatMessage.user('Say ok.')],
            generationParams: {'temperature': 0, 'predict': 4},
            kvCache: key,
          )
          .result;
      await client.deleteCache(kvCacheKey: key);
      print('deleteCache: $key deleted');
    });
  }

  group('with a local chat model', () {
    late String llm;
    setUpAll(() async {
      if (model == null) return;
      llm = await client.loadModel(
        modelSrc: model,
        modelType: ModelType.llm,
        // parallel 2: batchCompletion needs two sequences (measured: the
        // worker refuses a batch on a model loaded without it).
        modelConfig: {'ctxSize': 4096, 'tools': true, 'parallel': 2},
      );
    });
    tearDownAll(() async {
      if (model != null) await client.unloadModel(llm);
    });

    if (model != null) textCalls(() => llm);

    test('cancel by request id stops a running completion', () async {
      final run = client.completion(
        modelId: llm,
        history: [const ChatMessage.user('Write a long story about a lighthouse keeper.')],
        // Within one sequence's share of the context (the model has parallel 2).
        generationParams: {'predict': 1024},
      );
      var deltas = 0;
      final firstText = Completer<void>();
      final sub = run.listen(
        (e) {
          if (e.type == CompletionEventType.contentDelta && ++deltas == 1) firstText.complete();
        },
        onError: (Object e) {
          if (!firstText.isCompleted) firstText.completeError(e);
        },
      );
      await firstText.future;
      await client.cancel(requestId: run.requestId);
      Object? outcome;
      try {
        outcome = (await run.result).stopReason;
      } on QvacException catch (e) {
        outcome = e.code;
      }
      await sub.cancel();
      print('cancel: stopped after $deltas deltas, outcome $outcome');
      expect(deltas, lessThan(1024));
      expect(outcome, anyOf('cancelled', 'CANCELLED', 'INFERENCE_CANCELLED'));
    }, skip: model == null ? noModel : false);

    test('finetune getState answers for the loaded model', () async {
      final dir = await Directory.systemTemp.createTemp('qvac_finetune_state_');
      final state = await client
          .finetune(
            modelId: llm,
            operation: 'getState',
            options: FinetuneOptions(
              trainDatasetDir: dir.path,
              outputParametersDir: '${dir.path}/out',
              validation: const FinetuneValidation.none(),
            ),
          )
          .result;
      await dir.delete(recursive: true);
      print('finetune state: ${state.status}');
      expect(state.status, isNotEmpty);
    }, skip: model == null ? noModel : false);

    test('completionOrchestrate: the worker runs the tool loop, the Dart handler answers', () async {
      final run = client.completionOrchestrate(
        modelId: llm,
        history: const [
          ChatMessage.system('Use the get_weather tool for weather questions.'),
          ChatMessage.user('What is the weather in Tokyo right now?'),
        ],
        tools: const [
          {
            'type': 'function',
            'name': 'get_weather',
            'description': 'The current weather in a city',
            'parameters': {
              'type': 'object',
              'properties': {
                'city': {'type': 'string', 'description': 'The city'},
              },
              'required': ['city'],
            },
          },
        ],
        toolHandlers: {
          'get_weather': (args) => {'city': args['city'], 'temperatureC': 21, 'sky': 'clear'},
        },
        generationParams: {'temperature': 0, 'predict': 256},
      );
      final done = await run.result;
      print(
        'orchestrate: ${done.turns} turns, calls ${done.toolCalls.map((c) => '${c.name}(${c.arguments})')}, '
        'answer "${done.completion.contentText.trim()}"',
      );
      expect(done.toolCalls.map((c) => c.name), contains('get_weather'));
      expect(done.turns, greaterThanOrEqualTo(2));
      expect(done.completion.contentText, contains('21'));
    }, skip: model == null ? noModel : false);
  });

  group('downloads from the QVAC registry', () {
    test('textToSpeech speaks a sentence (TTS_MULTILINGUAL_SUPERTONIC3_Q4_0, 84.7 MB)', () async {
      final tts = await client.loadRegistryModel(
        QvacModels.TTS_MULTILINGUAL_SUPERTONIC3_Q4_0,
        modelConfig: {'ttsEngine': 'supertonic', 'language': 'en', 'voice': 'F1'},
        onProgress: (_) {},
      );
      final run = client.textToSpeech(modelId: tts, text: 'On-device speech from Dart.');
      final chunks = await run.chunkStream.length;
      final speech = await run.result;
      print('textToSpeech: ${speech.seconds?.toStringAsFixed(2)} s at ${speech.sampleRate} Hz in $chunks chunks');
      expect(speech.samples, isNotEmpty);
      expect(speech.toWav().length, greaterThan(44));
      await client.unloadModel(tts);
    }, skip: download ? false : noDownload);

    test('embed one text (EMBEDDINGGEMMA_300M_Q4_0, 280.5 MB)', () async {
      final e = await client.loadRegistryModel(QvacModels.EMBEDDINGGEMMA_300M_Q4_0, onProgress: (_) {});
      final r = await client.embed(modelId: e, text: 'A fox in the snow.');
      print('embed: ${r.embedding.length} dimensions, stats ${r.stats}');
      expect(r.embedding.length, greaterThan(100));
      await client.unloadModel(e);
    }, skip: download ? false : noDownload);
  });

  group('with LLAMA_3_2_1B_INST_Q4_0 from the registry (773.0 MB)', () {
    late String llm;
    setUpAll(() async {
      if (!download) return;
      llm = await client.loadRegistryModel(
        QvacModels.LLAMA_3_2_1B_INST_Q4_0,
        modelConfig: {'ctxSize': 4096, 'parallel': 2},
        onProgress: (_) {},
      );
    });
    tearDownAll(() async {
      if (download) await client.unloadModel(llm);
    });

    if (download) {
      textCalls(() => llm);
    } else {
      test('text calls on Llama 3.2 1B', () {}, skip: noDownload);
    }
  });
}
