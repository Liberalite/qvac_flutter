import 'dart:async';

import 'package:qvac/qvac.dart';

/// One way to run chat through QVAC. Both implementations expose the same
/// stream, so an app's UI does not care which one it holds.
abstract interface class QvacChatBackend {
  /// Shown to the user: where the model runs.
  String get description;

  /// True when inference happens on this device.
  bool get onDevice;

  /// Prepares [source]: a local model file for the on-device worker, or a
  /// model alias from the server's `qvac.config.json`.
  Future<void> loadModel(String source);

  /// Streams the assistant's reply to [history]. Cancelling the subscription
  /// stops generation.
  Stream<ChatChunk> chat(List<ChatMessage> history);

  Future<void> close();
}

/// A piece of a streamed reply: text, or the final [stats].
class ChatChunk {
  const ChatChunk.text(this.text) : stats = null;
  const ChatChunk.done(this.stats) : text = '';

  final String text;
  final ChatStats? stats;
}

/// Numbers about one reply. [measuredBy] says who produced them: the worker's
/// own counters, or this client's clock (server mode).
class ChatStats {
  const ChatStats({this.tokens, this.tokensPerSecond, this.firstTokenMs, required this.measuredBy});

  final int? tokens;
  final double? tokensPerSecond;
  final double? firstTokenMs;
  final String measuredBy;
}

/// Chat through a `qvac serve --openai` server: works on every platform,
/// including the web, Android and iOS, with the model on the server's machine.
class ServerChatBackend implements QvacChatBackend {
  ServerChatBackend(Uri baseUrl, {String? apiKey})
    : client = QvacServerClient(baseUrl, apiKey: apiKey),
      _closeClient = true;

  /// Chat through an existing [client]; [closeClient] says whether [close]
  /// also closes it.
  ServerChatBackend.client(this.client, {bool closeClient = true}) : _closeClient = closeClient;

  final QvacServerClient client;
  final bool _closeClient;
  String? _model;

  @override
  String get description => 'QVAC server at ${client.baseUrl.origin}';

  @override
  bool get onDevice => false;

  @override
  Future<void> loadModel(String source) async {
    final aliases = await client.models();
    if (!aliases.contains(source)) {
      throw QvacException('The server has no model "$source". It offers: ${aliases.join(', ')}', code: 'UNKNOWN_MODEL');
    }
    _model = source;
  }

  @override
  Stream<ChatChunk> chat(List<ChatMessage> history) async* {
    final model = _model;
    if (model == null) throw const QvacException('Load a model first', code: 'NO_MODEL');
    final clock = Stopwatch()..start();
    double? firstToken;
    int? tokens;
    await for (final delta in client.chatStream(model: model, messages: history)) {
      if (delta.text.isNotEmpty) {
        firstToken ??= clock.elapsedMicroseconds / 1000;
        yield ChatChunk.text(delta.text);
      }
      final usage = delta.usage?['completion_tokens'];
      if (usage is int) tokens = usage;
    }
    final seconds = clock.elapsedMicroseconds / 1e6;
    yield ChatChunk.done(
      ChatStats(
        tokens: tokens,
        tokensPerSecond: tokens == null || seconds == 0 ? null : tokens / seconds,
        firstTokenMs: firstToken,
        measuredBy: 'this app, end to end over HTTP',
      ),
    );
  }

  @override
  Future<void> close() async {
    if (_closeClient) client.close();
  }
}

/// Chat through any [QvacClient] (the on-device worker on desktop).
class ClientChatBackend implements QvacChatBackend {
  /// [closeClient] says whether [close] also closes [client] (and so stops
  /// the worker it talks to).
  ClientChatBackend(this.client, {required this.description, this.closeClient = true});

  final QvacClient client;
  final bool closeClient;
  String? _modelId;

  @override
  final String description;

  @override
  bool get onDevice => true;

  @override
  Future<void> loadModel(String source) async {
    final previous = _modelId;
    _modelId = await client.loadModel(modelSrc: source, modelType: ModelType.llm, modelConfig: {'ctxSize': 4096});
    if (previous != null) unawaited(client.unloadModel(previous).catchError((Object _) {}));
  }

  @override
  Stream<ChatChunk> chat(List<ChatMessage> history) async* {
    final modelId = _modelId;
    if (modelId == null) throw const QvacException('Load a model first', code: 'NO_MODEL');
    await for (final event in client.completion(modelId: modelId, history: history)) {
      switch (event.type) {
        case CompletionEventType.contentDelta:
          yield ChatChunk.text(event.text);
        case CompletionEventType.completionStats:
          final s = event.stats ?? const {};
          yield ChatChunk.done(
            ChatStats(
              tokens: (s['generatedTokens'] as num?)?.toInt(),
              tokensPerSecond: (s['tokensPerSecond'] as num?)?.toDouble(),
              firstTokenMs: (s['timeToFirstToken'] as num?)?.toDouble(),
              measuredBy: 'the QVAC worker',
            ),
          );
        default:
          break;
      }
    }
  }

  @override
  Future<void> close() async {
    if (closeClient) await client.close();
  }
}
