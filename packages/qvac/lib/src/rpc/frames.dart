/// The `bare-rpc` wire format (holepunchto/librpc ABI): every frame is a
/// uint32 little-endian body length followed by a compact-encoded body.
///
/// Mirrors `bare-rpc/lib/messages.js` 2.2.0 and `bare-rpc-python`; the golden
/// vectors in `test/frames_test.dart` were encoded by the JS library.
library;

import 'dart:typed_data';

import '../codec/compact_encoding.dart';
import '../errors.dart' show plainErrorMessage;

/// Message type tags, the first field of every frame body.
abstract final class MessageType {
  static const int request = 1;
  static const int response = 2;
  static const int stream = 3;
  static const int cancel = 4;
}

/// Bits of a frame's `stream` / `flags` field.
abstract final class StreamFlag {
  static const int open = 0x1;
  static const int close = 0x2;
  static const int pause = 0x4;
  static const int resume = 0x8;
  static const int data = 0x10;
  static const int end = 0x20;
  static const int destroy = 0x40;
  static const int error = 0x80;

  /// The frame flows in the request direction.
  static const int request = 0x100;

  /// The frame flows in the response direction.
  static const int response = 0x200;
}

/// An error of the RPC session itself (closed channel, bad frame, ...).
///
/// [message] is the plain sentence for [code] (what happened, then what to
/// do); [detail] is the technical account.
class RpcException implements Exception {
  const RpcException(this.detail, this.code);

  final String detail;
  final String code;

  String get message => plainErrorMessage(code) ?? detail;

  @override
  String toString() => 'RpcException($code): $detail';
}

/// An error the peer sent in a response, stream or cancel frame.
class RpcRemoteException extends RpcException {
  const RpcRemoteException(super.detail, super.code, [this.errno = 0]);

  final int errno;

  /// The peer's own words, as they came over the wire.
  @override
  String get message => detail;

  @override
  bool operator ==(Object other) =>
      other is RpcRemoteException && other.detail == detail && other.code == code && other.errno == errno;

  @override
  int get hashCode => Object.hash(detail, code, errno);

  @override
  String toString() => 'RpcRemoteException($code, errno $errno): $detail';
}

sealed class RpcMessage {
  const RpcMessage(this.id);
  final int id;
}

final class RequestMessage extends RpcMessage {
  const RequestMessage(super.id, this.command, this.stream, this.data);
  final int command;
  final int stream;
  final Uint8List? data;
}

final class ResponseMessage extends RpcMessage {
  const ResponseMessage(super.id, this.stream, this.data, this.error);
  final int stream;
  final Uint8List? data;
  final RpcRemoteException? error;
}

final class StreamMessage extends RpcMessage {
  const StreamMessage(super.id, this.flags, this.data, this.error);
  final int flags;
  final Uint8List? data;
  final RpcRemoteException? error;
}

final class CancelMessage extends RpcMessage {
  const CancelMessage(super.id, this.error);
  final RpcRemoteException error;
}

Uint8List _frame(void Function(CompactWriter w) body) {
  final w = CompactWriter();
  body(w);
  final bytes = w.takeBytes();
  final out = CompactWriter()
    ..uint32(bytes.length)
    ..raw(bytes);
  return out.takeBytes();
}

void _error(CompactWriter w, RpcRemoteException e) {
  w
    ..utf8String(e.message)
    ..utf8String(e.code)
    ..int_(e.errno);
}

/// A request frame, or an event frame when [id] is 0. [data] is sent only
/// when [stream] is 0.
Uint8List encodeRequest(int id, int command, {int stream = 0, List<int>? data}) => _frame((w) {
  w
    ..uint(MessageType.request)
    ..uint(id)
    ..uint(command)
    ..uint(stream);
  if (stream == 0) w.buffer(data);
});

Uint8List encodeResponse(int id, {int stream = 0, List<int>? data}) => _frame((w) {
  w
    ..uint(MessageType.response)
    ..uint(id)
    ..boolean(false)
    ..uint(stream);
  if (stream == 0) w.buffer(data);
});

Uint8List encodeErrorResponse(int id, RpcRemoteException error) => _frame((w) {
  w
    ..uint(MessageType.response)
    ..uint(id)
    ..boolean(true)
    ..uint(0);
  _error(w, error);
});

Uint8List encodeStream(int id, int flags, {List<int>? data, RpcRemoteException? error}) {
  if (flags & StreamFlag.error != 0 && error == null) {
    throw ArgumentError('Stream flag ERROR requires an error');
  }
  return _frame((w) {
    w
      ..uint(MessageType.stream)
      ..uint(id)
      ..uint(flags);
    if (flags & StreamFlag.error != 0) {
      _error(w, error!);
    } else if (flags & StreamFlag.data != 0) {
      w.buffer(data);
    }
  });
}

Uint8List encodeCancel(int id, RpcRemoteException error) => _frame((w) {
  w
    ..uint(MessageType.cancel)
    ..uint(id);
  _error(w, error);
});

RpcRemoteException _decodeError(CompactReader r) {
  final message = r.utf8String();
  final code = r.utf8String();
  final errno = r.int_();
  return RpcRemoteException(message, code, errno);
}

/// Decodes one whole frame, including its length prefix.
RpcMessage decodeFrame(Uint8List frame) {
  final r = CompactReader(frame);
  final length = r.uint32();
  r.limit(length);
  final type = r.uint();
  final id = r.uint();
  switch (type) {
    case MessageType.request:
      final command = r.uint();
      final stream = r.uint();
      return RequestMessage(id, command, stream, stream == 0 ? r.buffer() : null);
    case MessageType.response:
      final isError = r.boolean();
      final stream = r.uint();
      if (isError) return ResponseMessage(id, stream, null, _decodeError(r));
      return ResponseMessage(id, stream, stream == 0 ? r.buffer() : null, null);
    case MessageType.stream:
      final flags = r.uint();
      if (flags & StreamFlag.error != 0) return StreamMessage(id, flags, null, _decodeError(r));
      if (flags & StreamFlag.data != 0) return StreamMessage(id, flags, r.buffer(), null);
      return StreamMessage(id, flags, null, null);
    case MessageType.cancel:
      return CancelMessage(id, _decodeError(r));
    default:
      throw RpcException('Unknown message type $type', 'UNKNOWN_MESSAGE');
  }
}

/// Splits a byte stream into whole length-prefixed frames.
class FrameSplitter {
  FrameSplitter({this.maxFrameSize = 64 * 1024 * 1024});

  /// Frames above this size fail the session, as `bare-rpc`'s `max_frame_size`.
  final int maxFrameSize;
  final BytesBuilder _pending = BytesBuilder(copy: true);

  /// Feeds [chunk] and returns every frame it completes.
  List<Uint8List> add(List<int> chunk) {
    _pending.add(chunk);
    if (_pending.length < 4) return const [];
    final bytes = _pending.takeBytes();
    final frames = <Uint8List>[];
    var offset = 0;
    while (bytes.length - offset >= 4) {
      final view = ByteData.sublistView(bytes, offset, offset + 4);
      final length = view.getUint32(0, Endian.little);
      if (length > maxFrameSize) {
        throw RpcException('Frame of $length bytes exceeds $maxFrameSize', 'FRAME_TOO_LARGE');
      }
      if (bytes.length - offset < 4 + length) break;
      frames.add(Uint8List.sublistView(bytes, offset, offset + 4 + length));
      offset += 4 + length;
    }
    if (offset < bytes.length) _pending.add(Uint8List.sublistView(bytes, offset));
    return frames;
  }
}
