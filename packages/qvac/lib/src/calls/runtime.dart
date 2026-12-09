import 'dart:async';

import '../client.dart' show newRequestId;
import '../errors.dart';
import '../generated/api.g.dart';
import '../models.dart';
import '../run.dart';
import 'common.dart';

/// Runtime calls of `@qvac/sdk` 0.26.0: what is loaded and what the device
/// has, the worker's log, pausing it, its storage, peer-to-peer model
/// offload, and plugin handlers.
mixin QvacRuntimeCalls {
  /// The generated calls this mixin is built on.
  QvacApi get api;

  /// What the worker knows about a loaded model: its type, the calls it
  /// answers, when it was loaded and, for chat models, its fit check.
  Future<LoadedModelInfo> getLoadedModelInfo({required String modelId}) async {
    final reply = expectReply(await api.getLoadedModelInfo(modelId: modelId), 'getLoadedModelInfo');
    return LoadedModelInfo(asMap(reply['info']) ?? (throw invalidReply('getLoadedModelInfo has no info', reply)));
  }

  /// Each capability contract this worker answers, by id and major version,
  /// with the operations it covers fully and in part.
  Future<List<RuntimeCapability>> getRuntimeCapabilities() async {
    final reply = expectReply(await api.getRuntimeCapabilities(), 'getRuntimeCapabilities');
    return [
      for (final c in asList(reply['capabilities']))
        RuntimeCapability(asMap(c) ?? (throw invalidReply('a capability is not an object', reply))),
    ];
  }

  /// The device's CPU, memory and GPUs as the worker sees them; with
  /// [sample] also how busy they are now. Each value says whether it was
  /// read, and why not when it was not.
  Future<SystemResources> getSystemResources({bool? sample}) async =>
      SystemResources(expectReply(await api.getSystemResources(sample: sample), 'getSystemResources'));

  /// The worker's log lines for [id], as they are written: a model id,
  /// [sdkLogId] for the SDK's own lines, or [sdkAllLogId] for every line.
  /// Cancel the subscription to stop.
  Stream<QvacLogMessage> loggingStream({required String id}) =>
      api.loggingStream(id: id).map((frame) => QvacLogMessage(expectReply(frame, 'loggingStream')));

  /// Whether the worker is active, or pausing, paused or resuming.
  Future<LifecycleState> state() async {
    final reply = expectReply(await api.state(), 'state');
    final name = asString(reply['state']);
    return LifecycleState.values.firstWhere(
      (s) => s.name == name,
      orElse: () => throw invalidReply('unknown state $name', reply),
    );
  }

  /// Pauses the worker, as an app does when it goes to the background:
  /// peer-to-peer downloads stall, inference already running finishes, and
  /// other calls fail with code `LIFECYCLE_OPERATION_BLOCKED` until [resume].
  Future<void> suspend() async => expectReply(await api.suspend(), 'suspend');

  /// Resumes a worker paused by [suspend].
  Future<void> resume() async => expectReply(await api.resume(), 'resume');

  /// Deletes saved caches; pass exactly one of: [all] (every cache), [auto]
  /// (only the automatic ones no request uses), [kvCacheKey] (one named
  /// cache, or only its [modelId] part), or [modelSrc] (a `registry://`
  /// model's files for this app, once no app links them).
  Future<void> deleteCache({
    bool all = false,
    bool auto = false,
    String? kvCacheKey,
    String? modelId,
    String? modelSrc,
  }) async {
    final chosen = [all, auto, kvCacheKey != null, modelSrc != null].where((x) => x).length;
    if (chosen != 1) throw ArgumentError('Pass exactly one of all, auto, kvCacheKey or modelSrc');
    final reply = await api.deleteCache(
      all: all ? true : null,
      auto: auto ? true : null,
      kvCacheKey: kvCacheKey,
      modelId: kvCacheKey == null ? null : modelId,
      modelSrc: modelSrc,
    );
    if (reply['success'] != true) throw QvacException.plain('DELETE_CACHE_FAILED', details: reply);
  }

  /// Lists the apps and models in QVAC's shared model store, or cleans it.
  /// [action] is `list` (the default), `removeApp` ([appName]), `removeModel`
  /// ([model], optionally [modelsDir]) or `removePartials`. [force] also acts
  /// on running apps; a model a process has loaded is never removed.
  Future<StorageReport> cleanupStorage({
    String action = 'list',
    String? appName,
    String? model,
    String? modelsDir,
    bool? force,
  }) async {
    final reply = await api.cleanupStorage(
      action: action,
      appName: appName,
      model: model,
      modelsDir: modelsDir,
      force: force,
    );
    if (reply['success'] != true) throw QvacException.plain('CLEANUP_STORAGE_FAILED', details: reply);
    return StorageReport(reply);
  }

  /// Shares this device's compute with other QVAC devices: starts a llama.cpp
  /// RPC server on [host] (loopback by default) and [port], on [device], and
  /// announces it on [discoveryTopic] when given (that reaches the network).
  /// [requestId] is what `cancel(requestId: ...)` takes.
  Future<RpcServerInfo> startRpcServer({
    String? host,
    int? port,
    Object? device,
    bool? cache,
    int? threads,
    bool? expectRdma,
    bool? allowNonLoopbackHost,
    String? discoveryTopic,
    String? requestId,
  }) async {
    final reply = expectReply(
      await api.startRpcServer(
        host: host,
        port: port,
        device: device,
        cache: cache,
        threads: threads,
        expectRdma: expectRdma,
        allowNonLoopbackHost: allowNonLoopbackHost,
        discoveryTopic: discoveryTopic,
        requestId: requestId ?? newRequestId(),
      ),
      'startRpcServer',
    );
    return RpcServerInfo(
      serverId: asString(reply['serverId']) ?? (throw invalidReply('startRpcServer has no server id', reply)),
      url: asString(reply['url']) ?? '',
      rdmaCapable: asBool(reply['rdmaCapable']) ?? false,
    );
  }

  /// Stops a server started by [startRpcServer].
  Future<void> stopRpcServer({required String serverId}) async =>
      expectReply(await api.stopRpcServer(serverId: serverId), 'stopRpcServer');

  /// Looks for RPC servers announced on [topic] for [timeoutMs]. This asks
  /// the peer-to-peer network, so it leaves the device. [requestId] is what
  /// `cancel(requestId: ...)` takes.
  Future<List<RpcServerCandidate>> discoverRpcServers({
    required String topic,
    int? timeoutMs,
    String? requestId,
  }) async {
    final reply = expectReply(
      await api.discoverRpcServers(topic: topic, timeoutMs: timeoutMs, requestId: requestId ?? newRequestId()),
      'discoverRpcServers',
    );
    return [for (final s in asList(reply['servers'])) RpcServerCandidate(asMap(s) ?? const {})];
  }

  /// Calls [handler] of the plugin that owns [modelId] with [params], and
  /// returns its answer as [T] (the JS `invokePlugin<T>`): a JSON value, so
  /// a `Map<String, Object?>`, `List<Object?>`, `String`, `num`, `bool` or
  /// null. `getLoadedModelInfo(...).handlers` lists a model's handlers; a
  /// built-in one takes its contract request, `type` included, such as
  /// `{'type': 'calcTokens', 'modelId': id, 'text': 'Hello'}`. [requestId] is
  /// what `cancel(requestId: ...)` takes.
  Future<T> invokePlugin<T>({
    required String modelId,
    required String handler,
    Object? params,
    String? requestId,
  }) async {
    final reply = expectReply(
      await api.pluginInvoke(
        modelId: modelId,
        handler: handler,
        params: params ?? const <String, Object?>{},
        requestId: requestId ?? newRequestId(),
      ),
      'pluginInvoke',
    );
    return _as<T>(reply['result'], reply);
  }

  /// The stream form of [invokePlugin]: each piece [handler] sends, as [T].
  /// Cancelling the subscription stops it in the worker.
  Stream<T> invokePluginStream<T>({
    required String modelId,
    required String handler,
    Object? params,
    String? requestId,
  }) {
    final id = requestId ?? newRequestId();
    return QvacRun<T, void>(
      requestId: id,
      open: () => api.pluginInvokeStream(
        modelId: modelId,
        handler: handler,
        params: params ?? const <String, Object?>{},
        requestId: id,
      ),
      read: (frame, emit) {
        expectReply(frame, 'pluginInvokeStream');
        if (frame['done'] == true) return true;
        emit(_as<T>(frame['result'], frame));
        return false;
      },
      finish: () {},
    );
  }
}

/// The log id of the SDK's own lines in [QvacRuntimeCalls.loggingStream],
/// the JS `SDK_LOG_ID`.
const sdkLogId = '__engine__';

/// The log id that receives every line, the JS `SDK_ALL_LOG_ID`.
const sdkAllLogId = '__all__';

T _as<T>(Object? value, Map<String, Object?> reply) {
  if (value is T) return value;
  throw invalidReply('the plugin answered ${value.runtimeType}, not $T', reply);
}

// ------------------------------------------------------------------ types

/// What the worker knows about a loaded model, the JS `LoadedModelInfo`.
class LoadedModelInfo {
  const LoadedModelInfo(this.raw);
  final Map<String, Object?> raw;

  String get modelId => asString(raw['modelId']) ?? '';

  /// The canonical engine, such as `llamacpp-completion`.
  String get modelType => asString(raw['modelType']) ?? '';

  /// The calls this model answers, such as `completionStream`.
  List<String> get handlers => asStrings(raw['handlers']);
  String? get displayName => asString(raw['displayName']);
  String? get addonPackage => asString(raw['addonPackage']);
  String? get name => asString(raw['name']);
  String? get path => asString(raw['path']);

  /// The tool-call format the model speaks, such as `hermes`.
  String? get toolDialect => asString(raw['toolDialect']);

  /// How many sessions hold this model.
  int? get leaseCount => asInt(raw['leaseCount']);

  /// When it was loaded, when the worker says.
  DateTime? get loadedAt => switch (raw['loadedAt']) {
    final num ms => DateTime.fromMillisecondsSinceEpoch(ms.toInt()),
    final String s => DateTime.tryParse(s),
    _ => null,
  };

  /// The fit check made when it loaded, for chat models.
  ModelFit? get fitProbe => asMap(raw['fitProbe']) == null ? null : ModelFit(asMap(raw['fitProbe'])!);
}

/// One capability contract the worker answers, the JS `RuntimeCapability`.
class RuntimeCapability {
  const RuntimeCapability(this.raw);
  final Map<String, Object?> raw;

  /// Such as `completion` or `transcription` (`QvacCapabilityId`).
  String get id => asString(raw['id']) ?? '';
  int get version => asInt(raw['version']) ?? 0;
  List<String> get operations => asStrings(raw['operations']);

  /// Operations answered only in part.
  List<String> get partialOperations => asStrings(raw['partialOperations']);

  @override
  String toString() => 'RuntimeCapability($id v$version)';
}

/// One value the worker read about the device, or why it could not.
class ResourceValue<T> {
  ResourceValue._(this.status, this.value, this.reason, this.source, this.scope);

  factory ResourceValue.parse(Object? json, T? Function(Object? value) read) {
    final m = asMap(json) ?? const {};
    final status = asString(m['status']) ?? 'unavailable';
    final provenance = asMap(m['provenance']);
    return ResourceValue._(
      status,
      status == 'supported' ? read(m['value']) : null,
      asString(m['reason']),
      asString(provenance?['source']),
      asString(provenance?['scope']),
    );
  }

  /// `supported`, `unavailable`, `unverified` or `failed`.
  final String status;

  /// The value, when [status] is `supported`.
  final T? value;

  /// Why there is no value, when the worker says.
  final String? reason;

  /// Where the value was read from.
  final String? source;

  /// `system`, `process`, `device`, `budget` or `shared-system`.
  final String? scope;

  bool get isSupported => status == 'supported';

  @override
  String toString() => isSupported ? '$value' : '$status${reason == null ? '' : ' ($reason)'}';
}

ResourceValue<String> _text(Object? j) => ResourceValue.parse(j, asString);
ResourceValue<int> _whole(Object? j) => ResourceValue.parse(j, asInt);
ResourceValue<double> _number(Object? j) => ResourceValue.parse(j, asDouble);
ResourceValue<bool> _flag(Object? j) => ResourceValue.parse(j, asBool);

/// The device's processor.
class CpuInfo {
  CpuInfo(Map<String, Object?> raw)
    : name = _text(raw['name']),
      vendor = _text(raw['vendor']),
      architecture = _whole(raw['architecture']),
      physicalCores = _whole(raw['physicalCores']),
      logicalCores = _whole(raw['logicalCores']),
      performanceCores = _whole(raw['performanceCores']),
      efficiencyCores = _whole(raw['efficiencyCores']),
      frequencyHz = _number(raw['frequencyHz']),
      cacheLineBytes = _whole(raw['cacheLineBytes']);

  final ResourceValue<String> name;
  final ResourceValue<String> vendor;
  final ResourceValue<int> architecture;
  final ResourceValue<int> physicalCores;
  final ResourceValue<int> logicalCores;
  final ResourceValue<int> performanceCores;
  final ResourceValue<int> efficiencyCores;
  final ResourceValue<double> frequencyHz;
  final ResourceValue<int> cacheLineBytes;
}

/// One graphics processor.
class GpuInfo {
  GpuInfo(Map<String, Object?> raw)
    : id = asString(raw['id']) ?? '',
      name = _text(raw['name']),
      vendor = _text(raw['vendor']),
      type = _whole(raw['type']),
      driverName = _text(raw['driverName']),
      driverVersion = _text(raw['driverVersion']),
      drivers = {for (final MapEntry(:key, :value) in (asMap(raw['drivers']) ?? const {}).entries) key: _flag(value)},
      unifiedMemory = _flag(raw['unifiedMemory']),
      memoryTotalBytes = _number(raw['memoryTotalBytes']),
      dedicatedMemoryTotalBytes = _number(raw['dedicatedMemoryTotalBytes']);

  final String id;
  final ResourceValue<String> name;
  final ResourceValue<String> vendor;
  final ResourceValue<int> type;
  final ResourceValue<String> driverName;
  final ResourceValue<String> driverVersion;

  /// Whether each graphics API (`metal`, `vulkan`, `cuda`, ...) works here.
  final Map<String, ResourceValue<bool>> drivers;
  final ResourceValue<bool> unifiedMemory;
  final ResourceValue<double> memoryTotalBytes;
  final ResourceValue<double> dedicatedMemoryTotalBytes;
}

/// How busy one graphics processor is now.
class GpuSample {
  GpuSample(Map<String, Object?> raw)
    : id = asString(raw['id']) ?? '',
      compute = _number(raw['compute']),
      encode = _number(raw['encode']),
      decode = _number(raw['decode']),
      memoryUsedBytes = _number(raw['memoryUsedBytes']),
      memoryTotalBytes = _number(raw['memoryTotalBytes']),
      dedicatedMemoryUsedBytes = _number(raw['dedicatedMemoryUsedBytes']),
      powerWatts = _number(raw['powerWatts']),
      temperatureCelsius = _number(raw['temperatureCelsius']);

  final String id;
  final ResourceValue<double> compute;
  final ResourceValue<double> encode;
  final ResourceValue<double> decode;
  final ResourceValue<double> memoryUsedBytes;
  final ResourceValue<double> memoryTotalBytes;
  final ResourceValue<double> dedicatedMemoryUsedBytes;
  final ResourceValue<double> powerWatts;
  final ResourceValue<double> temperatureCelsius;
}

/// How busy the device is at one moment.
class ResourceSample {
  ResourceSample(Map<String, Object?> raw)
    : sampledAt = DateTime.fromMillisecondsSinceEpoch(asInt(raw['sampledAt']) ?? 0),
      cpu = _number(raw['cpu']),
      memoryUsedBytes = _number(asMap(raw['memory'])?['usedBytes']),
      memoryTotalBytes = _number(asMap(raw['memory'])?['totalBytes']),
      processUsedBytes = _number(asMap(raw['memory'])?['processUsedBytes']),
      processAvailableBytes = _number(asMap(raw['memory'])?['processAvailableBytes']),
      gpus = ResourceValue.parse(raw['gpus'], (v) => [for (final g in asList(v)) GpuSample(asMap(g) ?? const {})]);

  final DateTime sampledAt;

  /// The share of the processor in use.
  final ResourceValue<double> cpu;
  final ResourceValue<double> memoryUsedBytes;
  final ResourceValue<double> memoryTotalBytes;
  final ResourceValue<double> processUsedBytes;
  final ResourceValue<double> processAvailableBytes;
  final ResourceValue<List<GpuSample>> gpus;
}

/// The device as the worker sees it, the JS `SystemResources`.
class SystemResources {
  SystemResources(Map<String, Object?> reply)
    : cpu = ResourceValue.parse(asMap(reply['capabilities'])?['cpu'], (v) => CpuInfo(asMap(v) ?? const {})),
      memoryTotalBytes = _number(asMap(asMap(reply['capabilities'])?['memory'])?['totalBytes']),
      gpus = ResourceValue.parse(
        asMap(reply['capabilities'])?['gpus'],
        (v) => [for (final g in asList(v)) GpuInfo(asMap(g) ?? const {})],
      ),
      sample = asMap(reply['sample']) == null ? null : ResourceSample(asMap(reply['sample'])!);

  final ResourceValue<CpuInfo> cpu;
  final ResourceValue<double> memoryTotalBytes;
  final ResourceValue<List<GpuInfo>> gpus;

  /// How busy the device is, when asked for with `sample: true`.
  final ResourceSample? sample;
}

/// One line of the worker's log, the JS `LoggingStreamResponse`.
class QvacLogMessage {
  const QvacLogMessage(this.raw);
  final Map<String, Object?> raw;

  /// The id the stream was opened for.
  String get id => asString(raw['id']) ?? '';

  /// `error`, `warn`, `info` or `debug`.
  String get level => asString(raw['level']) ?? '';
  String get namespace => asString(raw['namespace']) ?? '';
  String get message => asString(raw['message']) ?? '';
  DateTime get timestamp => DateTime.fromMillisecondsSinceEpoch(asInt(raw['timestamp']) ?? 0);

  @override
  String toString() => '[$level] $namespace: $message';
}

/// Where the worker is in its pause cycle, the JS `LifecycleState`.
enum LifecycleState { active, suspending, suspended, resuming }

/// One model an app keeps in QVAC's model store.
class StorageModel {
  const StorageModel(this.raw);
  final Map<String, Object?> raw;

  String get model => asString(raw['model']) ?? '';
  int get bytes => asInt(raw['bytes']) ?? 0;
  String? get modelsDir => asString(raw['modelsDir']);
}

/// One app that uses QVAC's model store.
class StorageApp {
  const StorageApp(this.raw);
  final Map<String, Object?> raw;

  String get appName => asString(raw['appName']) ?? '';
  String get folder => asString(raw['folder']) ?? '';
  bool get running => asBool(raw['running']) ?? false;

  /// True for the app that asked.
  bool get current => asBool(raw['current']) ?? false;
  DateTime? get lastRunAt => DateTime.tryParse(asString(raw['lastRunAt']) ?? '');
  List<StorageModel> get models => [for (final m in asList(raw['models'])) StorageModel(asMap(m) ?? const {})];
}

/// Something `cleanupStorage` left alone, and why: `running`, `in-use` or
/// `downloading`.
class StorageSkip {
  const StorageSkip(this.raw);
  final Map<String, Object?> raw;

  String get reason => asString(raw['reason']) ?? '';
  String? get appName => asString(raw['appName']);
  String? get model => asString(raw['model']);
}

/// QVAC's model store after a `cleanupStorage` call.
class StorageReport {
  const StorageReport(this.raw);
  final Map<String, Object?> raw;

  List<StorageApp> get apps => [for (final a in asList(raw['apps'])) StorageApp(asMap(a) ?? const {})];

  /// Models no app links any more.
  List<StorageModel> get unlinked => [for (final m in asList(raw['unlinked'])) StorageModel(asMap(m) ?? const {})];

  /// What this call removed.
  List<String> get removed => asStrings(raw['removed']);
  List<StorageSkip> get skipped => [for (final s in asList(raw['skipped'])) StorageSkip(asMap(s) ?? const {})];

  /// Partial downloads removed.
  int get partials => asInt(raw['partials']) ?? 0;
}

/// A server [QvacRuntimeCalls.startRpcServer] started, the JS `RpcServerInfo`.
class RpcServerInfo {
  const RpcServerInfo({required this.serverId, required this.url, required this.rdmaCapable});
  final String serverId;

  /// Where other devices reach it, such as `127.0.0.1:50052`.
  final String url;
  final bool rdmaCapable;
}

/// One compute device an RPC server offers.
class RpcDevice {
  const RpcDevice(this.raw);
  final Map<String, Object?> raw;

  int get index => asInt(raw['index']) ?? 0;
  int get freeMemory => asInt(raw['freeMemory']) ?? 0;
  int get totalMemory => asInt(raw['totalMemory']) ?? 0;
}

/// A server [QvacRuntimeCalls.discoverRpcServers] found, the JS
/// `RpcServerCandidate`.
class RpcServerCandidate {
  const RpcServerCandidate(this.raw);
  final Map<String, Object?> raw;

  String get url => asString(raw['url']) ?? '';
  bool get rdmaAvailable => asBool(raw['rdmaAvailable']) ?? false;
  List<RpcDevice> get devices => [for (final d in asList(raw['devices'])) RpcDevice(asMap(d) ?? const {})];
}
