import 'dart:async';
import 'dart:math';

import 'errors.dart';
import 'generated/api.g.dart';
import 'model_catalog.dart';
import 'models.dart';
import 'transport.dart';

/// A typed client for the QVAC worker contract (SDK 0.26.0).
///
/// It covers the calls an app needs first (load, complete, embed, unload,
/// heartbeat) and exposes [call] / [callStream] for every other method in
/// `contract/0.26.0/manifest.json`, until the typed surface is generated from
/// that contract (see docs/ROADMAP.md).
class QvacClient {
  QvacClient(this.transport);

  final QvacTransport transport;

  /// Typed calls for all 54 methods of the contract, generated from it.
  late final QvacApi api = QvacApi(transport);

  /// Round-trips the worker; returns the number it echoes.
  Future<num> heartbeat() async {
    final reply = await transport.call({'type': 'heartbeat'});
    return reply['number'] as num? ?? 0;
  }

  /// Loads a model and returns the id later calls name it by.
  ///
  /// [modelSrc] is a local file path, an HTTP(S) URL, or a `registry://`
  /// source. [modelType] is the canonical engine, such as
  /// [ModelType.llm] for a GGUF chat model.
  Future<String> loadModel({
    required String modelSrc,
    required String modelType,
    Map<String, Object?>? modelConfig,
    String? modelName,
    void Function(ModelProgress progress)? onProgress,
  }) async {
    final request = {
      'type': 'loadModel',
      'modelSrc': modelSrc,
      'modelType': modelType,
      'requestId': newRequestId(),
      'modelName': ?modelName,
      'modelConfig': ?modelConfig,
    };
    if (onProgress == null) return _modelIdOf(await transport.call(request));

    // With progress, download frames come first and the reply is the last frame.
    Map<String, Object?>? reply;
    await for (final frame in transport.callStream({...request, 'withProgress': true})) {
      if (frame['type'] == 'modelProgress') {
        onProgress(ModelProgress.fromJson(frame));
      } else if (frame['type'] == 'loadModel') {
        reply = frame;
      }
    }
    if (reply == null) throw const QvacException('Model load ended without a reply', code: 'MODEL_LOAD_FAILED');
    return _modelIdOf(reply);
  }

  /// Loads a model from the QVAC registry, such as `QvacModels.QWEN3_600M_INST_Q4`,
  /// downloading and checking it first when it is not cached.
  Future<String> loadRegistryModel(
    QvacModel model, {
    Map<String, Object?>? modelConfig,
    void Function(ModelProgress progress)? onProgress,
  }) => loadModel(modelSrc: model.src, modelType: model.engine, modelConfig: modelConfig, onProgress: onProgress);

  /// Whether [models] fit in this machine's memory together, before anything
  /// is downloaded or loaded.
  Future<ModelFit> assessModelFit(List<QvacModel> models) async {
    final reply = await transport.call({
      'type': 'assessModelFit',
      'models': [
        for (final m in models) {'modelSrc': m.toDescriptor(), 'modelType': m.engine},
      ],
    });
    return ModelFit(reply);
  }

  String _modelIdOf(Map<String, Object?> reply) {
    final modelId = reply['modelId'];
    if (reply['success'] != true || modelId is! String) {
      throw QvacException(
        'Model failed to load: ${reply['error'] ?? 'no reason given'}',
        code: 'MODEL_LOAD_FAILED',
        details: reply,
      );
    }
    return modelId;
  }

  /// Streams a chat completion's events: text deltas, tool calls, stats and
  /// the final done event. Cancelling the subscription stops generation.
  Stream<CompletionEvent> completion({
    required String modelId,
    required List<ChatMessage> history,
    Map<String, Object?>? generationParams,
    List<Map<String, Object?>>? tools,
  }) async* {
    final frames = transport.callStream({
      'type': 'completionStream',
      'modelId': modelId,
      'history': [for (final m in history) m.toJson()],
      'stream': true,
      'requestId': newRequestId(),
      'generationParams': ?generationParams,
      'tools': ?tools,
    });
    await for (final frame in frames) {
      final events = frame['events'];
      if (events is List) {
        for (final e in events) {
          if (e is Map<String, Object?>) yield CompletionEvent.fromJson(e);
        }
      }
    }
  }

  /// Convenience: the whole reply text of a completion.
  Future<String> complete({required String modelId, required List<ChatMessage> history}) async {
    final text = StringBuffer();
    await for (final event in completion(modelId: modelId, history: history)) {
      if (event.type == CompletionEventType.contentDelta) text.write(event.text);
    }
    return text.toString();
  }

  /// One embedding vector per input string.
  Future<List<List<double>>> embed({required String modelId, required List<String> texts}) async {
    final reply = await transport.call({'type': 'embed', 'modelId': modelId, 'text': texts});
    final raw = reply['embedding'];
    if (reply['success'] == false || raw is! List) {
      throw QvacException('Embedding failed', code: 'EMBED_FAILED', details: reply);
    }
    List<double> vector(Object? v) => [for (final x in v as List) (x as num).toDouble()];
    if (raw.isNotEmpty && raw.first is List) return [for (final v in raw) vector(v)];
    return [vector(raw)];
  }

  /// Live transcription: [audio] is raw PCM in the format the model was
  /// loaded with (`modelConfig.audioFormat`, such as `f32le` at 16 kHz mono).
  /// Yields each piece of recognised text; ends when the worker is done.
  Stream<String> transcribeStream({required String modelId, required Stream<List<int>> audio, String? prompt}) async* {
    await for (final frame in api.transcribeStream(modelId: modelId, prompt: prompt, upstream: audio)) {
      final error = frame['error'];
      if (error != null) {
        throw QvacException('Transcription failed: $error', code: 'TRANSCRIPTION_FAILED', details: frame);
      }
      if (frame['done'] == true) return;
      final text = frame['text'];
      if (text is String && text.trim().isNotEmpty) yield text;
    }
  }

  Future<void> unloadModel(String modelId) async {
    await transport.call({'type': 'unloadModel', 'modelId': modelId});
  }

  /// Any request-reply method of the contract, by its raw JSON payload.
  Future<Map<String, Object?>> call(Map<String, Object?> payload) => transport.call(payload);

  /// Any server-stream method of the contract, by its raw JSON payload.
  Stream<Map<String, Object?>> callStream(Map<String, Object?> payload) => transport.callStream(payload);

  Future<void> close() => transport.close();
}

final Random _random = Random.secure();

/// A random UUIDv4, the request id format the other QVAC clients send.
String newRequestId() {
  final b = List<int>.generate(16, (_) => _random.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  String hex(int from, int to) => [for (var i = from; i < to; i++) b[i].toRadixString(16).padLeft(2, '0')].join();
  return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
}
