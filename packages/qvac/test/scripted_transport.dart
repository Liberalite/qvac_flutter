import 'dart:async';

import 'package:qvac/qvac.dart';

/// Answers calls with [reply] and server streams with [frames] (null: a
/// stream that stays quiet until cancelled). Duplex calls stay quiet and
/// record what comes up, unless [duplex] scripts them. Records every payload.
class ScriptedTransport implements QvacTransport {
  ScriptedTransport({this.reply, this.frames, this.duplex});

  Map<String, Object?> Function(Map<String, Object?> payload)? reply;
  List<Map<String, Object?>>? Function(Map<String, Object?> payload)? frames;

  /// A worker for duplex calls: gets the payload and what the client sends
  /// up, returns the frames it answers with.
  Stream<Map<String, Object?>> Function(Map<String, Object?> payload, Stream<List<int>> upstream)? duplex;
  final List<Map<String, Object?>> sent = [];
  final List<List<int>> upstream = [];
  var cancelled = 0;

  @override
  Future<Map<String, Object?>> call(Map<String, Object?> payload) async {
    sent.add(payload);
    return reply!(payload);
  }

  @override
  Stream<Map<String, Object?>> callStream(Map<String, Object?> payload) {
    sent.add(payload);
    final script = frames!(payload);
    late final StreamController<Map<String, Object?>> c;
    c = StreamController<Map<String, Object?>>(
      onListen: () async {
        if (script == null) return; // quiet: the worker is busy and sends nothing
        for (final f in script) {
          await Future<void>.delayed(Duration.zero);
          if (c.isClosed) return;
          c.add(f);
        }
        await c.close();
      },
      onCancel: () => cancelled++,
    );
    return c.stream;
  }

  @override
  Stream<Map<String, Object?>> callDuplex(Map<String, Object?> payload, Stream<List<int>> up) {
    if (duplex case final script?) {
      sent.add(payload);
      return script(payload, up);
    }
    late final StreamSubscription<List<int>> sub;
    final c = StreamController<Map<String, Object?>>(
      onListen: () => sub = up.listen(upstream.add),
      onCancel: () async {
        cancelled++;
        await sub.cancel();
      },
    );
    sent.add(payload);
    return c.stream; // quiet: waits for audio forever
  }

  @override
  Future<void> close() async {}
}
