import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import '../errors.dart';
import '../rpc/frames.dart';
import '../rpc/rpc_client.dart';
import '../rpc/stow.dart';
import '../transport.dart';
import 'runtime.dart';

/// Runs the QVAC worker in a Bare process and speaks to it from Dart: no
/// Node.js, no HTTP server.
///
/// The JS, Python and Kotlin clients hand the worker an inherited socket
/// (`Bare.IPC`). Dart's `Process` cannot pass extra descriptors, so this host
/// starts a small bridge script in Bare instead: it connects back to a
/// loopback port this host listens on, proves itself with a one-time token,
/// and runs the SDK's own worker shim over that socket. From there the bytes
/// are the same as every other client's: `bare-stow` frames around a
/// `bare-rpc` session carrying the contract's JSON.
class QvacWorker implements QvacTransport {
  QvacWorker._(this.runtime, this._process, this._socket, this._rpc, this._bridgeDir, this._output, this._grace);

  final QvacRuntime runtime;
  final Process _process;
  final Socket _socket;
  final RpcClient _rpc;
  final Directory? _bridgeDir;
  final _OutputTail _output;
  final Duration _grace;
  final Completer<void> _lost = Completer<void>();
  late final RpcJsonTransport _json = RpcJsonTransport(_rpc);
  bool _closing = false;
  int? _exitCode;

  /// Completes when the worker goes away without [close] being called.
  Future<void> get lost => _lost.future;

  /// The worker's exit code once it has exited.
  int? get exitCode => _exitCode;

  /// The last lines the worker printed.
  String get recentOutput => _output.text;

  /// Starts a worker and waits until it has applied its configuration.
  ///
  /// [config] is the SDK's runtime config (`cacheDirectory`, `loggerLevel`,
  /// device defaults, ...), sent as the `__init_config` message every client
  /// sends first. [homeDir] is the worker's storage root.
  static Future<QvacWorker> start({
    QvacRuntime? runtime,
    Map<String, Object?> config = const {},
    String? homeDir,
    String appName = 'qvac_dart',
    Duration startTimeout = const Duration(seconds: 60),
    Duration grace = const Duration(seconds: 10),
    void Function(String line)? onOutput,
  }) async {
    final rt = runtime ?? QvacRuntime.locate();
    final token = _randomBytes(32);
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    // A bundled runtime carries its bridge packed; an installed one gets a
    // script written next to nothing, importing from its node_modules.
    Directory? bridgeDir;
    var bridge = rt.bridgeBundle;
    if (bridge == null) {
      final dir = bridgeDir = await Directory.systemTemp.createTemp('qvac_dart_bridge_');
      final file = File('${dir.path}${Platform.pathSeparator}bridge.mjs');
      await file.writeAsString(bridgeScript(rt));
      bridge = file.path;
    }
    final bundle = rt.workerBundle;
    final entry = bundle != null ? Uri.file(bundle).toString() : rt.workerEntry;
    final output = _OutputTail(onOutput);

    final Process process;
    try {
      process = await Process.start(
        rt.bareExecutable,
        [bridge, '${server.port}', entry],
        environment: {'QVAC_BRIDGE_TOKEN': _hex(token)},
      );
    } on ProcessException catch (e) {
      await server.close();
      await bridgeDir?.delete(recursive: true);
      throw QvacWorkerException.plain('WORKER_SPAWN_FAILED', details: {'bare': rt.bareExecutable, 'reason': e.message});
    }
    process.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(output.add);
    process.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen(output.add);

    final deadline = DateTime.now().add(startTimeout);
    Duration left() {
      final d = deadline.difference(DateTime.now());
      return d.isNegative ? Duration.zero : d;
    }

    Future<Never> fail(String reason, String code) async {
      process.kill(ProcessSignal.sigkill);
      await server.close();
      final exit = await process.exitCode.timeout(const Duration(seconds: 2), onTimeout: () => -1);
      final dir = bridgeDir;
      if (dir != null) await dir.delete(recursive: true).catchError((_) => dir);
      throw QvacWorkerException.plain(code, details: {'reason': reason}, exitCode: exit, output: output.text);
    }

    // 1. The bridge connects back and proves it holds the token.
    final _Accepted accepted;
    try {
      accepted = await Future.any([
        _acceptWithToken(server, token),
        process.exitCode.then<_Accepted>((code) => throw _EarlyExit(code)),
      ]).timeout(left());
    } on _EarlyExit catch (e) {
      return fail('Worker exited with code ${e.code} before connecting', 'WORKER_EXITED');
    } on TimeoutException {
      return fail('Worker did not connect within ${startTimeout.inSeconds}s', 'WORKER_TIMEOUT');
    } finally {
      await server.close();
    }

    // 2. bare-stow: configure, then wait for the worker's `ready`.
    final socket = accepted.socket;
    socket.setOption(SocketOption.tcpNoDelay, true);
    final rpc = RpcClient((frame) => socket.add(encodeStowFrame(StowTag.user, frame)));
    final ready = Completer<void>();
    final decoder = StowFrameDecoder();
    late final QvacWorker worker;
    var started = false;

    void onFrames(List<int> chunk) {
      for (final frame in decoder.add(chunk)) {
        if (frame.tag == StowTag.user) {
          rpc.receive(frame.payload);
          continue;
        }
        final control = decodeStowControl(frame.payload);
        switch (control?['type']) {
          case 'ready':
            if (!ready.isCompleted) ready.complete();
          case 'error':
            final message = control?['message'] ?? 'unknown error';
            output.add('[worker error] $message');
            if (!ready.isCompleted) {
              ready.completeError(QvacWorkerException.plain('WORKER_ERROR', details: {'reason': '$message'}));
            }
          case 'exit':
            output.add('[worker exit] ${control?['code']}');
          default:
            break;
        }
      }
    }

    accepted.subscription.onData(onFrames);
    accepted.subscription.onDone(() {
      rpc.close(const RpcException('Worker connection closed', 'CHANNEL_CLOSED'));
      if (!ready.isCompleted) {
        ready.completeError(
          QvacWorkerException.plain('WORKER_CLOSED', details: const {'reason': 'closed before ready'}),
        );
      }
      if (started) worker._onLost();
    });
    accepted.subscription.onError((Object e) => rpc.close(RpcException('Socket error: $e', 'TRANSPORT_ERROR')));
    if (accepted.leftover.isNotEmpty) onFrames(accepted.leftover);
    socket.add(encodeStowControl('configure', {'grace': grace.inMilliseconds}));
    accepted.subscription.resume();

    try {
      await ready.future.timeout(left());
    } on TimeoutException {
      socket.destroy();
      return fail('Worker did not signal ready within ${startTimeout.inSeconds}s', 'WORKER_TIMEOUT');
    } on QvacWorkerException catch (e) {
      socket.destroy();
      return fail('${e.details['reason'] ?? e.message}', e.code ?? 'WORKER_ERROR');
    }

    worker = QvacWorker._(rt, process, socket, rpc, bridgeDir, output, grace);
    started = true;
    unawaited(
      process.exitCode.then((code) {
        worker._exitCode = code;
        worker._onLost();
      }),
    );

    // 3. The SDK's runtime config, the first RPC every client sends.
    try {
      final reply = await worker._json
          .call({
            'type': '__init_config',
            'homeDir': homeDir ?? Platform.environment['QVAC_HOME_DIR'] ?? _home(),
            'runtimeContext': {'platform': _platform()},
            'config': {'appName': appName, ...config},
          })
          .timeout(left());
      if (reply['success'] != true) {
        await worker.close();
        throw QvacWorkerException.plain('SET_CONFIG_FAILED', details: reply);
      }
    } on TimeoutException {
      await worker.close();
      throw QvacWorkerException.plain(
        'WORKER_TIMEOUT',
        details: const {'reason': 'did not apply its config in time'},
        output: output.text,
      );
    } on RpcException catch (e) {
      final exit = await process.exitCode.timeout(const Duration(seconds: 3), onTimeout: () => -1);
      await worker.close();
      throw QvacWorkerException.plain(
        'WORKER_EXITED',
        details: {'reason': 'failed while applying its config: ${e.detail}', 'rpcCode': e.code},
        exitCode: exit,
        output: output.text,
      );
    }
    return worker;
  }

  @override
  Future<Map<String, Object?>> call(Map<String, Object?> payload) => _json.call(payload);

  @override
  Stream<Map<String, Object?>> callStream(Map<String, Object?> payload) => _json.callStream(payload);

  @override
  Stream<Map<String, Object?>> callDuplex(Map<String, Object?> payload, Stream<List<int>> upstream) =>
      _json.callDuplex(payload, upstream);

  /// Asks the worker to stop, waits [grace] for it to unload its engines,
  /// then kills it.
  @override
  Future<void> close() async {
    if (_closing) return;
    _closing = true;
    try {
      _socket.add(encodeStowControl('terminate'));
      await _socket.flush();
    } on Object {
      // The worker may already be gone.
    }
    _rpc.close(const RpcException('Client closed', 'CHANNEL_CLOSED'));
    final exited = await _process.exitCode.timeout(
      _grace + const Duration(seconds: 2),
      onTimeout: () {
        _process.kill(ProcessSignal.sigkill);
        return -1;
      },
    );
    _exitCode ??= exited;
    _socket.destroy();
    final dir = _bridgeDir;
    if (dir != null) await dir.delete(recursive: true).catchError((_) => dir);
  }

  void _onLost() {
    if (_closing || _lost.isCompleted) return;
    _rpc.close(RpcException('Worker exited (code $_exitCode)', 'WORKER_CRASHED'));
    _lost.complete();
  }
}

/// The Bare script that connects the worker to an installed runtime's host.
/// Imports are absolute file URLs into the runtime's `node_modules`, so it
/// runs from any folder.
String bridgeScript(QvacRuntime rt) {
  String url(String path) => jsonEncode(Uri.file(path).toString());
  return _bridge(
    tcp: url(rt.module('bare-tcp/index.js')),
    env: url(rt.module('bare-env/index.js')),
    // The installed SDK's shim takes the socket directly.
    run: rt.workerBundle == null
        ? 'const { runEntry } = await import(${url(rt.workerShim)})\nawait runEntry(socket, entry)'
        : _runBundle,
  );
}

/// The bridge of a [QvacRuntime.bundled] folder, with bare specifiers:
/// `dart run qvac:bundle_runtime` packs it with `bare-tcp` and `bare-env`
/// into `bridge.bundle`. Its entry argument is the worker bundle's file URL.
final String bundledBridgeSource = _bridge(tcp: "'bare-tcp'", env: "'bare-env'", run: _runBundle);

// A bundle attaches its own stow runtime to `Bare.IPC`, so the bridge hands it
// the socket there, then imports the bundle by its file URL.
const _runBundle = 'Bare.IPC = socket\nawait import(entry)';

String _bridge({required String tcp, required String env, required String run}) =>
    '''
// Written by package:qvac (qvac_flutter). Connects a QVAC worker to its Dart host.
import tcp from $tcp
import env from $env

const port = Number(Bare.argv[2])
const entry = Bare.argv[3]
const token = env.QVAC_BRIDGE_TOKEN
if (!Number.isInteger(port) || !entry || !token || token.length !== 64) {
  throw new Error('qvac bridge: expected <port> <entry> and QVAC_BRIDGE_TOKEN')
}
const proof = new Uint8Array(32)
for (let i = 0; i < 32; i++) proof[i] = parseInt(token.slice(i * 2, i * 2 + 2), 16)

const socket = tcp.createConnection(port, '127.0.0.1')
socket.write(typeof Buffer === 'function' ? Buffer.from(proof) : proof)
$run
''';

class _Accepted {
  _Accepted(this.socket, this.subscription, this.leftover);
  final Socket socket;
  final StreamSubscription<Uint8List> subscription;
  final Uint8List leftover;
}

class _EarlyExit implements Exception {
  _EarlyExit(this.code);
  final int code;
}

/// Accepts the first connection that starts with [token]; drops any other.
Future<_Accepted> _acceptWithToken(ServerSocket server, List<int> token) {
  final done = Completer<_Accepted>();
  server.listen((socket) {
    final seen = BytesBuilder(copy: true);
    late final StreamSubscription<Uint8List> sub;
    sub = socket.listen(
      (chunk) {
        if (done.isCompleted) {
          socket.destroy();
          return;
        }
        seen.add(chunk);
        if (seen.length < token.length) return;
        final bytes = seen.takeBytes();
        if (!_constantTimeEquals(bytes.sublist(0, token.length), token)) {
          sub.cancel();
          socket.destroy();
          return;
        }
        // Stays paused until the host has installed its frame handler.
        sub.pause();
        done.complete(_Accepted(socket, sub, Uint8List.sublistView(bytes, token.length)));
      },
      onError: (_) => socket.destroy(),
      cancelOnError: true,
    );
  });
  return done.future;
}

bool _constantTimeEquals(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  var diff = 0;
  for (var i = 0; i < a.length; i++) {
    diff |= a[i] ^ b[i];
  }
  return diff == 0;
}

final Random _random = Random.secure();
List<int> _randomBytes(int n) => List<int>.generate(n, (_) => _random.nextInt(256));
String _hex(List<int> bytes) => bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();

String _platform() => Platform.isMacOS
    ? 'darwin'
    : Platform.isWindows
    ? 'win32'
    : Platform.operatingSystem;

String _home() => Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? Directory.current.path;

/// Keeps the last lines a worker printed and forwards each one.
class _OutputTail {
  _OutputTail(this._forward);
  final void Function(String line)? _forward;
  final List<String> _lines = [];

  void add(String line) {
    _forward?.call(line);
    _lines.add(line);
    if (_lines.length > 200) _lines.removeAt(0);
  }

  String get text => _lines.join('\n');
}
