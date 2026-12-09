import 'dart:convert';

import 'package:dartantic_interface/dartantic_interface.dart';
import 'package:qvac/qvac.dart' as q;

import 'provider.dart';
import 'session.dart';

/// A QVAC chat model on this device: streamed text, thinking, tool calls and
/// typed output (JSON Schema), with the worker's token counts as usage.
class QvacChatModel extends ChatModel<QvacChatOptions> {
  QvacChatModel({
    required super.name,
    required this.session,
    super.tools,
    super.temperature,
    this.enableThinking = false,
    QvacChatOptions? defaultOptions,
  }) : super(defaultOptions: defaultOptions ?? const QvacChatOptions());

  /// The worker and loaded models this model uses.
  final QvacSession session;

  /// Stream the model's thinking (`ChatResult.thinking`), for models that think.
  final bool enableThinking;

  @override
  Stream<ChatResult<ChatMessage>> sendStream(
    List<ChatMessage> messages, {
    QvacChatOptions? options,
    Schema? outputSchema,
  }) async* {
    final toolList = tools ?? const <Tool>[];
    if (outputSchema != null && toolList.isNotEmpty) {
      throw ArgumentError(
        'QVAC cannot use tools and typed output in the same request. Use tools without an output schema, '
        'or an output schema without tools.',
      );
    }
    final contextSize = options?.contextSize ?? defaultOptions.contextSize;
    final maxTokens = options?.maxTokens ?? defaultOptions.maxTokens;
    final client = await session.client;
    final modelId = await session.load(
      name,
      q.ModelType.llm,
      // QVAC calls tools only through a model loaded with `tools: true` (its
      // chat template); one load serves requests with and without tools.
      modelConfig: {'tools': true, 'ctxSize': ?contextSize},
    );

    final run = client.completion(
      modelId: modelId,
      history: qvacHistory(messages),
      tools: toolList.isEmpty ? null : [for (final t in toolList) qvacTool(t)],
      generationParams: {
        ...defaultOptions.generationParams,
        ...?options?.generationParams,
        'temperature': ?temperature,
        'predict': ?maxTokens,
      },
      captureThinking: enableThinking ? true : null,
      responseFormat: outputSchema == null
          ? null
          : {
              'type': 'json_schema',
              'jsonSchema': {'name': 'output', 'schema': outputSchema.value},
            },
    );

    var calls = 0;
    LanguageModelUsage? usage;
    await for (final event in run) {
      switch (event.type) {
        case q.CompletionEventType.contentDelta:
          if (event.text.isEmpty) continue;
          yield ChatResult<ChatMessage>(output: _modelMessage([TextPart(event.text)]));
        case q.CompletionEventType.thinkingDelta:
          if (event.text.isEmpty) continue;
          yield ChatResult<ChatMessage>(output: _modelMessage(const []), thinking: event.text);
        case q.CompletionEventType.toolCall:
          final call = event.toolCall;
          if (call == null) continue;
          final id = call['id'];
          yield ChatResult<ChatMessage>(
            output: _modelMessage([
              ToolPart.call(
                callId: id is String && id.isNotEmpty ? id : 'qvac_call_${calls++}',
                toolName: '${call['name']}',
                arguments: _arguments(call['arguments']),
              ),
            ]),
            finishReason: FinishReason.toolCalls,
          );
        case q.CompletionEventType.completionStats:
          final stats = event.stats ?? const {};
          final prompt = (stats['promptTokens'] as num?)?.toInt();
          final generated = (stats['generatedTokens'] as num?)?.toInt();
          usage = LanguageModelUsage(
            promptTokens: prompt,
            responseTokens: generated,
            totalTokens: prompt != null && generated != null ? prompt + generated : prompt ?? generated,
          );
        case q.CompletionEventType.completionDone:
          yield ChatResult<ChatMessage>(
            output: _modelMessage(const []),
            finishReason: switch (event.stopReason) {
              'length' => FinishReason.length,
              _ => FinishReason.stop,
            },
            usage: usage,
            metadata: {'model': name, 'stopReason': ?event.stopReason},
          );
        case q.CompletionEventType.rawDelta:
        case q.CompletionEventType.toolError:
        case q.CompletionEventType.unknown:
          break;
      }
    }
  }

  /// The worker and the loaded model stay up for the next request; stop them
  /// with [QvacSession.close].
  @override
  void dispose() {}
}

ChatMessage _modelMessage(List<Part> parts) => ChatMessage(role: ChatMessageRole.model, parts: parts);

Map<String, Object?> _arguments(Object? raw) => switch (raw) {
  final Map<String, Object?> map => map,
  final Map<Object?, Object?> map => {for (final e in map.entries) '${e.key}': e.value},
  final String text when text.trim().isNotEmpty => switch (jsonDecode(text)) {
    final Map<String, Object?> map => map,
    _ => const {},
  },
  _ => const {},
};

/// [messages] as the worker's chat history: text turns, the calls a model
/// turn made, and each tool result as a `tool` turn that names its call.
List<q.ChatMessage> qvacHistory(List<ChatMessage> messages) => [
  for (final m in messages)
    ...switch (m.role) {
      ChatMessageRole.system => [q.ChatMessage.system(_text(m))],
      ChatMessageRole.user when m.parts.toolResults.isNotEmpty => [
        for (final r in m.parts.toolResults)
          q.ChatMessage.tool(_resultText(r.result), toolCallId: r.callId, toolName: r.toolName),
      ],
      ChatMessageRole.user => [q.ChatMessage.user(_text(m))],
      ChatMessageRole.model => [
        q.ChatMessage.assistant(
          m.parts.text,
          toolCalls: [
            for (final c in m.parts.toolCalls)
              {'id': c.callId, 'name': c.toolName, 'arguments': c.arguments ?? const {}},
          ],
        ),
      ],
    },
];

/// [tool] as the worker's `tools` entry: a function with a JSON Schema object
/// for its parameters.
Map<String, Object?> qvacTool(Tool tool) {
  final schema = tool.inputSchema.value;
  return {
    'type': 'function',
    'name': tool.name,
    'description': tool.description,
    'parameters': {...schema, 'type': 'object', 'properties': schema['properties'] ?? const <String, Object?>{}},
  };
}

String _text(ChatMessage m) {
  final unsupported = m.parts.where((p) => p is! TextPart && p is! ThinkingPart && p is! ToolPart);
  if (unsupported.isNotEmpty) {
    throw ArgumentError(
      'This QVAC provider sends text only: a message here carries ${unsupported.first.runtimeType}. '
      'Send images to QVAC with QvacClient from package qvac.',
    );
  }
  return m.parts.text;
}

String _resultText(Object? result) => switch (result) {
  null => '',
  final String s => s,
  _ => _json(result),
};

String _json(Object value) {
  try {
    return jsonEncode(value);
  } on Object {
    return value.toString();
  }
}
