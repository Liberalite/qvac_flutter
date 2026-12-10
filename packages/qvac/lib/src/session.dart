import 'dart:async';

import 'calls/common.dart';
import 'client.dart';
import 'errors.dart';
import 'transport.dart';

/// A caller session on the worker, the JS `QvacSession` from `openSession`.
///
/// Several parts of an app (a chat, a background job, a plugin) can share
/// one worker through their own sessions: each session's models are leased
/// to it, its requests are its own (another session cannot cancel them), and
/// [close] cancels what is still running and releases its leases, while a
/// model another session holds stays loaded. [grant] limits what the session
/// may do.
///
/// A session is a [QvacClient]: every call made on it runs as the session.
/// It is usable at once; calls wait for [opened]. Calls only the worker's
/// owner may make (`openSession`, `suspend`, `resume`, `deleteCache`,
/// `cleanupStorage`, `startRpcServer`, `stopRpcServer`) fail with code
/// `OWNER_ONLY`.
class QvacSession extends QvacClient {
  QvacSession._(this._session, this.name, this.grant) : super(_session);

  /// Opens a session over [owner], the worker's own transport.
  factory QvacSession.open(QvacTransport owner, {String? name, List<String>? grant}) {
    final transport = _SessionTransport(owner, newRequestId());
    transport.opened = owner
        .call({
          'type': 'openSession',
          'sessionId': transport.sessionId,
          if (name != null && name.isNotEmpty) 'name': name,
          'grant': ?grant,
        })
        .then((reply) {
          expectReply(reply, 'openSession');
          if (reply['success'] != true) throw QvacException.plain('SESSION_NOT_OPEN', details: reply);
        });
    transport.opened.ignore(); // each call reports a failed open itself
    return QvacSession._(transport, name, grant == null ? null : List.unmodifiable(grant));
  }

  final _SessionTransport _session;

  /// The session's id; every call made on it carries it.
  String get sessionId => _session.sessionId;

  /// Labels the session in the worker's logs.
  final String? name;

  /// The permissions the session was limited to; null for all of them.
  final List<String>? grant;

  /// Completes when the worker has opened the session, or fails with why it
  /// would not (`SESSION_ID_CONFLICT`, `SESSION_GRANT_INVALID`).
  Future<void> get opened => _session.opened;

  /// Whether [close] was called.
  bool get isClosed => _session.closed;

  /// A session cannot open another one; open it on the worker's own client.
  @override
  QvacSession openSession({String? name, List<String>? grant}) =>
      throw QvacException.plain('OWNER_ONLY', details: const {'call': 'openSession'});

  /// Closes the session on the worker: its running requests are cancelled
  /// and its model leases released (a model another session holds stays
  /// loaded). The worker itself keeps running. Later calls on this session
  /// fail with code `SESSION_INVALIDATED`.
  @override
  Future<SessionClosed> close() async {
    if (_session.closed) throw QvacException.plain('SESSION_INVALIDATED', details: {'sessionId': sessionId});
    try {
      await _session.opened;
      final reply = expectReply(
        await _session.owner.call({'type': 'closeSession', 'sessionId': sessionId}),
        'closeSession',
      );
      if (reply['success'] != true) throw QvacException.plain('SESSION_NOT_OPEN', details: reply);
      return SessionClosed(
        cancelled: asInt(reply['cancelled']) ?? 0,
        releasedModels: asStrings(reply['releasedModels']),
      );
    } finally {
      // The worker stops taking the session as soon as the close reaches it,
      // so a close whose reply was lost still ends it here too, as in the JS.
      _session.closed = true;
    }
  }
}

/// What closing a session ended.
class SessionClosed {
  const SessionClosed({required this.cancelled, required this.releasedModels});

  /// Requests that were still running and were cancelled.
  final int cancelled;

  /// Models whose lease this session held, by id.
  final List<String> releasedModels;
}

/// Stamps every payload with the session's id, after the session is open.
class _SessionTransport implements QvacTransport {
  _SessionTransport(this.owner, this.sessionId);

  final QvacTransport owner;
  final String sessionId;
  late Future<void> opened;
  bool closed = false;

  Map<String, Object?> _stamp(Map<String, Object?> payload) => {...payload, 'sessionId': sessionId};

  Future<void> _ready() async {
    if (closed) throw QvacException.plain('SESSION_INVALIDATED', details: {'sessionId': sessionId});
    await opened;
  }

  @override
  Future<Map<String, Object?>> call(Map<String, Object?> payload) async {
    await _ready();
    return owner.call(_stamp(payload));
  }

  @override
  Stream<Map<String, Object?>> callStream(Map<String, Object?> payload) =>
      Stream.fromFuture(_ready()).asyncExpand((_) => owner.callStream(_stamp(payload)));

  @override
  Stream<Map<String, Object?>> callDuplex(Map<String, Object?> payload, Stream<List<int>> upstream) =>
      Stream.fromFuture(_ready()).asyncExpand((_) => owner.callDuplex(_stamp(payload), upstream));

  /// A session never closes the worker's transport.
  @override
  Future<void> close() async {}
}
