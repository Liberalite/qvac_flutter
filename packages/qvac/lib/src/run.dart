import 'dart:async';

import 'errors.dart';

/// Reads one worker frame of a [QvacRun]: emits any items it carries and
/// returns true when it was the call's last frame. Throw a [QvacException]
/// to fail the run.
typedef QvacFrameReader<E> = bool Function(Map<String, Object?> frame, void Function(E item) emit);

/// A long QVAC call that streams items of type [E] as they arrive and ends
/// with one [R]. It is the Dart shape of the JS SDK's run handles:
/// `completion(...)` returns `{ events, final }`, `ocr(...)` returns
/// `{ blockStream, blocks }`, and so on; each subclass names its stream and
/// result the way the JS handle does.
///
/// The run is itself the item stream. Listening to it starts the call, and so
/// does reading [result]; items that arrive before anyone listens are kept
/// for a later listener. Cancelling the subscription stops the call in the
/// worker, and [result] then fails with code `CANCELLED`. A run is
/// single-use, like the JS handles; [requestId] is what `QvacClient.cancel`
/// takes.
class QvacRun<E, R> extends StreamView<E> {
  QvacRun({
    required String requestId,
    required Stream<Map<String, Object?>> Function() open,
    required QvacFrameReader<E> read,
    required R Function() finish,
  }) : this._(requestId, _RunState<E, R>(open, read, finish));

  /// A run that is already over: no items, and [result] is [value]. For calls
  /// whose answer is one reply, such as a finetune `pause`.
  QvacRun.done({required String requestId, required Future<R> value}) : this._(requestId, _RunState<E, R>.done(value));

  QvacRun._(this.requestId, this._state) : super(_state.items.stream);

  /// The id this call was sent with; `QvacClient.cancel(requestId: ...)`
  /// stops it from anywhere.
  final String requestId;
  final _RunState<E, R> _state;

  /// The whole answer, once the worker has finished. Reading it starts the
  /// call if nobody has listened yet.
  Future<R> get result {
    _state.start();
    return _state.result.future;
  }
}

class _RunState<E, R> {
  _RunState(this._open, this._read, this._finish) {
    result.future.ignore(); // a run nobody awaits must not report its error as uncaught
    items = StreamController<E>(
      onListen: start,
      onPause: () => _source?.pause(),
      onResume: () => _source?.resume(),
      onCancel: () => _stop(const QvacException('The call was cancelled', code: 'CANCELLED')),
    );
  }

  _RunState.done(Future<R> value) : _open = null, _read = null, _finish = null {
    result.future.ignore();
    _started = true;
    items = StreamController<E>();
    value
        .then(
          result.complete,
          onError: (Object e, StackTrace st) {
            result.completeError(e, st);
            items.addError(e, st);
          },
        )
        .whenComplete(items.close);
  }

  final Stream<Map<String, Object?>> Function()? _open;
  final QvacFrameReader<E>? _read;
  final R Function()? _finish;
  final Completer<R> result = Completer<R>();
  late final StreamController<E> items;
  StreamSubscription<Map<String, Object?>>? _source;
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    final Stream<Map<String, Object?>> frames;
    try {
      frames = _open!();
    } on Object catch (e, st) {
      _fail(e, st);
      return;
    }
    _source = frames.listen(
      _onFrame,
      onError: (Object e, StackTrace st) {
        _fail(e, st);
        unawaited(_source?.cancel());
      },
      onDone: () {
        if (!result.isCompleted) {
          _fail(const QvacException('The worker ended the stream before the call finished', code: 'STREAM_ENDED'));
        }
        unawaited(items.close());
      },
    );
  }

  void _onFrame(Map<String, Object?> frame) {
    if (result.isCompleted) return;
    final bool last;
    final R value;
    try {
      last = _read!(frame, items.add);
      if (!last) return;
      value = _finish!();
    } on Object catch (e, st) {
      _fail(e, st);
      unawaited(_source?.cancel());
      unawaited(items.close());
      return;
    }
    result.complete(value);
    unawaited(_source?.cancel());
    unawaited(items.close());
  }

  void _fail(Object error, [StackTrace? stack]) {
    if (result.isCompleted) return;
    result.completeError(error, stack);
    if (!items.isClosed) items.addError(error, stack);
  }

  Future<void> _stop(QvacException reason) async {
    if (!result.isCompleted) result.completeError(reason);
    await _source?.cancel();
  }
}
