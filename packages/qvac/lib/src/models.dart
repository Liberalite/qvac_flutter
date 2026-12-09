import 'dart:typed_data';

/// Canonical model types (engines) of the worker contract, from
/// `contract/0.26.0/schema.json` `constants.ModelType`.
abstract final class ModelType {
  /// GGUF chat and completion models (llama.cpp).
  static const String llm = 'llamacpp-completion';

  /// GGUF embedding models (llama.cpp).
  static const String embeddings = 'llamacpp-embedding';

  /// Whisper speech-to-text.
  static const String whisper = 'whispercpp-transcription';

  /// Parakeet speech-to-text.
  static const String parakeet = 'parakeet-transcription';

  /// Text-to-speech.
  static const String tts = 'tts-ggml';

  /// Optical character recognition.
  static const String ocr = 'ggml-ocr';

  /// Image and video diffusion.
  static const String diffusion = 'sdcpp-generation';
}

/// One chat message, as the worker's `history` entries. An `assistant` turn
/// may carry the [toolCalls] it made; a `tool` turn answers one of them.
class ChatMessage {
  const ChatMessage(this.role, this.content, {this.toolCalls = const [], this.toolCallId, this.toolName});
  const ChatMessage.system(String content) : this('system', content);
  const ChatMessage.user(String content) : this('user', content);
  const ChatMessage.assistant(String content, {List<Map<String, Object?>> toolCalls = const []})
    : this('assistant', content, toolCalls: toolCalls);

  /// The result of the call [toolCallId], as the text the model reads.
  const ChatMessage.tool(String content, {required String toolCallId, String? toolName})
    : this('tool', content, toolCallId: toolCallId, toolName: toolName);

  /// `system`, `user`, `assistant` or `tool`.
  final String role;
  final String content;

  /// On an `assistant` turn: each `{id, name, arguments}` call it made, as
  /// `CompletionFinal.toolCalls` reports them.
  final List<Map<String, Object?>> toolCalls;

  /// On a `tool` turn: the id of the call this result answers.
  final String? toolCallId;

  /// On a `tool` turn: the name of the tool that produced the result.
  final String? toolName;

  Map<String, Object?> toJson() => {
    'role': role,
    'content': content,
    if (toolCalls.isNotEmpty) 'toolCalls': toolCalls,
    'toolCallId': ?toolCallId,
    'toolName': ?toolName,
  };
}

enum CompletionEventType {
  contentDelta,
  rawDelta,
  thinkingDelta,
  toolCall,
  toolError,
  completionStats,
  completionDone,
  unknown,
}

/// One event of a completion stream. [raw] keeps every field the worker sent.
class CompletionEvent {
  const CompletionEvent(this.type, this.raw);

  factory CompletionEvent.fromJson(Map<String, Object?> json) {
    final name = json['type'];
    final type = CompletionEventType.values.firstWhere(
      (t) => t.name == name,
      orElse: () => CompletionEventType.unknown,
    );
    return CompletionEvent(type, json);
  }

  final CompletionEventType type;
  final Map<String, Object?> raw;

  /// The text of a content, raw or thinking delta; empty otherwise.
  String get text => raw['text'] as String? ?? '';

  /// The tool call of a `toolCall` event: `{id, name, arguments}`.
  Map<String, Object?>? get toolCall => raw['call'] as Map<String, Object?>?;

  /// The stats of a `completionStats` event (`tokensPerSecond`,
  /// `timeToFirstToken`, `promptTokens`, `generatedTokens`, ...).
  Map<String, Object?>? get stats => raw['stats'] as Map<String, Object?>?;

  /// Why generation stopped, on `completionDone`.
  String? get stopReason => raw['stopReason'] as String?;

  @override
  String toString() => 'CompletionEvent(${type.name}, $raw)';
}

/// Download progress of a model load (`modelProgress` frames).
class ModelProgress {
  const ModelProgress({required this.downloaded, required this.total, required this.percentage, this.raw = const {}});

  factory ModelProgress.fromJson(Map<String, Object?> json) => ModelProgress(
    downloaded: (json['downloaded'] as num?) ?? 0,
    total: (json['total'] as num?) ?? 0,
    percentage: (json['percentage'] as num?)?.toDouble() ?? 0,
    raw: json,
  );

  final num downloaded;
  final num total;
  final double percentage;

  /// Every field the worker sent, including `shardInfo` for sharded models.
  final Map<String, Object?> raw;

  @override
  String toString() => 'ModelProgress(${percentage.toStringAsFixed(1)}%, $downloaded of $total bytes)';
}

/// One piece of speech from `QvacClient.textToSpeechStream`: signed 16-bit
/// mono PCM at [sampleRate].
class SpeechChunk {
  const SpeechChunk({required this.samples, this.sampleRate, this.sentence, this.chunkIndex, this.isLast});

  /// Signed 16-bit mono samples.
  final Int16List samples;

  /// Samples per second, as the engine reported it on this frame or an
  /// earlier one; null only when the engine reported no rate at all.
  final int? sampleRate;

  /// The sentence this audio speaks, when the engine says.
  final String? sentence;
  final int? chunkIndex;

  /// True on the last chunk of a run whose length was known up front.
  final bool? isLast;

  /// [samples] as little-endian bytes (`s16le`), the format a WAV file or
  /// `transcribeStream` with `audioFormat: 's16le'` takes.
  Uint8List get bytes {
    final out = ByteData(samples.length * 2);
    for (var i = 0; i < samples.length; i++) {
      out.setInt16(i * 2, samples[i], Endian.little);
    }
    return out.buffer.asUint8List();
  }

  @override
  String toString() => 'SpeechChunk(${samples.length} samples at ${sampleRate ?? '?'} Hz)';
}

/// The worker's answer to `assessModelFit`.
class ModelFit {
  const ModelFit(this.raw);
  final Map<String, Object?> raw;

  /// `fits`, `does-not-fit` or `unknown`.
  String get verdict => raw['verdict'] as String? ?? 'unknown';
  bool get fits => verdict == 'fits';
}
