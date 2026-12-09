import 'dart:convert';
import 'dart:io';

import '../errors.dart';

/// The QVAC SDK version this package's protocol and contract were built from.
const String supportedSdkVersion = '0.26.0';

/// Where the QVAC worker lives on this machine: a Bare executable and an
/// installed `@qvac/sdk` (with its `node_modules`, which hold the native
/// engines and the Bare modules the bridge imports).
class QvacRuntime {
  const QvacRuntime({
    required this.bareExecutable,
    required this.sdkDir,
    required this.nodeModulesDir,
    this.workerBundle,
  });

  /// A worker made by `qvac bundle sdk` (an `index.bundle` with its
  /// `index.bundle.d/` add-ons beside it). When set, the bridge runs this
  /// bundle instead of the installed SDK's worker: the shape a shipped app
  /// carries, with no `node_modules` of the SDK at all.
  final String? workerBundle;

  /// The `bare` binary, normally `bare-sidecar`'s prebuild for this host.
  final String bareExecutable;

  /// The `@qvac/sdk` package folder.
  final String sdkDir;

  /// The `node_modules` folder the SDK and its Bare modules resolve from.
  final String nodeModulesDir;

  /// The default worker entry, with every built-in plugin.
  String get workerEntry => _join(sdkDir, 'dist/src/worker/index.js');

  /// The SDK's process shim, which runs a worker entry over any duplex stream.
  String get workerShim => _join(sdkDir, 'dist/src/worker/shim.js');

  String module(String name) => _join(nodeModulesDir, name);

  /// The installed SDK's version, read from its package.json.
  String get sdkVersion {
    final json = jsonDecode(File(_join(sdkDir, 'package.json')).readAsStringSync()) as Map<String, Object?>;
    return json['version'] as String? ?? 'unknown';
  }

  /// Finds a runtime, in this order:
  ///  1. `QVAC_SDK_DIR` (an `@qvac/sdk` folder) and optional `QVAC_BARE_PATH`;
  ///  2. a `node_modules/@qvac/sdk` in [searchFrom] or any parent folder;
  ///  3. `~/.qvac_flutter/runtime/node_modules/@qvac/sdk`, which
  ///     `tool/install_runtime.sh` writes.
  static QvacRuntime locate({String? searchFrom, Map<String, String>? environment}) {
    final env = environment ?? Platform.environment;
    final candidates = <String>[];
    final fromEnv = env['QVAC_SDK_DIR'];
    if (fromEnv != null && fromEnv.isNotEmpty) candidates.add(fromEnv);
    var dir = Directory(searchFrom ?? Directory.current.path).absolute;
    while (true) {
      candidates.add(_join(dir.path, 'node_modules/@qvac/sdk'));
      final parent = dir.parent;
      if (parent.path == dir.path) break;
      dir = parent;
    }
    final home = env['HOME'] ?? env['USERPROFILE'];
    if (home != null) candidates.add(_join(home, '.qvac_flutter/runtime/node_modules/@qvac/sdk'));

    for (final sdk in candidates) {
      if (!File(_join(sdk, 'dist/src/worker/index.js')).existsSync()) continue;
      final nodeModules = _nodeModulesOf(sdk);
      final bare = env['QVAC_BARE_PATH'] ?? _bareIn(nodeModules);
      if (bare == null || !File(bare).existsSync()) continue;
      return QvacRuntime(bareExecutable: bare, sdkDir: sdk, nodeModulesDir: nodeModules);
    }
    throw QvacWorkerException(
      'No QVAC runtime found. Run tool/install_runtime.sh, or set QVAC_SDK_DIR to an installed '
      '@qvac/sdk@$supportedSdkVersion (and QVAC_BARE_PATH to a Bare executable). Looked in:\n'
      '${candidates.map((c) => '  $c').join('\n')}',
      code: 'RUNTIME_NOT_FOUND',
    );
  }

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
  String toString() => 'QvacRuntime(bare: $bareExecutable, sdk: $sdkDir)';
}

String _join(String a, String b) {
  final sep = Platform.pathSeparator;
  final tail = b.replaceAll('/', sep);
  return a.endsWith(sep) ? '$a$tail' : '$a$sep$tail';
}
