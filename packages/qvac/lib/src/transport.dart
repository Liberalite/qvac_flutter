import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'errors.dart';
import 'rpc/rpc_client.dart';

/// How a [QvacClient] reaches a QVAC worker. Payloads are the worker
/// contract's JSON requests (`{"type": "loadModel", ...}`); replies are its
/// JSON responses.
abstract interface class QvacTransport {
  /// Request-reply: one response.
  Future<Map<String, Object?>> call(Map<String, Object?> payload);

  /// Server-stream: every response frame until the worker ends the stream.
  Stream<Map<String, Object?>> callStream(Map<String, Object?> payload);

  /// Duplex: sends [payload] as the first chunk, then every chunk of
  /// [upstream] (audio, text deltas), and yields the worker's replies.
  /// Cancelling the reply stream stops both directions.
  Stream<Map<String, Object?>> callDuplex(Map<String, Object?> payload, Stream<List<int>> upstream);

  Future<void> close();
}

/// Carries contract JSON over a `bare-rpc` session (command 0), as the JS,
/// Python and Kotlin clients do. Stream replies are newline-delimited JSON.
class RpcJsonTransport implements QvacTransport {
  RpcJsonTransport(this.rpc, {Future<void> Function()? onClose}) : _onClose = onClose;

  final RpcClient rpc;
  final Future<void> Function()? _onClose;

  @override
  Future<Map<String, Object?>> call(Map<String, Object?> payload) async {
    final reply = await rpc.request(0, utf8.encode(jsonEncode(payload)));
    return _decodeObject(reply);
  }

  /// The request goes out at once (as in the Python client); replies are
  /// buffered until the returned stream is listened to.
  @override
  Stream<Map<String, Object?>> callStream(Map<String, Object?> payload) =>
      rpc.requestWithResponseStream(0, utf8.encode(jsonEncode(payload))).transform(_NewlineJson());

  @override
  Stream<Map<String, Object?>> callDuplex(Map<String, Object?> payload, Stream<List<int>> upstream) {
    late final StreamController<Map<String, Object?>> out;
    StreamSubscription<List<int>>? up;
    StreamSubscription<Map<String, Object?>>? down;
    out = StreamController<Map<String, Object?>>(
      onListen: () {
        final RpcDuplex duplex;
        try {
          duplex = rpc.requestDuplex(0);
        } on Object catch (e, st) {
          out
            ..addError(e, st)
            ..close();
          return;
        }
        final requestStream = duplex.requestStream..write(utf8.encode(jsonEncode(payload)));
        up = upstream.listen(
          requestStream.write,
          onDone: requestStream.end,
          onError: (Object e, StackTrace st) {
            requestStream.destroy();
            out.addError(e, st);
          },
        );
        down = duplex.responses
            .transform(_NewlineJson())
            .listen(
              out.add,
              onError: out.addError,
              onDone: () async {
                await up?.cancel();
                await out.close();
              },
            );
      },
      onCancel: () async {
        await up?.cancel();
        await down?.cancel();
      },
    );
    return out.stream;
  }

  @override
  Future<void> close() async {
    rpc.close();
    await _onClose?.call();
  }
}

Map<String, Object?> _decodeObject(List<int> bytes) {
  final value = jsonDecode(utf8.decode(bytes));
  if (value is! Map<String, Object?>) {
    throw QvacException.plain('INVALID_REPLY', details: {'reason': 'worker replied with ${value.runtimeType}'});
  }
  if (value['type'] == 'error') throw QvacException.fromEnvelope(value);
  return value;
}

/// Splits byte chunks on newlines and decodes each line as a JSON object.
///
/// Written with a controller, not `async*`: an `async*` body only sees a
/// cancel at its next `yield`, so cancelling a quiet stream would hang.
class _NewlineJson extends StreamTransformerBase<Uint8List, Map<String, Object?>> {
  @override
  Stream<Map<String, Object?>> bind(Stream<Uint8List> stream) {
    final buffer = BytesBuilder(copy: true);
    StreamSubscription<Uint8List>? sub;
    late final StreamController<Map<String, Object?>> out;

    void emit(List<int> line) {
      if (_isBlank(line)) return;
      try {
        out.add(_decodeObject(line));
      } on Object catch (e, st) {
        out.addError(e, st);
      }
    }

    out = StreamController<Map<String, Object?>>(
      onListen: () {
        sub = stream.listen(
          (chunk) {
            var start = 0;
            for (var i = 0; i < chunk.length; i++) {
              if (chunk[i] != 0x0a) continue;
              buffer.add(Uint8List.sublistView(chunk, start, i));
              emit(buffer.takeBytes());
              start = i + 1;
            }
            if (start < chunk.length) buffer.add(Uint8List.sublistView(chunk, start));
          },
          onError: out.addError,
          onDone: () {
            emit(buffer.takeBytes());
            out.close();
          },
        );
      },
      onPause: () => sub?.pause(),
      onResume: () => sub?.resume(),
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }

  static bool _isBlank(List<int> bytes) => bytes.every((b) => b == 0x20 || b == 0x09 || b == 0x0d);
}
