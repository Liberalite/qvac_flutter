import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:qvac/qvac.dart';

/// What the plugin's native side (Kotlin on Android, Swift on iOS) reports
/// about the worker it started.
class QvacMobileRuntime {
  const QvacMobileRuntime({
    required this.homeDir,
    required this.deviceBrand,
    required this.deviceModel,
    this.platform = 'android',
    this.sdkInt = 0,
    this.osVersion,
    this.profile = const {},
  });

  factory QvacMobileRuntime.fromMap(Map<Object?, Object?> m) {
    final text = m['profile'];
    Map<String, Object?> profile = const {};
    if (text is String) {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, Object?>) profile = decoded;
    }
    return QvacMobileRuntime(
      // The Kotlin side predates iOS and names no platform.
      platform: m['platform'] as String? ?? 'android',
      homeDir: m['homeDir'] as String? ?? '',
      deviceBrand: m['deviceBrand'] as String? ?? '',
      deviceModel: m['deviceModel'] as String? ?? '',
      sdkInt: m['sdkInt'] as int? ?? 0,
      osVersion: m['osVersion'] as String?,
      profile: profile,
    );
  }

  /// `android` or `ios`.
  final String platform;

  /// The folder the worker keeps models in, under `.qvac`: the app's files
  /// folder on Android; on iOS `Application Support/qvac`, which stays out of
  /// iCloud and computer backups.
  final String homeDir;
  final String deviceBrand;

  /// Such as `Pixel 8a`, or on iOS the machine name, such as `iPhone12,1`.
  final String deviceModel;

  /// Android: the phone's API level.
  final int sdkInt;

  /// iOS: its version, such as `17.4`.
  final String? osVersion;

  /// What the worker was built with: its name, SDK version, capabilities and
  /// add-ons (the archive's `qvac/profile.json` on Android; written by
  /// `install_ios_runtime` on iOS).
  final Map<String, Object?> profile;

  /// The runtime context `__init_config` carries, as QVAC's own clients send
  /// it: its Kotlin transport on Android; on iOS its Expo client, whose
  /// `react-native` runtime turns on the worker's phone limits (a 512 MB
  /// prompt cache in place of 4 GB, no multi-GPU settings).
  Map<String, Object?> get runtimeContext => {
    if (platform == 'ios') 'runtime': 'react-native',
    'platform': platform,
    'deviceBrand': deviceBrand,
    'deviceModel': deviceModel,
  };

  /// `aio`, `assistant`, `llm`, `speech`, `vision`, `media` or `robotics`.
  String get profileName => profile['name'] as String? ?? 'unknown';

  /// The QVAC SDK the worker was built from.
  String get sdkVersion => profile['sdkVersion'] as String? ?? 'unknown';

  /// What this profile's worker can do, such as `LLM` and `EMBEDDINGS`.
  List<String> get capabilities => [for (final c in profile['capabilities'] as List? ?? const []) '$c'];
}

/// Earlier name of [QvacMobileRuntime].
@Deprecated('Use QvacMobileRuntime')
typedef QvacAndroidRuntime = QvacMobileRuntime;

/// Earlier name of [QvacMobileWorker].
@Deprecated('Use QvacMobileWorker')
typedef QvacAndroidWorker = QvacMobileWorker;

/// The QVAC worker inside this Android or iOS app, on Bare Kit, as a
/// [QvacTransport] for [QvacClient].
///
/// On Android the worker, its add-ons and Bare Kit come from Tether's own
/// archive (`io.tether:qvac-sdk-android*`); on iOS from the Swift package
/// `dart run qvac:install_ios_runtime` builds with QVAC's bundler, on
/// JavaScriptCore. Both start through the harness bare-stow generated for
/// the worker. The plugin's native side only moves the worker's IPC bytes;
/// the `bare-rpc` session ([RpcClient]) and every call run here in Dart, the
/// same code as on desktop.
///
/// One worker per app at a time. The plugin refuses to start one below
/// Android 10 (API 29), in a process that is not 64-bit ARM, on an emulator,
/// below iOS 17, or on the iOS Simulator unless [start] gets
/// `allowSimulator` (`UNSUPPORTED_DEVICE`): `connectQvac` then throws
/// [QvacNotSupportedException] with that reason. It never uses a server.
class QvacMobileWorker implements QvacTransport {
  QvacMobileWorker._(this._id, this._rpc, this.runtime);

  static const MethodChannel _control = MethodChannel('qvac_flutter/worker');
  static const BasicMessageChannel<ByteData?> _ipc = BasicMessageChannel<ByteData?>('qvac_flutter/ipc', BinaryCodec());

  // Where the worker's bytes go: the session being started, then the worker.
  static RpcClient? _target;
  static QvacMobileWorker? _current;

  final int _id;
  final RpcClient _rpc;
  final QvacMobileRuntime runtime;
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
  /// [allowSimulator] lets the iOS plugin start the worker on the iOS
  /// Simulator, where QVAC is untested.
  static Future<QvacMobileWorker> start({
    Map<String, Object?> config = const {},
    String? homeDir,
    String appName = 'qvac_flutter',
    Duration startTimeout = const Duration(seconds: 60),
    Duration grace = const Duration(seconds: 10),
    int memoryLimitBytes = 0,
    bool suspendInBackground = true,
    bool allowSimulator = false,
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
            'allowSimulator': allowSimulator,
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
        details: const {'reason': 'the qvac_flutter plugin is not registered in this app'},
      );
    }

    final runtime = QvacMobileRuntime.fromMap(reply);
    final worker = QvacMobileWorker._(reply['id'] as int? ?? 0, rpc, runtime);
    _current = worker;
    try {
      final configured = await worker._json
          .call({
            'type': '__init_config',
            'homeDir': homeDir ?? runtime.homeDir,
            // So the worker applies its per-device defaults.
            'runtimeContext': runtime.runtimeContext,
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
