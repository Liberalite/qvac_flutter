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

/// One chat message, as the worker's `history` entries.
class ChatMessage {
  const ChatMessage(this.role, this.content);
  const ChatMessage.system(String content) : this('system', content);
  const ChatMessage.user(String content) : this('user', content);
  const ChatMessage.assistant(String content) : this('assistant', content);

  final String role;
  final String content;

  Map<String, Object?> toJson() => {'role': role, 'content': content};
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
