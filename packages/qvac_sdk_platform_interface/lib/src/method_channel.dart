import 'dart:async';

import 'package:flutter/services.dart';

import 'platform.dart';

/// [QvacSdkPlatform] over platform channels, as the Kotlin (Android) and
/// Swift (iOS, macOS) sides of `qvac_sdk` answer them:
///
/// - `qvac_sdk/worker`, a method channel: `start`, `stop`, `suspend`,
///   `resume`; `exited` comes back from the native side.
/// - `qvac_sdk/ipc`, binary messages both ways: the worker's `bare-rpc`
///   bytes. One writer on the native side keeps Dart's frames in order.
/// - `qvac_sdk/files`, a method channel: `pick`, `reopen`, `release`.
///
/// It starts no worker process: [startProcessWorker] answers null.
class MethodChannelQvacSdk extends QvacSdkPlatform {
  /// The implementation over the three channels; the native platform
  /// packages extend it.
  MethodChannelQvacSdk();

  static const MethodChannel _control = MethodChannel('qvac_sdk/worker');
  static const BasicMessageChannel<ByteData?> _ipc = BasicMessageChannel<ByteData?>('qvac_sdk/ipc', BinaryCodec());
  static const MethodChannel _files = MethodChannel('qvac_sdk/files');

  @override
  Future<Map<Object?, Object?>> startPipe({
    required int startTimeoutMs,
    required int graceMs,
    required int memoryLimitBytes,
    required bool allowSimulator,
  }) async =>
      await _control.invokeMapMethod<Object?, Object?>('start', {
        'startTimeoutMs': startTimeoutMs,
        'graceMs': graceMs,
        'memoryLimitBytes': memoryLimitBytes,
        'allowSimulator': allowSimulator,
      }) ??
      const {};

  @override
  Future<int?> stopPipe() => _control.invokeMethod<int>('stop');

  @override
  Future<void> suspendPipe({required int lingerMs}) => _control.invokeMethod<void>('suspend', {'lingerMs': lingerMs});

  @override
  Future<void> resumePipe() => _control.invokeMethod<void>('resume');

  @override
  void writePipe(Uint8List bytes) => unawaited(_ipc.send(ByteData.sublistView(bytes)));

  @override
  void setPipeHandlers({
    required void Function(Uint8List bytes) onBytes,
    required void Function(int? id, int? code, String? message) onExit,
  }) {
    _ipc.setMessageHandler((data) async {
      if (data != null) onBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
      return null;
    });
    _control.setMethodCallHandler((call) async {
      if (call.method != 'exited') return null;
      final args = call.arguments as Map<Object?, Object?>? ?? const {};
      onExit(args['id'] as int?, args['code'] as int?, args['message'] as String?);
      return null;
    });
  }

  @override
  Future<Map<Object?, Object?>?> pickFile({List<String> extensions = const [], String? title}) =>
      _files.invokeMapMethod<Object?, Object?>('pick', {'extensions': extensions, 'title': ?title});

  @override
  Future<Map<Object?, Object?>> reopenFile(String bookmark) async =>
      await _files.invokeMapMethod<Object?, Object?>('reopen', {'bookmark': bookmark}) ?? const {};

  @override
  Future<void> releaseFile(String path) => _files.invokeMethod<void>('release', {'path': path});
}
