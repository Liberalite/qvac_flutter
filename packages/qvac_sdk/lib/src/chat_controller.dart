import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:qvac/qvac.dart';

import 'backend.dart';
import 'feature_controller.dart' show plainError;

/// One message in the conversation as the UI shows it.
class ChatTurn {
  ChatTurn(this.role, [this.text = '']);
  final String role;
  String text;
}

/// UI state for a QVAC chat: the conversation, what is running, the last
/// reply's numbers and the last error. Works with either backend.
class QvacChatController extends ChangeNotifier {
  QvacChatController({this.systemPrompt});

  final String? systemPrompt;
  QvacChatBackend? _backend;
  StreamSubscription<ChatChunk>? _reply;

  final List<ChatTurn> turns = [];
  String? modelSource;
  bool busy = false;
  bool generating = false;
  ChatStats? lastStats;
  String? error;

  QvacChatBackend? get backend => _backend;
  bool get ready => _backend != null && modelSource != null && !busy;

  /// Connects with [connect], replacing any earlier backend.
  Future<void> connect(Future<QvacChatBackend> Function() connect) => _run(() async {
    await stop();
    await _backend?.close();
    _backend = null;
    modelSource = null;
    _backend = await connect();
  });

  Future<void> loadModel(String source) => _run(() async {
    final backend = _backend;
    if (backend == null) throw const QvacException('Connect to QVAC first.', code: 'NOT_CONNECTED');
    await backend.loadModel(source);
    modelSource = source;
  });

  /// Sends [text] and streams the reply into [turns].
  Future<void> send(String text) async {
    final backend = _backend;
    if (backend == null || modelSource == null || generating || text.trim().isEmpty) return;
    error = null;
    turns.add(ChatTurn('user', text.trim()));
    final reply = ChatTurn('assistant');
    turns.add(reply);
    generating = true;
    notifyListeners();

    final history = [
      if (systemPrompt != null) ChatMessage.system(systemPrompt!),
      for (final t in turns)
        if (t != reply) ChatMessage(t.role, t.text),
    ];
    final done = Completer<void>();
    _reply = backend
        .chat(history)
        .listen(
          (chunk) {
            if (chunk.stats != null) lastStats = chunk.stats;
            reply.text += chunk.text;
            notifyListeners();
          },
          onError: (Object e) {
            error = plainError(e);
            if (!done.isCompleted) done.complete();
          },
          onDone: () {
            if (!done.isCompleted) done.complete();
          },
        );
    await done.future;
    _reply = null;
    generating = false;
    notifyListeners();
  }

  /// Stops the reply being generated, keeping what has arrived.
  Future<void> stop() async {
    final reply = _reply;
    if (reply == null) return;
    _reply = null;
    await reply.cancel();
    generating = false;
    notifyListeners();
  }

  void clear() {
    turns.clear();
    lastStats = null;
    error = null;
    notifyListeners();
  }

  Future<void> _run(Future<void> Function() action) async {
    busy = true;
    error = null;
    notifyListeners();
    try {
      await action();
    } on Object catch (e) {
      error = plainError(e);
    } finally {
      busy = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    unawaited(_reply?.cancel());
    unawaited(_backend?.close());
    super.dispose();
  }
}
