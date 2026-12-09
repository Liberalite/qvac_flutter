import 'dart:convert';
import 'dart:io';

import '../errors.dart';

/// The QVAC SDK version this package's protocol and contract were built from.
const String supportedSdkVersion = '0.26.0';

/// Where the QVAC worker lives on this machine. Either an installed
/// `@qvac/sdk` with its `node_modules` (a developer's machine), or a
/// self-contained folder made by `dart run qvac:bundle_runtime` (a shipped
/// app), see [QvacRuntime.bundled].
class QvacRuntime {
  /// An installed `@qvac/sdk`: the bridge script imports the SDK's worker and
  /// its Bare modules from [nodeModulesDir].
  const QvacRuntime({
    required this.bareExecutable,
    required String this.sdkDir,
    required String this.nodeModulesDir,
    this.workerBundle,
  }) : bridgeBundle = null;

  /// A self-contained runtime folder, the shape a shipped app carries, with
  /// no `node_modules`:
  ///
  ///     <dir>/bare                 the Bare CLI (bare.exe on Windows)
  ///     <dir>/bridge.bundle        the bridge, packed with bare-tcp and bare-env
  ///     <dir>/worker/index.bundle  the worker, made by the SDK's bundler
  ///     <dir>/worker/index.bundle.d/  every native add-on, the bridge's too
  ///
  /// `dart run qvac:bundle_runtime` writes it.
  QvacRuntime.bundled(String dir)
    : bareExecutable = _join(dir, Platform.isWindows ? 'bare.exe' : 'bare'),
      bridgeBundle = _join(dir, 'bridge.bundle'),
      workerBundle = _join(dir, 'worker/index.bundle'),
      sdkDir = null,
      nodeModulesDir = null;

  /// A worker made by the SDK's bundler (an `index.bundle` with its
  /// `index.bundle.d/` add-ons beside it). When set, the bridge runs this
  /// bundle instead of the installed SDK's worker.
  final String? workerBundle;

  /// The packed bridge of a [QvacRuntime.bundled] folder. When set, nothing is
  /// written to disk to start a worker.
  final String? bridgeBundle;

  /// The standard Bare CLI for this host.
  final String bareExecutable;

  /// The `@qvac/sdk` package folder; null in a [QvacRuntime.bundled] folder.
  final String? sdkDir;

  /// The `node_modules` folder the SDK and its Bare modules resolve from;
  /// null in a [QvacRuntime.bundled] folder.
  final String? nodeModulesDir;

  /// The default worker entry, with every built-in plugin.
  String get workerEntry => _join(_installed(sdkDir), 'dist/src/worker/index.js');

  /// The SDK's process shim, which runs a worker entry over any duplex stream.
  String get workerShim => _join(_installed(sdkDir), 'dist/src/worker/shim.js');

  String module(String name) => _join(_installed(nodeModulesDir), name);

  /// The SDK version: the installed SDK's package.json, or the version the
  /// bundler stamped into `worker/package.json`.
  String get sdkVersion {
    final sdk = sdkDir;
    final bundle = workerBundle;
    final (path, field) = sdk != null
        ? (_join(sdk, 'package.json'), 'version')
        : (_join(File(bundle!).parent.path, 'package.json'), 'qvacSdkVersion');
    final file = File(path);
    if (!file.existsSync()) return 'unknown';
    final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    return json[field] as String? ?? 'unknown';
  }

  /// Finds a runtime, in this order:
  ///  1. `QVAC_RUNTIME_DIR`, a [QvacRuntime.bundled] folder;
  ///  2. `QVAC_SDK_DIR` (an `@qvac/sdk` folder) and optional `QVAC_BARE_PATH`;
  ///  3. the folder the app carries, found from [executable] (default: this
  ///     process): `Contents/Resources/qvac` in a macOS app, `data/qvac`
  ///     beside a Windows or Linux app's executable;
  ///  4. a `node_modules/@qvac/sdk` in [searchFrom] or any parent folder;
  ///  5. `~/.qvac_sdk/runtime/node_modules/@qvac/sdk`, which
  ///     `dart run qvac:install_runtime` writes.
  static QvacRuntime locate({String? searchFrom, Map<String, String>? environment, String? executable}) {
    final env = environment ?? Platform.environment;

    // An explicit folder must be complete: falling back to another runtime
    // would hide a broken bundle.
    final runtimeDir = env['QVAC_RUNTIME_DIR'];
    if (runtimeDir != null && runtimeDir.isNotEmpty) {
      final rt = QvacRuntime.bundled(runtimeDir);
      final missing = rt.missingFiles;
      if (missing.isEmpty) return rt;
      throw QvacWorkerException.plain(
        'RUNTIME_NOT_FOUND',
        details: {
          'reason': 'QVAC_RUNTIME_DIR is not a complete runtime folder; make one with dart run qvac:bundle_runtime',
          'folder': runtimeDir,
          'missing': missing,
        },
      );
    }

    final looked = <String>[];
    final sdkFromEnv = env['QVAC_SDK_DIR'];
    if (sdkFromEnv != null && sdkFromEnv.isNotEmpty) {
      final rt = _installedAt(sdkFromEnv, env);
      if (rt != null) return rt;
      looked.add(sdkFromEnv);
    }

    final appDir = appBundledDir(executable ?? Platform.resolvedExecutable);
    if (appDir != null) {
      final rt = QvacRuntime.bundled(appDir);
      if (rt.missingFiles.isEmpty) return rt;
      looked.add(appDir);
    }

    final sdks = <String>[];
    var dir = Directory(searchFrom ?? Directory.current.path).absolute;
    while (true) {
      sdks.add(_join(dir.path, 'node_modules/@qvac/sdk'));
      final parent = dir.parent;
      if (parent.path == dir.path) break;
      dir = parent;
    }
    final home = env['HOME'] ?? env['USERPROFILE'];
    if (home != null) sdks.add(_join(home, '.qvac_sdk/runtime/node_modules/@qvac/sdk'));
    for (final sdk in sdks) {
      final rt = _installedAt(sdk, env);
      if (rt != null) return rt;
    }
    final candidates = [...looked, ...sdks];
    throw QvacWorkerException.plain(
      'RUNTIME_NOT_FOUND',
      details: {
        'reason':
            'run dart run qvac:install_runtime, or set QVAC_SDK_DIR to an installed @qvac/sdk@$supportedSdkVersion '
            '(and QVAC_BARE_PATH to a Bare executable), or QVAC_RUNTIME_DIR to a folder made by '
            'dart run qvac:bundle_runtime',
        'searched': candidates,
      },
    );
  }

  static QvacRuntime? _installedAt(String sdk, Map<String, String> env) {
    if (!File(_join(sdk, 'dist/src/worker/index.js')).existsSync()) return null;
    final nodeModules = _nodeModulesOf(sdk);
    final bare = env['QVAC_BARE_PATH'] ?? _bareIn(nodeModules);
    if (bare == null || !File(bare).existsSync()) return null;
    return QvacRuntime(bareExecutable: bare, sdkDir: sdk, nodeModulesDir: nodeModules);
  }

  /// The runtime folder an app carries, for the app whose main executable is
  /// [executable]: `Contents/Resources/qvac` in a macOS app, and `data/qvac`
  /// beside a Windows or Linux Flutter app's executable (next to its
  /// `data/flutter_assets`); null elsewhere.
  static String? appBundledDir(String executable) {
    // .../Name.app/Contents/MacOS/Name -> .../Name.app/Contents/Resources/qvac
    final exeDir = File(executable).parent;
    final contents = exeDir.parent;
    if (_name(exeDir.path) == 'MacOS' &&
        _name(contents.path) == 'Contents' &&
        _name(contents.parent.path).endsWith('.app')) {
      return _join(contents.path, 'Resources/qvac');
    }
    // .../bundle/name(.exe) -> .../bundle/data/qvac, in a Flutter app only.
    final data = _join(exeDir.path, 'data');
    return Directory(_join(data, 'flutter_assets')).existsSync() ? _join(data, 'qvac') : null;
  }

  /// The files of a [QvacRuntime.bundled] folder that are not there; empty for
  /// an installed runtime with its Bare.
  List<String> get missingFiles =>
      [bareExecutable, ?bridgeBundle, ?workerBundle].where((path) => !File(path).existsSync()).toList();

  static String _nodeModulesOf(String sdkDir) {
    // .../node_modules/@qvac/sdk -> .../node_modules
    var dir = Directory(sdkDir).absolute;
    while (true) {
      final name = dir.uri.pathSegments.lastWhere((s) => s.isNotEmpty, orElse: () => '');
      if (name == 'node_modules') return dir.path;
      final parent = dir.parent;
      if (parent.path == dir.path) return _join(sdkDir, 'node_modules');
      dir = parent;
    }
  }

  /// The standard Bare CLI from `bare-runtime`. Not `bare-sidecar`'s build:
  /// that embedder always opens descriptor 3 as `Bare.IPC` and exits when it
  /// closes, and Dart's `Process` cannot hand a child descriptor 3.
  static String? _bareIn(String nodeModules) {
    final exe = Platform.isWindows ? 'bare.exe' : 'bare';
    final path = _join(nodeModules, 'bare-runtime-${hostTriple()}/bin/$exe');
    return File(path).existsSync() ? path : null;
  }

  /// This host as Bare names it: `darwin-arm64`, `linux-x64`, `win32-x64`, ...
  static String hostTriple() {
    final os = Platform.isMacOS
        ? 'darwin'
        : Platform.isWindows
        ? 'win32'
        : Platform.isLinux
        ? 'linux'
        : Platform.operatingSystem;
    final version = Platform.version.toLowerCase();
    final arch = version.contains('arm64') || version.contains('aarch64') ? 'arm64' : 'x64';
    return '$os-$arch';
  }

  @override
  String toString() => sdkDir != null
      ? 'QvacRuntime(bare: $bareExecutable, sdk: $sdkDir)'
      : 'QvacRuntime.bundled(${File(bareExecutable).parent.path})';
}

/// [value] itself, for a runtime that has an installed SDK.
String _installed(String? value) =>
    value ?? (throw StateError('A bundled QVAC runtime has no SDK folder or node_modules'));

String _name(String path) => Uri.file(path).pathSegments.lastWhere((s) => s.isNotEmpty, orElse: () => '');

String _join(String a, String b) {
  final sep = Platform.pathSeparator;
  final tail = b.replaceAll('/', sep);
  return a.endsWith(sep) ? '$a$tail' : '$a$sep$tail';
}
