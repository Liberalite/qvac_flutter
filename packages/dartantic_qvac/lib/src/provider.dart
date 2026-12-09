import 'package:dartantic_interface/dartantic_interface.dart';
import 'package:qvac/qvac.dart' as q;

import 'chat_model.dart';
import 'embeddings_model.dart';
import 'session.dart';

/// Chat options for a QVAC model.
class QvacChatOptions extends ChatModelOptions {
  const QvacChatOptions({this.maxTokens, this.contextSize, this.generationParams = const {}});

  /// The most tokens one reply may have (the worker's `predict`).
  final int? maxTokens;

  /// The model's context window in tokens (`ctxSize`), applied when the model
  /// loads. QVAC's default is small; tool calling with several tools wants
  /// 4096 or more.
  final int? contextSize;

  /// Any other of the worker's generation parameters (`topP`, `topK`, `seed`,
  /// `toolChoice`, ...), sent as they are.
  final Map<String, Object?> generationParams;
}

/// A dartantic_ai provider that runs chat, tool calls and embeddings in QVAC
/// on this device. Register it once, then name it in the model string:
///
/// ```dart
/// Agent.providerFactories['qvac'] = QvacProvider.new;
/// final agent = Agent('qvac:QWEN3_1_7B_INST_Q4'); // was Agent('openai:gpt-4o')
/// ```
///
/// Model names are QVAC registry names (`QvacModels`); a registry model
/// downloads on first use, after the worker says it fits in memory. For a
/// local model file, use `Agent.forProvider(QvacProvider(), chatModelName:
/// '/path/model.gguf')`: a model string cannot carry a path.
class QvacProvider extends Provider<QvacChatOptions, EmbeddingsModelOptions, MediaGenerationModelOptions> {
  /// Every instance shares [session], by default [QvacSession.shared]: one
  /// worker on this computer for the whole process.
  QvacProvider({
    QvacSession? session,
    super.name = 'qvac',
    super.displayName = 'QVAC (on device)',
    super.defaultModelNames = const {
      ModelKind.chat: 'QWEN3_600M_INST_Q4',
      ModelKind.embeddings: 'EMBEDDINGGEMMA_300M_Q4_0',
    },
  }) : session = session ?? QvacSession.shared;

  /// The worker and loaded models this provider's models use.
  final QvacSession session;

  /// The registry's chat and embeddings models, from the catalog this
  /// package was built with. Nothing is downloaded.
  @override
  Stream<ModelInfo> listModels() async* {
    for (final m in q.QvacModels.byName.values) {
      if (m.deprecated) continue;
      final kind = switch (m.engine) {
        q.ModelType.llm => ModelKind.chat,
        q.ModelType.embeddings => ModelKind.embeddings,
        _ => null,
      };
      if (kind == null) continue;
      yield ModelInfo(
        name: m.name,
        providerName: name,
        kinds: {kind},
        displayName: m.name,
        description:
            '${m.addon}, ${(m.expectedSize / 1e6).toStringAsFixed(0)} MB${m.params.isEmpty ? '' : ', ${m.params}'}',
        extra: {'src': m.src, 'expectedSize': m.expectedSize, 'quantization': m.quantization},
      );
    }
  }

  @override
  ChatModel<QvacChatOptions> createChatModel({
    String? name,
    List<Tool>? tools,
    double? temperature,
    bool enableThinking = false,
    QvacChatOptions? options,
  }) => QvacChatModel(
    name: name ?? defaultModelNames[ModelKind.chat]!,
    session: session,
    tools: tools,
    temperature: temperature,
    enableThinking: enableThinking,
    defaultOptions: options,
  );

  @override
  EmbeddingsModel<EmbeddingsModelOptions> createEmbeddingsModel({String? name, EmbeddingsModelOptions? options}) =>
      QvacEmbeddingsModel(
        name: name ?? defaultModelNames[ModelKind.embeddings]!,
        session: session,
        defaultOptions: options,
      );

  /// QVAC generates images too, but not through dartantic yet: use
  /// `QvacClient.diffusion` from package `qvac`.
  @override
  MediaGenerationModel<MediaGenerationModelOptions> createMediaModel({
    String? name,
    List<Tool>? tools,
    MediaGenerationModelOptions? options,
  }) => throw UnsupportedError(
    'QVAC image generation is not available through dartantic yet. Use QvacClient.diffusion from package qvac.',
  );
}
