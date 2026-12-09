// End-to-end against a real QVAC worker. Skipped unless QVAC_LIVE_MODEL names
// a local GGUF chat model and a runtime is installed (`dart run
// qvac:install_runtime` or QVAC_SDK_DIR):
//
//   QVAC_LIVE_MODEL=/path/model.gguf dart test -t live
//
// QVAC_LIVE_BUNDLE=<folder from `dart run qvac:bundle_runtime`> also runs the
// worker from that self-contained folder.
@Tags(['live'])
library;

import 'dart:io';

import 'package:qvac/io.dart';
import 'package:test/test.dart';

void main() {
  final model = Platform.environment['QVAC_LIVE_MODEL'];
  final bundle = Platform.environment['QVAC_LIVE_BUNDLE'];

  test(
    'a bundled runtime folder, with no JavaScript on disk, starts a worker and chats',
    () async {
      final scripts = Directory(
        bundle!,
      ).listSync(recursive: true).where((f) => RegExp(r'\.(m|c)?js$').hasMatch(f.path)).toList();
      expect(scripts, isEmpty, reason: 'the folder carries bundles and native add-ons only');

      final worker = await QvacWorker.start(runtime: QvacRuntime.bundled(bundle));
      final client = QvacClient(worker);
      addTearDown(client.close);
      expect(worker.runtime.nodeModulesDir, isNull);
      expect(worker.runtime.sdkVersion, supportedSdkVersion);

      final modelId = await client.loadModel(
        modelSrc: model!,
        modelType: ModelType.llm,
        modelConfig: {'ctxSize': 2048},
      );
      final reply =
          (await client
                  .completion(
                    modelId: modelId,
                    history: [const ChatMessage.user('Reply with the single word: ready')],
                    generationParams: {'temperature': 0, 'predict': 16},
                  )
                  .where((e) => e.type == CompletionEventType.contentDelta)
                  .map((e) => e.text)
                  .toList())
              .join();
      printOnFailure('reply: $reply');
      expect(reply.toLowerCase(), contains('ready'));
      await client.close();
      expect(worker.exitCode, isNotNull, reason: 'the Bare process exits after close()');
    },
    skip: model == null || bundle == null ? 'set QVAC_LIVE_MODEL and QVAC_LIVE_BUNDLE to run' : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'starts a worker, loads a model, streams a reply, shuts down',
    () async {
      final worker = await QvacWorker.start();
      final client = QvacClient(worker);
      addTearDown(client.close);

      expect(await client.heartbeat(), isA<num>());

      final modelId = await client.loadModel(
        modelSrc: model!,
        modelType: ModelType.llm,
        modelConfig: {'ctxSize': 2048},
      );
      final events = await client
          .completion(
            modelId: modelId,
            history: [const ChatMessage.user('Reply with the single word: ready')],
            generationParams: {'temperature': 0, 'predict': 16},
          )
          .toList();

      final text = events.where((e) => e.type == CompletionEventType.contentDelta).map((e) => e.text).join();
      final stats = events.firstWhere((e) => e.type == CompletionEventType.completionStats).stats!;
      printOnFailure('reply: $text\nstats: $stats');
      expect(text.toLowerCase(), contains('ready'));
      expect(stats['tokensPerSecond'], isA<num>());
      expect(events.last.type, CompletionEventType.completionDone);

      await client.unloadModel(modelId);
      await client.close();
      expect(worker.exitCode, isNotNull, reason: 'the Bare process exits after close()');
    },
    skip: model == null ? 'set QVAC_LIVE_MODEL to a local .gguf to run' : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    'cancelling a completion stops generation and keeps the worker usable',
    () async {
      final worker = await QvacWorker.start();
      final client = QvacClient(worker);
      addTearDown(client.close);
      final modelId = await client.loadModel(
        modelSrc: model!,
        modelType: ModelType.llm,
        modelConfig: {'ctxSize': 2048},
      );

      var deltas = 0;
      await for (final e in client.completion(
        modelId: modelId,
        history: [const ChatMessage.user('Count from 1 to 500, one number per line.')],
      )) {
        if (e.type == CompletionEventType.contentDelta && ++deltas >= 5) break; // cancels the stream
      }
      expect(deltas, 5);
      // The same worker still answers after the cancel.
      expect(await client.heartbeat(), isA<num>());
      final again = await client.complete(modelId: modelId, history: [const ChatMessage.user('Say: ok')]);
      expect(again, isNotEmpty);
    },
    skip: model == null ? 'set QVAC_LIVE_MODEL to a local .gguf to run' : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
