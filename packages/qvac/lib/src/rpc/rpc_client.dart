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
  final Map<int, RpcOutgoing> _outgoing = {};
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

  /// Opens a request stream and a response stream for [command], as
  /// `bare-rpc`'s `create_bidirectional_stream`. Writes wait until the peer
  /// opens its end and while it has paused the stream.
  RpcDuplex requestDuplex(int command) {
    _ensureOpen();
    final id = _nextRequestId();
    final outgoing = RpcOutgoing._(this, id);
    late final StreamController<Uint8List> controller;
    controller = StreamController<Uint8List>(
      onCancel: () {
        outgoing.destroy();
        if (_streams.remove(id) != null && !isClosed) {
          _send(encodeStream(id, StreamFlag.response | StreamFlag.destroy));
        }
      },
    );
    _streams[id] = controller;
    _outgoing[id] = outgoing;
    _send(encodeRequest(id, command, stream: StreamFlag.open));
    _send(encodeStream(id, StreamFlag.response | StreamFlag.open));
    return RpcDuplex(outgoing, controller.stream);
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
    for (final o in _outgoing.values) {
      o._closed = true;
    }
    _outgoing.clear();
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
    if (m.flags & StreamFlag.request != 0) {
      _outgoing[m.id]?._onPeer(m.flags);
      return;
    }
    if (m.flags & StreamFlag.response == 0) return;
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

/// Both directions of a duplex request.
class RpcDuplex {
  RpcDuplex(this.requestStream, this.responses);

  /// What this side writes to the peer.
  final RpcOutgoing requestStream;

  /// What the peer writes back. Cancelling it stops the request.
  final Stream<Uint8List> responses;
}

/// The request direction of a duplex: data waits until the peer has opened
/// its end, and while it has paused the stream (`bare-rpc` flow control).
class RpcOutgoing {
  RpcOutgoing._(this._rpc, this.id);

  final RpcClient _rpc;
  final int id;
  final List<Uint8List> _queue = [];
  bool _opened = false;
  bool _corked = false;
  bool _ending = false;
  bool _closed = false;

  bool get isClosed => _closed;

  /// Sends [data] as one stream frame; dropped once [end] or [destroy] ran.
  void write(List<int> data) {
    if (_closed || _ending) return;
    _queue.add(Uint8List.fromList(data));
    _flush();
  }

  /// Ends the stream once everything queued is sent.
  void end() {
    if (_closed || _ending) return;
    _ending = true;
    _flush();
  }

  /// Closes the stream at once, dropping anything queued.
  void destroy() {
    if (_closed) return;
    _closed = true;
    _queue.clear();
    _rpc._outgoing.remove(id);
    if (!_rpc.isClosed) _rpc._send(encodeStream(id, StreamFlag.request | StreamFlag.close));
  }

  void _onPeer(int flags) {
    if (flags & StreamFlag.open != 0) {
      _opened = true;
    } else if (flags & StreamFlag.pause != 0) {
      _corked = true;
    } else if (flags & StreamFlag.resume != 0) {
      _corked = false;
    } else if (flags & (StreamFlag.close | StreamFlag.destroy) != 0) {
      // The peer stopped reading: its reply says why.
      _closed = true;
      _queue.clear();
      _rpc._outgoing.remove(id);
      return;
    }
    _flush();
  }

  void _flush() {
    if (_closed || !_opened || _corked || _rpc.isClosed) return;
    while (_queue.isNotEmpty && !_corked) {
      _rpc._send(encodeStream(id, StreamFlag.request | StreamFlag.data, data: _queue.removeAt(0)));
    }
    if (_ending && _queue.isEmpty) {
      _closed = true;
      _rpc._outgoing.remove(id);
      _rpc._send(encodeStream(id, StreamFlag.request | StreamFlag.end));
    }
  }
}
