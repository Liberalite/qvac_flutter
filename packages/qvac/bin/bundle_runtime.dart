// Makes a self-contained QVAC runtime folder, the shape a shipped app carries,
// from the runtime that `dart run qvac:install_runtime` installed:
//
//   dart run qvac:bundle_runtime [folder]
//
// It builds for the computer it runs on, as Flutter builds desktop apps:
// darwin-arm64, darwin-x64, win32-x64, linux-x64 or linux-arm64. Default
// folder: ~/.qvac_flutter/bundle/<host>. It holds no node_modules:
//
//   bare                       the Bare CLI (bare.exe on Windows)
//   bridge.bundle              the Dart bridge, packed with bare-tcp and bare-env
//   worker/index.bundle        the worker, from the SDK's own bundler (what
//                              `qvac bundle sdk` runs), every built-in plugin
//   worker/index.bundle.d/     every native add-on; the bridge loads its three
//                              from here too
//   worker/package.json        the SDK version the worker was built from
//
// An app carries it as Contents/Resources/qvac on macOS and as data/qvac
// beside its executable on Windows and Linux, where QvacRuntime.locate()
// finds it (the example's build copies it there). Start a worker from any
// other folder with QvacRuntime.bundled(folder), or set QVAC_RUNTIME_DIR.
// Needs Node.js on PATH to run the bundlers; downloads nothing.
import 'dart:convert';
import 'dart:io';

import 'package:qvac/io.dart';

Future<void> main(List<String> args) async {
  final host = QvacRuntime.hostTriple();
  final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
  final out = Directory(args.isNotEmpty ? args.first : _join(home!, '.qvac_flutter/bundle/$host')).absolute;

  // The installed runtime to build from, not a bundled one.
  final env = Map.of(Platform.environment)..remove('QVAC_RUNTIME_DIR');
  final QvacRuntime rt;
  try {
    rt = QvacRuntime.locate(environment: env);
  } on QvacWorkerException catch (e) {
    _fail('${e.message}\nInstall it first: dart run qvac:install_runtime');
  }
  final nodeModules = rt.nodeModulesDir;
  if (nodeModules == null) _fail('Found a bundled runtime, not an installed one: $rt');
  final runtimeDir = Directory(nodeModules).parent.path;

  if (out.existsSync() && out.listSync().isNotEmpty && !_isOurs(out)) {
    _fail('${out.path} is not empty and holds no runtime bundle; pass another folder.');
  }
  final stage = Directory('${out.path}.partial');
  if (stage.existsSync()) _fail('${stage.path} is left from an earlier run; remove it first.');
  stage.createSync(recursive: true);

  stdout.writeln('Bundling @qvac/sdk ${rt.sdkVersion} for $host from $runtimeDir');
  final qvacDir = Directory(_join(runtimeDir, 'qvac'))..createSync(recursive: true);
  File(_join(qvacDir.path, 'bridge.mjs')).writeAsStringSync(bundledBridgeSource);
  final script = File(_join(qvacDir.path, 'bundle_runtime.mjs'))..writeAsStringSync(_bundleScript);
  final clock = Stopwatch()..start();
  final node = await Process.run(
    'node',
    [script.path, stage.path, host],
    workingDirectory: runtimeDir,
    runInShell: Platform.isWindows,
  );
  if (node.exitCode != 0) {
    stderr.write(node.stderr);
    _fail('The bundlers failed (exit ${node.exitCode}). ${stage.path} keeps what they wrote.');
  }
  final summary = jsonDecode(node.stdout.toString().trim().split('\n').last) as Map<String, Object?>;

  final bare = File(_join(stage.path, Platform.isWindows ? 'bare.exe' : 'bare'));
  File(rt.bareExecutable).copySync(bare.path);
  if (!Platform.isWindows) await Process.run('chmod', ['+x', bare.path]);

  final built = QvacRuntime.bundled(stage.path);
  if (built.missingFiles.isNotEmpty) _fail('Incomplete bundle, missing: ${built.missingFiles.join(', ')}');
  final version = await Process.run(built.bareExecutable, ['--version']);
  if (version.exitCode != 0) _fail('The copied Bare did not run: ${version.stderr}');

  // Swap the new folder in only once it is complete.
  if (out.existsSync()) {
    final old = out.renameSync('${out.path}.old');
    stage.renameSync(out.path);
    old.deleteSync(recursive: true);
  } else {
    stage.renameSync(out.path);
  }

  final bytes = out
      .listSync(recursive: true)
      .whereType<File>()
      .fold<int>(0, (sum, f) => sum + f.lengthSync());
  stdout
    ..writeln('Done in ${clock.elapsedMilliseconds} ms: ${out.path}')
    ..writeln('  Bare ${version.stdout.toString().trim()}, @qvac/sdk ${QvacRuntime.bundled(out.path).sdkVersion}')
    ..writeln('  ${summary['plugins']} plugins, ${summary['addons']} native add-ons, ${(bytes / 1e6).toStringAsFixed(1)} MB')
    ..writeln('  the bridge loads ${(summary['bridgeAddons'] as List).length} of them: ${(summary['bridgeAddons'] as List).join(', ')}')
    ..writeln(
      'An app carries it as ${Platform.isMacOS ? 'Contents/Resources/qvac' : 'data/qvac beside its executable'}; '
      'elsewhere use QvacRuntime.bundled(...) or QVAC_RUNTIME_DIR=${out.path}',
    );
}

/// A folder this tool wrote before.
bool _isOurs(Directory dir) =>
    File(_join(dir.path, 'bridge.bundle')).existsSync() && File(_join(dir.path, 'worker/index.bundle')).existsSync();

Never _fail(String message) {
  stderr.writeln(message);
  exit(1);
}

String _join(String a, String b) => '$a${Platform.pathSeparator}${b.replaceAll('/', Platform.pathSeparator)}';

/// Runs in the installed runtime's folder, so its imports resolve from there.
const _bundleScript = r'''
// Written by `dart run qvac:bundle_runtime` (package:qvac).
import fs from 'node:fs'
import path from 'node:path'
import { createRequire } from 'node:module'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { bundleSdk } from '@qvac/sdk/commands'

const [outDir, host] = process.argv.slice(2)
const runtimeDir = process.cwd()
const require = createRequire(import.meta.url)

// 1. The worker, from the SDK's own bundler, offline, every built-in plugin.
const worker = await bundleSdk({
  projectRoot: runtimeDir, target: 'bare-sidecar', language: 'javascript', hosts: [host], network: false, quiet: true
})
for (const name of ['index.bundle', 'index.bundle.d', 'package.json']) {
  fs.cpSync(path.join(worker.outputDir, name), path.join(outDir, 'worker', name), { recursive: true })
}

// 2. The bridge, with bare-tcp and bare-env. Its add-ons resolve to the
//    worker's copies, which must be the same bytes: one file, loaded once.
const pack = require('bare-pack')
const packFs = require('bare-pack/fs')
const { resolve } = require('bare-module-traverse')
const id = require('bare-bundle-id')
const marker = `${path.sep}node_modules${path.sep}`
const shared = []
function writeFile (url, source) {
  const file = fileURLToPath(url)
  const at = file.indexOf(marker)
  const rel = at < 0 ? null : 'worker/index.bundle.d/' + file.slice(at + 1).split(path.sep).join('/')
  const copy = rel && path.join(outDir, rel)
  if (!copy || !fs.existsSync(copy) || !fs.readFileSync(copy).equals(Buffer.from(source))) {
    throw new Error(`The worker bundle does not carry the bridge's add-on ${file}`)
  }
  shared.push(rel.split('/').at(-1))
  return '/../' + rel
}
const bridge = await pack(
  pathToFileURL(path.join(runtimeDir, 'qvac', 'bridge.mjs')),
  { resolve: resolve.bare, hosts: [host], base: pathToFileURL(runtimeDir + path.sep), offload: { addons: true } },
  packFs.readModule,
  packFs.listPrefix,
  packFs.resolveModule,
  writeFile
)
bridge.id = id(bridge).toString('hex')
fs.writeFileSync(path.join(outDir, 'bridge.bundle'), bridge.toBuffer())

console.log(JSON.stringify({ plugins: worker.plugins.length, addons: worker.addons.length, bridgeAddons: shared }))
''';
