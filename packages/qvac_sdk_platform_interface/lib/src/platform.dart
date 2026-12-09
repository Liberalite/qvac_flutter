import 'dart:typed_data';

import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:qvac/qvac.dart' show QvacTransport;

import 'method_channel.dart';

/// What each platform package of `qvac_sdk` implements. Extend it (never
/// implement it) and set [instance] from the package's `registerWith`.
///
/// The worker runs either as a process of its own ([startProcessWorker],
/// macOS, Windows and Linux) or inside the app on Bare Kit, behind a byte
/// pipe: [startPipe] starts it, [writePipe] sends it bytes, the handlers
/// given to [setPipeHandlers] get its bytes and its exit, and [suspendPipe],
/// [resumePipe] and [stopPipe] follow the app (Android and iOS). `qvac_sdk`
/// runs the same `bare-rpc` client over either.
abstract class QvacSdkPlatform extends PlatformInterface {
  /// For subclasses: a platform package's implementation.
  QvacSdkPlatform() : super(token: _token);

  static final Object _token = Object();
  static QvacSdkPlatform _instance = MethodChannelQvacSdk();

  /// The implementation in use: [MethodChannelQvacSdk] until a platform
  /// package registers its own.
  static QvacSdkPlatform get instance => _instance;

  static set instance(QvacSdkPlatform instance) {
    PlatformInterface.verifyToken(instance, _token);
    _instance = instance;
  }

  // ------------------------------------------------- a worker process

  /// Starts the QVAC worker as a process of its own and returns its
  /// transport, or null when this platform runs the worker inside the app,
  /// behind the byte pipe. [onOutput] gets each line the process prints.
  Future<QvacTransport?> startProcessWorker({required String appName, void Function(String line)? onOutput}) async =>
      null;

  // ---------------------------------------------------- the byte pipe

  /// Starts the worker inside the app. Answers what the native side read:
  /// `id`, `platform`, `homeDir`, `deviceBrand`, `deviceModel`, `sdkInt`,
  /// `osVersion` and `profile` (JSON). A refusal is a `PlatformException`
  /// whose code is a QVAC error code, such as `UNSUPPORTED_DEVICE` (with the
  /// facts read in `details`) or `RUNTIME_NOT_FOUND`; with no native side
  /// it is a `MissingPluginException`.
  Future<Map<Object?, Object?>> startPipe({
    required int startTimeoutMs,
    required int graceMs,
    required int memoryLimitBytes,
    required bool allowSimulator,
  }) => throw UnimplementedError('startPipe() is not implemented on this platform.');

  /// Asks the worker to stop, kills it after the grace period, and answers
  /// its exit code.
  Future<int?> stopPipe() => throw UnimplementedError('stopPipe() is not implemented on this platform.');

  /// Suspends the worker; it keeps running for [lingerMs] first.
  Future<void> suspendPipe({required int lingerMs}) =>
      throw UnimplementedError('suspendPipe() is not implemented on this platform.');

  /// Resumes a suspended worker.
  Future<void> resumePipe() => throw UnimplementedError('resumePipe() is not implemented on this platform.');

  /// Sends [bytes] to the worker, in order with earlier writes.
  void writePipe(Uint8List bytes) => throw UnimplementedError('writePipe() is not implemented on this platform.');

  /// Where the worker's bytes ([onBytes]) and its exit report ([onExit]:
  /// the id [startPipe] answered, the exit code, a message) go from now on.
  void setPipeHandlers({
    required void Function(Uint8List bytes) onBytes,
    required void Function(int? id, int? code, String? message) onExit,
  }) => throw UnimplementedError('setPipeHandlers() is not implemented on this platform.');

  // ------------------------------------------------------------ files

  /// Shows the system's file picker for one file with one of [extensions]
  /// (any file when empty). Answers `path`, `name`, `size` and `bookmark`,
  /// or null when the user cancels.
  Future<Map<Object?, Object?>?> pickFile({List<String> extensions = const [], String? title}) =>
      throw UnimplementedError('pickFile() is not implemented on this platform.');

  /// Opens a file chosen on an earlier launch from its [bookmark]; answers
  /// as [pickFile] does. A file that moved or went away is a
  /// `PlatformException` with code `FILE_ACCESS_LOST`.
  Future<Map<Object?, Object?>> reopenFile(String bookmark) =>
      throw UnimplementedError('reopenFile() is not implemented on this platform.');

  /// Gives up the access [pickFile] or [reopenFile] started for [path].
  Future<void> releaseFile(String path) =>
      throw UnimplementedError('releaseFile() is not implemented on this platform.');
}
