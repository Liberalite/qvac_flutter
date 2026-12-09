import 'dart:convert';
import 'dart:io';

import '../errors.dart';
import 'runtime.dart';

/// The npm packages of the QVAC runtime, at the exact versions this package
/// was checked with (see the repository's docs/SCAN.md).
const qvacRuntimePins = {
  '@qvac/sdk': supportedSdkVersion,
  'bare-runtime': '1.40.0',
  'bare-tcp': '2.6.1',
  'bare-env': '3.0.1',
};

/// The folder [installQvacRuntime] uses by default, `~/.qvac_sdk/runtime`,
/// where [QvacRuntime.locate] looks.
String defaultQvacRuntimeFolder() {
  final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? Directory.current.path;
  final sep = Platform.pathSeparator;
  return '$home$sep.qvac_sdk${sep}runtime';
}

/// Installs the pinned QVAC runtime from npm into [folder] (default
/// [defaultQvacRuntimeFolder]) and checks that its Bare runs. Needs Node.js
/// 22.21 or newer and npm on PATH, only to download; package install scripts
/// are skipped. npm's own output goes to this process's terminal.
Future<QvacRuntime> installQvacRuntime({String? folder}) async {
  final dir = Directory(folder ?? defaultQvacRuntimeFolder())..createSync(recursive: true);
  final manifest = File('${dir.path}${Platform.pathSeparator}package.json');
  if (!manifest.existsSync()) {
    manifest.writeAsStringSync(jsonEncode({'name': 'qvac-sdk-runtime', 'private': true}));
  }
  final Process npm;
  try {
    npm = await Process.start(
      'npm',
      [
        'install',
        '--save-exact',
        '--ignore-scripts',
        '--no-audit',
        '--no-fund',
        for (final e in qvacRuntimePins.entries) '${e.key}@${e.value}',
      ],
      workingDirectory: dir.path,
      runInShell: Platform.isWindows,
      mode: ProcessStartMode.inheritStdio,
    );
  } on ProcessException {
    throw QvacException(
      'Installing QVAC needs npm, which comes with Node.js 22.21 or newer. Install Node.js, then try again.',
      code: 'NPM_NOT_FOUND',
    );
  }
  if (await npm.exitCode != 0) {
    throw QvacException('npm could not install the QVAC runtime; its message is above.', code: 'INSTALL_FAILED');
  }
  final runtime = QvacRuntime.locate(searchFrom: dir.path, environment: const {});
  if (!Platform.isWindows) {
    // npm does not mark the platform binary executable with --ignore-scripts.
    await Process.run('chmod', ['+x', runtime.bareExecutable]);
  }
  final version = await Process.run(runtime.bareExecutable, ['--version']);
  if (version.exitCode != 0) {
    throw QvacException(
      'The QVAC runtime installed, but its Bare program does not run on this computer.',
      code: 'BARE_DID_NOT_RUN',
      details: {'stderr': '${version.stderr}'},
    );
  }
  return runtime;
}
