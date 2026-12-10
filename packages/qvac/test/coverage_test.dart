// Keeps coverage of the worker contract at 100%: every method in
// contract/<version>/manifest.json has a typed function here that sends it,
// and a row in docs/COVERAGE.md naming that function. When QVAC adds a
// method, this fails until the method has both.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:qvac/qvac.dart';
import 'package:test/test.dart';

import 'scripted_transport.dart';

typedef _Call = Future<Object?> Function(QvacClient c);

const _m = 'm1';
const _hi = [ChatMessage.user('hi')];

/// Each contract method: the function that sends it, and a call of it.
final Map<String, (String, _Call)> calls = {
  'assessModelFit': ('assessModelFit', (c) => c.assessModelFit([QvacModels.WHISPER_TINY])),
  'audioEditStream': (
    'audioEdit',
    (c) => c.audioEdit(modelId: _m, sourceAudio: const QvacMedia.file('/a.wav'), operations: const []).result,
  ),
  'audioGenStream': ('audioGen', (c) => c.audioGen(modelId: _m, caption: 'calm piano').result),
  'audioUnderstand': (
    'audioUnderstand',
    (c) => c.audioUnderstand(modelId: _m, sourceAudio: const QvacMedia.file('/a.wav')).result,
  ),
  'batchCompletionStream': (
    'batchCompletion',
    (c) => c
        .batchCompletion(
          modelId: _m,
          prompts: const [BatchPrompt(history: _hi)],
        )
        .result,
  ),
  'bciTranscribe': ('bciTranscribe', (c) => c.bciTranscribe(modelId: _m, neuralData: const QvacMedia.file('/n'))),
  'bciTranscribeStream': (
    'bciTranscribeStream',
    (c) => c.bciTranscribeStream(modelId: _m, neuralData: const Stream.empty()).toList(),
  ),
  'calcTokens': ('calcTokens', (c) => c.calcTokens(modelId: _m, text: 'hi')),
  'cancel': ('cancel', (c) => c.cancel(requestId: 'r1')),
  'classify': ('classify', (c) => c.classify(modelId: _m, image: const [1])),
  'cleanupStorage': ('cleanupStorage', (c) => c.cleanupStorage()),
  'closeSession': ('QvacSession.close', (c) => c.openSession().close()),
  'completionOrchestrate': (
    'completionOrchestrate',
    (c) => c.completionOrchestrate(modelId: _m, history: _hi, tools: const [], toolHandlers: const {}).result,
  ),
  'completionStream': ('completion', (c) => c.completion(modelId: _m, history: _hi).result),
  'decide': (
    'decide',
    (c) => c.decide(
      modelId: _m,
      questions: {
        'q': DecisionQuestion.score(instructions: 'How good?', criteria: const ['bad', 'good']),
      },
      state: 'x',
    ),
  ),
  'deleteCache': ('deleteCache', (c) => c.deleteCache(auto: true)),
  'diffusionStream': ('diffusion', (c) => c.diffusion(modelId: _m, prompt: 'a fox').result),
  'discoverRpcServers': ('discoverRpcServers', (c) => c.discoverRpcServers(topic: 't')),
  'downloadAsset': ('downloadAsset', (c) => c.downloadAsset(assetSrc: QvacModels.VAD_SILERO_5_1_2.src)),
  'embed': ('embed', (c) => c.embed(modelId: _m, text: 'hi')),
  'embedBatch': ('embedBatch', (c) => c.embedBatch(modelId: _m, inputs: const ['hi'])),
  'estimateDisparity': (
    'estimateDisparity',
    (c) => c.estimateDisparity(modelId: _m, left: const [1], right: const [2]),
  ),
  'finetune': (
    'finetune',
    (c) => c
        .finetune(
          modelId: _m,
          operation: 'getState',
          options: const FinetuneOptions(
            trainDatasetDir: '/d',
            outputParametersDir: '/o',
            validation: FinetuneValidation.none(),
          ),
        )
        .result,
  ),
  'getLoadedModelInfo': ('getLoadedModelInfo', (c) => c.getLoadedModelInfo(modelId: _m)),
  'getModelInfo': ('getModelInfo', (c) => c.getModelInfo(name: 'WHISPER_TINY')),
  'getRuntimeCapabilities': ('getRuntimeCapabilities', (c) => c.getRuntimeCapabilities()),
  'getSystemResources': ('getSystemResources', (c) => c.getSystemResources()),
  'heartbeat': ('heartbeat', (c) => c.heartbeat()),
  'loadModel': ('loadModel', (c) => c.loadModel(modelSrc: '/m.gguf', modelType: ModelType.llm)),
  'loggingStream': ('loggingStream', (c) => c.loggingStream(id: sdkAllLogId).toList()),
  'modelRegistryGetModel': ('modelRegistryGetModel', (c) => c.modelRegistryGetModel('p', 's3')),
  'modelRegistryList': ('modelRegistryList', (c) => c.modelRegistryList()),
  'modelRegistrySearch': ('modelRegistrySearch', (c) => c.modelRegistrySearch(filter: 'tiny')),
  'ocrStream': ('ocr', (c) => c.ocr(modelId: _m, image: const QvacMedia.file('/i.png')).result),
  'openSession': ('openSession', (c) => c.openSession().opened),
  'pluginInvoke': ('invokePlugin', (c) => c.invokePlugin<Object?>(modelId: _m, handler: 'h')),
  'pluginInvokeStream': (
    'invokePluginStream',
    (c) => c.invokePluginStream<Object?>(modelId: _m, handler: 'h').toList(),
  ),
  'rerank': ('rerank', (c) => c.rerank(modelId: _m, query: 'q', documents: const ['d'])),
  'resume': ('resume', (c) => c.resume()),
  'startRpcServer': ('startRpcServer', (c) => c.startRpcServer()),
  'state': ('state', (c) => c.state()),
  'stopRpcServer': ('stopRpcServer', (c) => c.stopRpcServer(serverId: 's1')),
  'suspend': ('suspend', (c) => c.suspend()),
  'textToSpeech': ('textToSpeech', (c) => c.textToSpeech(modelId: _m, text: 'hi').result),
  'textToSpeechStream': (
    'textToSpeechStream',
    (c) => c.textToSpeechStream(modelId: _m, text: Stream.value('hi')).toList(),
  ),
  'transcribe': ('transcribe', (c) => c.transcribe(modelId: _m, audioChunk: const QvacMedia.file('/a.wav'))),
  'transcribeStream': (
    'transcribeStream',
    (c) => c.transcribeStream(modelId: _m, audio: const Stream.empty()).toList(),
  ),
  'translate': ('translate', (c) => c.translate(modelId: _m, modelType: 'nmt', text: 'hi').result),
  'unloadModel': ('unloadModel', (c) => c.unloadModel(_m)),
  'upscaleStream': ('upscale', (c) => c.upscale(modelId: _m, image: const [1]).result),
  'vectorIndex': ('createVectorIndex', (c) => c.createVectorIndex(dim: 8)),
  'videoStream': ('video', (c) => c.video(modelId: _m, prompt: 'waves').result),
  'worldSceneStream': ('worldCreateScene', (c) => c.worldCreateScene(modelId: _m, prompt: 'a path', image: const [1])),
  'worldStepStream': ('worldStep', (c) => c.worldStep(modelId: _m).result),
};

/// A worker that answers anything with the bare minimum: enough for each
/// call to send its request, not to fold a real reply.
ScriptedTransport _anything() => ScriptedTransport(
  reply: (p) => {'type': p['type'], 'success': true, 'sessionId': p['sessionId']},
  frames: (p) => [
    {'type': p['type'], 'done': true},
  ],
  duplex: (p, up) => Stream.value({'type': p['type'], 'done': true}),
);

void main() {
  // The contract this package is generated from (its version, its manifest).
  final manifest =
      jsonDecode(File('../../contract/$qvacContractVersion/manifest.json').readAsStringSync()) as Map<String, Object?>;
  final methods = [
    for (final m in manifest['methods']! as List<Object?>) (m! as Map<String, Object?>)['name']! as String,
  ];

  test('every method of contract $qvacContractVersion has a typed function', () {
    expect(methods, isNotEmpty);
    expect(
      [
        for (final m in methods)
          if (!calls.containsKey(m)) m,
      ],
      isEmpty,
      reason: 'add a typed function to QvacClient, a unit test, and a row in docs/COVERAGE.md',
    );
    expect(
      [
        for (final m in calls.keys)
          if (!methods.contains(m)) m,
      ],
      isEmpty,
      reason: 'the contract has no such method',
    );
  });

  for (final method in methods) {
    final (name, call) = calls[method] ?? ('(none)', (_) async => null);
    test('$method is sent by $name', () async {
      final t = _anything();
      try {
        await call(QvacClient(t)).timeout(const Duration(seconds: 2));
      } on Object {
        // The minimal reply does not fold into a result; only the request matters here.
      }
      expect(t.sent.map((p) => p['type']), contains(method));
    }, skip: calls.containsKey(method) ? false : 'no function yet');
  }

  test('docs/COVERAGE.md has one row per method, naming its function', () {
    final rows = <String, String>{};
    final row = RegExp(r'^\| `(\w+)` \| `([\w.]+)` \|');
    for (final line in File('../../docs/COVERAGE.md').readAsLinesSync()) {
      final m = row.firstMatch(line);
      if (m == null) continue;
      expect(rows.containsKey(m[1]), isFalse, reason: '${m[1]} has two rows');
      rows[m[1]!] = m[2]!;
    }
    for (final method in methods) {
      expect(rows[method], calls[method]?.$1, reason: 'the row for $method');
    }
    expect(rows.length, methods.length);
  });
}
