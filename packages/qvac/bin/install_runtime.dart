// Installs the QVAC worker runtime this package was built against, pinned to
// exact versions, into ~/.qvac_sdk/runtime (or the folder you pass):
//
//   dart run qvac:install_runtime [folder]
//
// Needs Node.js >= 22.21 and npm on PATH (only to download; nothing here runs
// on Node afterwards). Package install scripts are skipped.
import 'dart:io';

import 'package:qvac/io.dart';

Future<void> main(List<String> args) async {
  final folder = args.isNotEmpty ? args.first : defaultQvacRuntimeFolder();
  stdout.writeln('Installing into $folder:');
  qvacRuntimePins.forEach((name, version) => stdout.writeln('  $name@$version'));
  final QvacRuntime runtime;
  try {
    runtime = await installQvacRuntime(folder: folder);
  } on QvacException catch (e) {
    stderr.writeln(e.message);
    exit(1);
  }
  stdout.writeln('\nReady: QVAC ${runtime.sdkVersion} in $folder.');
  if (args.isEmpty) {
    stdout.writeln('QvacRuntime.locate() finds this folder by default.');
  } else {
    stdout.writeln('Point the worker at it with: QVAC_SDK_DIR=${runtime.sdkDir}');
  }
}
