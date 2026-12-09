import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:qvac/qvac.dart';

/// What the Android side reports about the worker it started.
class QvacAndroidRuntime {
  const QvacAndroidRuntime({
    required this.homeDir,
    required this.deviceBrand,
    required this.deviceModel,
    required this.sdkInt,
    this.profile = const {},
  });

  factory QvacAndroidRuntime.fromMap(Map<Object?, Object?> m) {
    final text = m['profile'];
    Map<String, Object?> profile = const {};
    if (text is String) {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, Object?>) profile = decoded;
    }
    return QvacAndroidRuntime(
      homeDir: m['homeDir'] as String? ?? '',
      deviceBrand: m['deviceBrand'] as String? ?? '',
      deviceModel: m['deviceModel'] as String? ?? '',
      sdkInt: m['sdkInt'] as int? ?? 0,
      profile: profile,
    );
  }

  /// The app's files folder: the worker keeps models under `.qvac` in it.
  final String homeDir;
  final String deviceBrand;
  final String deviceModel;

  /// The phone's API level.
  final int sdkInt;

  /// The archive's `qvac/profile.json`: its name, SDK version, capabilities
  /// and the add-on versions it was built with.
  final Map<String, Object?> profile;

  /// `aio`, `assistant`, `llm`, `speech`, `vision`, `media` or `robotics`.
  String get profileName => profile['name'] as String? ?? 'unknown';

  /// The QVAC SDK the worker was built from.
  String get sdkVersion => profile['sdkVersion'] as String? ?? 'unknown';

  /// What this profile's worker can do, such as `LLM` and `EMBEDDINGS`.
  List<String> get capabilities => [for (final c in profile['capabilities'] as List? ?? const []) '$c'];
}

/// The QVAC worker inside this Android app, on Bare Kit, as a
/// [QvacTransport] for [QvacClient].
///
/// The worker, its add-ons and Bare Kit come from Tether's own Android
/// archive (`io.tether:qvac-sdk-android*`), started by the harness bare-stow
/// generated for it. The plugin's Kotlin side only moves the worker's IPC
/// bytes; the `bare-rpc` session ([RpcClient]) and every call run here in
/// Dart, the same code as on desktop.
///
/// One worker per app at a time. The plugin refuses to start one below
/// Android 10 (API 29), in a process that is not 64-bit ARM, or on an
/// emulator (`UNSUPPORTED_DEVICE`): `connectQvac` then throws
/// [QvacNotSupportedException] with that reason. It never uses a server.
class QvacAndroidWorker implements QvacTransport {
  QvacAndroidWorker._(this._id, this._rpc, this.runtime);

  static const MethodChannel _control = MethodChannel('qvac_flutter/worker');
  static const BasicMessageChannel<ByteData?> _ipc = BasicMessageChannel<ByteData?>('qvac_flutter/ipc', BinaryCodec());

  // Where the worker's bytes go: the session being started, then the worker.
  static RpcClient? _target;
  static QvacAndroidWorker? _current;

  final int _id;
  final RpcClient _rpc;
  final QvacAndroidRuntime runtime;
  late final RpcJsonTransport _json = RpcJsonTransport(_rpc);
  final Completer<void> _lost = Completer<void>();
  AppLifecycleListener? _lifecycle;
  bool _closing = false;
  int? _exitCode;

  /// Completes when the worker goes away without [close] being called.
  Future<void> get lost => _lost.future;

  /// The exit code the worker reported, once it has exited.
  int? get exitCode => _exitCode;

  /// Starts the worker and waits until it has applied its configuration.
  ///
  /// [config] is the SDK's runtime config, sent in `__init_config` as on
  /// desktop. [homeDir] defaults to the app's files folder. With
  /// [suspendInBackground], the worker is suspended when the app is hidden
  /// (after Bare Kit's linger of 30 s) and resumed when it is shown again.
  /// [memoryLimitBytes] caps each JavaScript heap; 0 lets Bare Kit choose.
  static Future<QvacAndroidWorker> start({
    Map<String, Object?> config = const {},
    String? homeDir,
    String appName = 'qvac_flutter',
    Duration startTimeout = const Duration(seconds: 60),
    Duration grace = const Duration(seconds: 10),
    int memoryLimitBytes = 0,
    bool suspendInBackground = true,
  }) async {
    WidgetsFlutterBinding.ensureInitialized();
    if (_current != null) {
      throw QvacWorkerException.plain('ALREADY_RUNNING');
    }
    final rpc = RpcClient((frame) => unawaited(_ipc.send(ByteData.sublistView(frame))));
    _ipc.setMessageHandler((data) async {
      if (data != null) _target?.receive(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      return null;
    });
    _control.setMethodCallHandler(_onCall);
    _target = rpc;

    final Map<Object?, Object?> reply;
    try {
      reply =
          await _control.invokeMapMethod<Object?, Object?>('start', {
            'startTimeoutMs': startTimeout.inMilliseconds,
            'graceMs': grace.inMilliseconds,
            'memoryLimitBytes': memoryLimitBytes,
          }) ??
          const {};
    } on PlatformException catch (e) {
      _target = null;
      // The plugin's message is already a plain sentence; its technical reason
      // comes in `details`.
      throw QvacWorkerException(
        e.message ?? plainErrorMessage(e.code) ?? plainErrorMessage('WORKER_EXITED')!,
        code: e.code,
        details: {'reason': ?e.details},
      );
    } on MissingPluginException {
      _target = null;
      throw QvacWorkerException.plain(
        'RUNTIME_NOT_FOUND',
        details: const {'reason': 'the qvac_flutter Android plugin is not registered in this app'},
      );
    }

    final runtime = QvacAndroidRuntime.fromMap(reply);
    final worker = QvacAndroidWorker._(reply['id'] as int? ?? 0, rpc, runtime);
    _current = worker;
    try {
      final configured = await worker._json
          .call({
            'type': '__init_config',
            'homeDir': homeDir ?? runtime.homeDir,
            // As QVAC's Kotlin transport sends it, so the worker applies its
            // per-device defaults.
            'runtimeContext': {
              'platform': 'android',
              'deviceBrand': runtime.deviceBrand,
              'deviceModel': runtime.deviceModel,
            },
            'config': {'appName': appName, ...config},
          })
          .timeout(startTimeout);
      if (configured['success'] != true) {
        await worker.close();
        throw QvacWorkerException.plain('SET_CONFIG_FAILED', details: configured);
      }
    } on TimeoutException {
      await worker.close();
      throw QvacWorkerException.plain('WORKER_TIMEOUT', details: const {'reason': 'did not apply its config in time'});
    } on RpcException catch (e) {
      await worker.close();
      throw QvacWorkerException.plain(
        'WORKER_EXITED',
        details: {'reason': 'failed while applying its config: ${e.detail}', 'rpcCode': e.code},
        exitCode: worker._exitCode,
      );
    }
    if (suspendInBackground) {
      worker._lifecycle = AppLifecycleListener(
        onHide: () => unawaited(worker.suspend()),
        onShow: () => unawaited(worker.resume()),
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

  /// Suspends the worker: it keeps running for [linger], then idles.
  Future<void> suspend({Duration linger = const Duration(seconds: 30)}) async {
    if (_closing || _lost.isCompleted) return;
    await _control.invokeMethod<void>('suspend', {'lingerMs': linger.inMilliseconds});
  }

  /// Resumes a suspended worker.
  Future<void> resume() async {
    if (_closing || _lost.isCompleted) return;
    await _control.invokeMethod<void>('resume');
  }

  /// Asks the worker to stop, gives it the grace period to unload its
  /// engines, then kills it.
  @override
  Future<void> close() async {
    if (_closing) return;
    _closing = true;
    _lifecycle?.dispose();
    _lifecycle = null;
    _rpc.close(const RpcException('Client closed', 'CHANNEL_CLOSED'));
    try {
      _exitCode ??= await _control.invokeMethod<int>('stop');
    } on PlatformException {
      // Already gone.
    } on MissingPluginException {
      // No plugin, no worker.
    }
    _release();
  }

  void _release() {
    if (!identical(_current, this)) return;
    _current = null;
    _target = null;
  }

  static Future<Object?> _onCall(MethodCall call) async {
    if (call.method != 'exited') return null;
    final args = call.arguments as Map<Object?, Object?>? ?? const {};
    final worker = _current;
    // A late report from a worker that was already stopped is not this one's.
    if (worker == null || args['id'] != worker._id) return null;
    worker._onExit(args['code'] as int?, args['message'] as String?);
    return null;
  }

  void _onExit(int? code, String? message) {
    _exitCode = code;
    _lifecycle?.dispose();
    _lifecycle = null;
    _release();
    if (_closing || _lost.isCompleted) return;
    _rpc.close(RpcException('Worker exited (code $code)${message == null ? '' : ': $message'}', 'WORKER_CRASHED'));
    _lost.complete();
  }
}
