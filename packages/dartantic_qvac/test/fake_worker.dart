import 'dart:async';

import 'package:qvac/qvac.dart';

/// Stands in for the QVAC worker: answers each call by its `type`, plays a
/// scripted completion stream per request, and records every payload.
class FakeWorker implements QvacTransport {
  FakeWorker({this.fit = 'fits', List<List<Map<String, Object?>>>? completions}) : completions = completions ?? [];

  final String fit;
  final List<List<Map<String, Object?>>> completions;
  final List<Map<String, Object?>> sent = [];

  Iterable<Map<String, Object?>> ofType(String type) => sent.where((p) => p['type'] == type);

  @override
  Future<Map<String, Object?>> call(Map<String, Object?> payload) async {
    sent.add(payload);
    return switch (payload['type']) {
      'assessModelFit' => {'type': 'assessModelFit', 'verdict': fit},
      'loadModel' => {'type': 'loadModel', 'success': true, 'modelId': 'model-${ofType('loadModel').length}'},
      'embed' || 'embedBatch' => {
        'type': payload['type'],
        'success': true,
        'embedding': [
          for (final _ in (payload['inputs'] as List?) ?? const [null]) [0.1, 0.2, 0.3],
        ],
      },
      _ => {'type': payload['type'], 'success': true},
    };
  }

  @override
  Stream<Map<String, Object?>> callStream(Map<String, Object?> payload) async* {
    sent.add(payload);
    final script = completions.isEmpty ? const <Map<String, Object?>>[] : completions.removeAt(0);
    yield {'type': 'completionStream', 'events': script};
  }

  @override
  Stream<Map<String, Object?>> callDuplex(Map<String, Object?> payload, Stream<List<int>> upstream) =>
      throw UnimplementedError();

  @override
  Future<void> close() async {}
}

Map<String, Object?> text(String t) => {'type': 'contentDelta', 'text': t};
Map<String, Object?> done([String reason = 'eos']) => {'type': 'completionDone', 'stopReason': reason};
Map<String, Object?> stats(int prompt, int generated) => {
  'type': 'completionStats',
  'stats': {'promptTokens': prompt, 'generatedTokens': generated, 'tokensPerSecond': 100},
};
Map<String, Object?> toolCall(String id, String name, Map<String, Object?> arguments) => {
  'type': 'toolCall',
  'call': {'id': id, 'name': name, 'arguments': arguments},
};
