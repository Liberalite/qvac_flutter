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
  Future<void> close() async {
    rpc.close();
    await _onClose?.call();
  }
}

Map<String, Object?> _decodeObject(List<int> bytes) {
  final value = jsonDecode(utf8.decode(bytes));
  if (value is! Map<String, Object?>) {
    throw QvacException('Worker replied with a non-object: ${value.runtimeType}', code: 'INVALID_REPLY');
  }
  if (value['type'] == 'error') throw QvacException.fromEnvelope(value);
  return value;
}

/// Splits byte chunks on newlines and decodes each line as a JSON object.
class _NewlineJson extends StreamTransformerBase<Uint8List, Map<String, Object?>> {
  @override
  Stream<Map<String, Object?>> bind(Stream<Uint8List> stream) async* {
    final buffer = BytesBuilder(copy: true);
    await for (final chunk in stream) {
      var start = 0;
      for (var i = 0; i < chunk.length; i++) {
        if (chunk[i] != 0x0a) continue;
        buffer.add(Uint8List.sublistView(chunk, start, i));
        final line = buffer.takeBytes();
        start = i + 1;
        if (_isBlank(line)) continue;
        yield _decodeObject(line);
      }
      if (start < chunk.length) buffer.add(Uint8List.sublistView(chunk, start));
    }
    final rest = buffer.takeBytes();
    if (!_isBlank(rest)) yield _decodeObject(rest);
  }

  static bool _isBlank(List<int> bytes) => bytes.every((b) => b == 0x20 || b == 0x09 || b == 0x0d);
}
