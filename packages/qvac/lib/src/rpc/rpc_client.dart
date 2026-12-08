/// The calling side of a `bare-rpc` session: unary requests and requests
/// answered with a response stream, which is all a QVAC client sends.
///
/// Behaviour follows `bare-rpc-python`'s `RPC.request` and
/// `RPC.request_with_response_stream`: a streamed request sends the request
/// frame, then opens its response direction; the peer answers with stream
/// frames that carry data, end, or an error.
library;

import 'dart:async';
import 'dart:typed_data';

import 'frames.dart';

/// Writes encoded frames to the peer.
typedef FrameSink = void Function(Uint8List frame);

class RpcClient {
  RpcClient(this._send);

  final FrameSink _send;
  final FrameSplitter _splitter = FrameSplitter();
  final Map<int, Completer<Uint8List>> _unary = {};
  final Map<int, StreamController<Uint8List>> _streams = {};
  int _nextId = 1;
  RpcException? _closedWith;

  bool get isClosed => _closedWith != null;

  /// Sends [data] for [command] and completes with the peer's reply payload.
  Future<Uint8List> request(int command, List<int> data) {
    _ensureOpen();
    final id = _nextRequestId();
    final reply = Completer<Uint8List>();
    _unary[id] = reply;
    _send(encodeRequest(id, command, data: data));
    return reply.future;
  }

  /// Sends [data] for [command] and returns the response stream's chunks.
  /// Cancelling the subscription destroys the stream, which stops the request
  /// on the peer.
  Stream<Uint8List> requestWithResponseStream(int command, List<int> data) {
    _ensureOpen();
    final id = _nextRequestId();
    late final StreamController<Uint8List> controller;
    controller = StreamController<Uint8List>(
      onCancel: () {
        if (_streams.remove(id) != null && !isClosed) {
          _send(encodeStream(id, StreamFlag.response | StreamFlag.destroy));
        }
      },
    );
    _streams[id] = controller;
    _send(encodeRequest(id, command, data: data));
    _send(encodeStream(id, StreamFlag.response | StreamFlag.open));
    return controller.stream;
  }

  /// Feeds bytes received from the peer.
  void receive(List<int> chunk) {
    if (isClosed) return;
    final List<Uint8List> frames;
    try {
      frames = _splitter.add(chunk);
    } on RpcException catch (e) {
      close(e);
      return;
    }
    for (final frame in frames) {
      final RpcMessage message;
      try {
        message = decodeFrame(frame);
      } on RpcException catch (e) {
        close(e);
        return;
      } on FormatException catch (e) {
        close(RpcException('Invalid frame: ${e.message}', 'INVALID_MESSAGE'));
        return;
      }
      _dispatch(message);
    }
  }

  /// Fails every pending call and ends every open stream.
  void close([RpcException? error]) {
    if (isClosed) return;
    final reason = error ?? const RpcException('Channel closed', 'CHANNEL_CLOSED');
    _closedWith = reason;
    for (final c in _unary.values) {
      if (!c.isCompleted) c.completeError(reason);
    }
    _unary.clear();
    for (final s in _streams.values) {
      s.addError(reason);
      s.close();
    }
    _streams.clear();
  }

  void _dispatch(RpcMessage message) {
    switch (message) {
      case ResponseMessage():
        _onResponse(message);
      case StreamMessage():
        _onStream(message);
      case RequestMessage(:final id) when id != 0:
        // This side serves no commands: refuse so the peer never waits.
        _send(encodeErrorResponse(id, const RpcRemoteException('No handler for requests', 'UNSUPPORTED')));
      case RequestMessage():
      case CancelMessage():
        break; // Events and cancels of requests we never serve.
    }
  }

  void _onResponse(ResponseMessage m) {
    final unary = _unary.remove(m.id);
    if (unary != null) {
      if (m.error != null) {
        unary.completeError(m.error!);
      } else if (m.stream != 0) {
        unary.completeError(const RpcException('Expected a reply without a stream', 'UNEXPECTED_STREAM'));
        _send(encodeStream(m.id, StreamFlag.response | StreamFlag.destroy));
      } else {
        unary.complete(m.data ?? Uint8List(0));
      }
      return;
    }
    final stream = _streams[m.id];
    if (stream == null) return;
    if (m.error != null) {
      _streams.remove(m.id);
      stream
        ..addError(m.error!)
        ..close();
    } else if (m.stream == 0) {
      // A plain reply to a streamed request: its payload is the whole stream.
      _streams.remove(m.id);
      if (m.data != null && m.data!.isNotEmpty) stream.add(m.data!);
      stream.close();
    }
    // A reply that opens the stream carries nothing: data follows in frames.
  }

  void _onStream(StreamMessage m) {
    if (m.flags & StreamFlag.response == 0) return; // Only response streams are ours to read.
    final stream = _streams[m.id];
    if (stream == null) return;
    final flags = m.flags;
    if (flags & StreamFlag.data != 0) {
      if (m.data != null) stream.add(m.data!);
    } else if (flags & StreamFlag.end != 0 || (flags & StreamFlag.close != 0 && m.error == null)) {
      _streams.remove(m.id);
      stream.close();
    } else if (m.error != null) {
      _streams.remove(m.id);
      stream
        ..addError(m.error!)
        ..close();
    } else if (flags & StreamFlag.destroy != 0) {
      _streams.remove(m.id);
      stream
        ..addError(const RpcException('Stream destroyed by peer', 'STREAM_DESTROYED'))
        ..close();
    }
    // OPEN, PAUSE and RESUME need no action: this side never pauses reading.
  }

  int _nextRequestId() {
    final id = _nextId;
    _nextId = _nextId >= 0x7fffffff ? 1 : _nextId + 1;
    return id;
  }

  void _ensureOpen() {
    final closed = _closedWith;
    if (closed != null) throw closed;
  }
}
