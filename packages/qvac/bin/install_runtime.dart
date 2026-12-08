// Installs the QVAC worker runtime this package was built against, pinned to
// exact versions, into ~/.qvac_flutter/runtime (or the folder you pass):
//
//   dart run qvac:install_runtime [folder]
//
// Needs Node.js >= 22.21 and npm on PATH (only to download; nothing here runs
// on Node afterwards). Package install scripts are skipped.
import 'dart:convert';
import 'dart:io';

import 'package:qvac/io.dart';

/// Exact versions, checked together on 2026-12-08 (see docs/SCAN.md).
const pins = {'@qvac/sdk': supportedSdkVersion, 'bare-runtime': '1.40.0', 'bare-tcp': '2.6.1', 'bare-env': '3.0.1'};

Future<void> main(List<String> args) async {
  final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
  final target = args.isNotEmpty
      ? args.first
      : '$home${Platform.pathSeparator}.qvac_flutter${Platform.pathSeparator}runtime';
  final dir = Directory(target)..createSync(recursive: true);
  final manifest = File('${dir.path}${Platform.pathSeparator}package.json');
  if (!manifest.existsSync()) {
    manifest.writeAsStringSync(jsonEncode({'name': 'qvac-flutter-runtime', 'private': true}));
  }

  stdout.writeln('Installing into ${dir.path}:');
  pins.forEach((name, version) => stdout.writeln('  $name@$version'));
  final npm = await Process.start(
    'npm',
    [
      'install',
      '--save-exact',
      '--ignore-scripts',
      '--no-audit',
      '--no-fund',
      for (final e in pins.entries) '${e.key}@${e.value}',
    ],
    workingDirectory: dir.path,
    runInShell: Platform.isWindows,
    mode: ProcessStartMode.inheritStdio,
  );
  if (await npm.exitCode != 0) {
    stderr.writeln('npm install failed.');
    exit(1);
  }

  final runtime = QvacRuntime.locate(searchFrom: dir.path, environment: const {});
  if (!Platform.isWindows) {
    // npm does not mark the platform binary executable with --ignore-scripts.
    await Process.run('chmod', ['+x', runtime.bareExecutable]);
  }
  final version = await Process.run(runtime.bareExecutable, ['--version']);
  if (version.exitCode != 0) {
    stderr.writeln('Bare did not run: ${version.stderr}');
    exit(1);
  }
  stdout.writeln('\nReady: Bare ${version.stdout.toString().trim()}, @qvac/sdk ${runtime.sdkVersion}.');
  if (args.isEmpty) {
    stdout.writeln('QvacRuntime.locate() finds this folder by default.');
  } else {
    stdout.writeln('Point the worker at it with: QVAC_SDK_DIR=${runtime.sdkDir}');
  }
}
