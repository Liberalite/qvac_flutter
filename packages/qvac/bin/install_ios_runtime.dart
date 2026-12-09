// Builds QVAC's iOS runtime for qvac_flutter's iOS build. Tether ships no
// iOS archive (its GitHub release has Android, JVM and Python ones), so this
// builds the worker the way QVAC's own Expo plugin does, with the same
// pinned tools: npm installs @qvac/sdk and Tether's iOS add-on packages, and
// bare-stow (the SDK's bundler) writes a Swift package with Bare Kit, the
// worker bundle, every native add-on as an xcframework, and the harness that
// starts it on JavaScriptCore (so any Apple account can sign the app):
//
//   dart run qvac:install_ios_runtime [profile] [folder]
//
// profile: llm (the default: chat and embeddings) or aio (every capability),
// with the plugins of Tether's Android archives of the same name.
// folder: ~/.qvac_flutter/ios/<version> by default; the package lands in its
// QvacWorker folder, where the qvac_flutter iOS plugin looks (or set
// QVAC_IOS_WORKER to another one). One profile per folder: run it again to
// switch. Needs Node.js and npm. No model is downloaded.
import 'dart:convert';
import 'dart:io';

import 'package:qvac/io.dart';

/// The hosts QVAC's Expo plugin builds iOS for: phones, and the simulators.
const iosHosts = ['ios-arm64', 'ios-arm64-simulator', 'ios-x64-simulator'];

/// Held exactly, as the Android build holds Bare Kit: the newest releases
/// published before QVAC 0.26.0 (2026-12-05). bare-stow asks for 2.6.0 and
/// 0.2.1 or newer; QVAC's bundle check found Bare 1.40.0 in bare-kit-swift
/// 2.6.0 and all add-ons built for it.
const heldSwiftPackages = {'bare-kit-swift': '2.6.0', 'bare-stow-host-swift': '0.2.2'};

const _completion = '@qvac/sdk/llamacpp-completion/plugin';
const _embedding = '@qvac/sdk/llamacpp-embedding/plugin';

/// Capabilities and plugins per profile, as `qvac/profile.json` in Tether's
/// `qvac-sdk-android-llm` and `qvac-sdk-android` (aio) 0.26.0 archives.
const profiles = <String, ({List<String> capabilities, List<String> plugins})>{
  'llm': (capabilities: ['EMBEDDINGS', 'LLM'], plugins: [_completion, _embedding]),
  'aio': (
    capabilities: [
      'AUDIO_GENERATION', 'CLASSIFICATION', 'DECISION', 'EMBEDDINGS', 'IMAGE_EMBEDDINGS', 'IMAGE_GENERATION', //
      'LLM', 'OCR', 'RERANK', 'STEREO_DEPTH', 'TRANSCRIPTION', 'TRANSLATION', 'TTS', 'UPSCALING', //
      'VIDEO_GENERATION', 'VLA', 'WORLD',
    ],
    plugins: [
      _completion, _embedding, '@qvac/sdk/llamacpp-decision/plugin', '@qvac/sdk/llamacpp-rerank/plugin', //
      '@qvac/sdk/whispercpp-transcription/plugin', '@qvac/sdk/bci-whispercpp-transcription/plugin', //
      '@qvac/sdk/parakeet-transcription/plugin', '@qvac/sdk/moss-transcribe/plugin', //
      '@qvac/sdk/nmtcpp-translation/plugin', '@qvac/sdk/tts-ggml/plugin', '@qvac/sdk/ggml-ocr/plugin', //
      '@qvac/sdk/ggml-classification/plugin', '@qvac/sdk/ggml-image-embedding/plugin', //
      '@qvac/sdk/ggml-stereo-depth/plugin', '@qvac/sdk/audiogen-ggml/plugin', //
      '@qvac/sdk/sdcpp-generation/plugin', '@qvac/sdk/ggml-vla/plugin',
    ],
  ),
};

/// The add-ons whose iOS builds ship as packages of their own, named by the
/// base package's peer dependencies (`@qvac/fabric-ios` and the like).
const _splitAddons = ['asr-ggml', 'audiogen-ggml', 'diffusion-cpp', 'tts-ggml'];

Future<void> main(List<String> args) async {
  final profile = args.isNotEmpty ? args[0] : 'llm';
  final plan = profiles[profile];
  if (plan == null) _fail('Unknown profile "$profile". Use one of: ${profiles.keys.join(', ')}.', 64);
  final home = Platform.environment['HOME'];
  if (!Platform.isMacOS || home == null) _fail('Building the iOS runtime needs a Mac: bare-stow signs its frameworks.');
  final root = Directory(args.length > 1 ? args[1] : '$home/.qvac_flutter/ios/$supportedSdkVersion').absolute;
  final npm = Directory('${root.path}/npm');
  final out = Directory('${root.path}/QvacWorker');
  final clock = Stopwatch()..start();

  // 1. @qvac/sdk and Tether's iOS add-on packages, exact versions.
  Directory('${npm.path}/qvac').createSync(recursive: true);
  if (_installedSdk(npm) != supportedSdkVersion) {
    stdout.writeln('Installing @qvac/sdk $supportedSdkVersion into ${npm.path}');
    File('${npm.path}/package.json').writeAsStringSync(
      jsonEncode({
        'name': 'qvac-flutter-ios-runtime',
        'private': true,
        'dependencies': {'@qvac/sdk': supportedSdkVersion},
      }),
    );
    await _npm(npm, ['install']);
  }
  final ios = {
    '@qvac/fabric-ios': _version(npm, '@qvac/fabric'),
    for (final base in _splitAddons) '@qvac/$base-ios': _peer(npm, '@qvac/$base', '@qvac/$base-ios'),
  };
  final missing = [
    for (final MapEntry(key: name, value: version) in ios.entries)
      if (_versionOrNull(npm, name) != version) '$name@$version',
  ];
  if (missing.isNotEmpty) {
    stdout.writeln('Installing Tether\'s iOS add-ons: ${missing.join(', ')}');
    await _npm(npm, ['install', ...missing]);
  }

  // 2. The worker as a Swift package, from bare-stow, then checked by QVAC's
  //    own bundle verifier. The package is named after its folder.
  final stage = Directory('${root.path}/.stage/QvacWorker');
  if (stage.existsSync()) stage.deleteSync(recursive: true);
  stage.createSync(recursive: true);
  final script = File('${npm.path}/qvac/bundle_ios.mjs')..writeAsStringSync(_bundleScript);
  stdout.writeln('Bundling the $profile worker for ${iosHosts.join(', ')}');
  final node = await Process.run('node', [
    script.path,
    stage.path,
    iosHosts.join(','),
    ...plan.plugins,
  ], workingDirectory: npm.path);
  stderr.write(node.stderr);
  if (node.exitCode != 0) _fail('The bundler failed (exit ${node.exitCode}). ${stage.path} keeps what it wrote.');
  final summary = jsonDecode(node.stdout.toString().trim().split('\n').last) as Map<String, Object?>;

  // 3. Hold the Swift packages, and let the plugin use Bare Kit and the
  //    profile through the one module it imports.
  final manifest = File('${stage.path}/Package.swift');
  var source = manifest.readAsStringSync();
  for (final MapEntry(key: name, value: version) in heldSwiftPackages.entries) {
    final line = RegExp('^( *\\.package\\(url: "https://github.com/holepunchto/$name", ).*\\),\$', multiLine: true);
    if (!line.hasMatch(source)) _fail('bare-stow wrote an unexpected manifest; $name not found in ${manifest.path}');
    source = source.replaceFirstMapped(line, (m) {
      final traits = m.group(0)!.contains('traits: ["JavaScriptCore"]') ? ', traits: ["JavaScriptCore"]' : '';
      return '${m.group(1)}exact: "$version"$traits),';
    });
  }
  if (!source.contains('traits: ["JavaScriptCore"]')) _fail('The manifest does not select JavaScriptCore.');
  manifest.writeAsStringSync(source);
  final frameworks = [
    for (final f in Directory('${stage.path}/Frameworks').listSync())
      if (f.path.endsWith('.xcframework')) f.uri.pathSegments.where((s) => s.isNotEmpty).last,
  ]..sort();
  final profileJson = const JsonEncoder.withIndent('  ').convert({
    'name': profile,
    'sdkVersion': supportedSdkVersion,
    'capabilities': plan.capabilities,
    'plugins': plan.plugins,
    'engine': 'javascriptcore',
    'hosts': iosHosts,
    'swiftPackages': heldSwiftPackages,
    'addons': [for (final f in frameworks) f.replaceAll('.xcframework', '')],
  });
  File('${stage.path}/Sources/QvacWorker/Profile.swift').writeAsStringSync('''
// Written by `dart run qvac:install_ios_runtime` (package:qvac).
@_exported import BareKit
@_exported import BareStowHost

/// What this worker was built with, as `qvac/profile.json` in Tether's
/// Android archives.
public let qvacProfileJson = #"""
$profileJson
"""#
''');

  // 4. Swap the new package in only once it is complete.
  if (out.existsSync()) {
    final old = out.renameSync('${out.path}.old');
    stage.renameSync(out.path);
    old.deleteSync(recursive: true);
  } else {
    stage.renameSync(out.path);
  }
  stage.parent.deleteSync();
  var device = 0;
  for (final f in Directory('${out.path}/Frameworks').listSync(recursive: true).whereType<File>()) {
    if (f.path.contains('/ios-arm64/')) device += f.lengthSync();
  }
  final bundle = File('${out.path}/Sources/QvacWorker/index.bundle').lengthSync();
  stdout
    ..writeln('Done in ${(clock.elapsedMilliseconds / 1000).toStringAsFixed(1)} s: ${out.path}')
    ..writeln(
      '  profile $profile: ${plan.plugins.length} plugins, ${frameworks.length} native add-ons '
      '(${((device + bundle) / 1e6).toStringAsFixed(1)} MB with the worker bundle on a phone, before Bare Kit)',
    )
    ..writeln('  QVAC\'s bundle check: ${summary['check']}')
    ..writeln(
      '  Bare Kit ${heldSwiftPackages['bare-kit-swift']} on JavaScriptCore, bare-stow-host-swift '
      '${heldSwiftPackages['bare-stow-host-swift']} (Xcode downloads both on the first build)',
    )
    ..writeln(
      args.length > 1
          ? 'Build the app with QVAC_IOS_WORKER=${out.path} set, so the plugin finds it.'
          : 'The qvac_flutter iOS plugin finds it there. If the app was built before, run flutter clean once.',
    );
}

String? _installedSdk(Directory npm) => _versionOrNull(npm, '@qvac/sdk');

String? _versionOrNull(Directory npm, String name) {
  final file = File('${npm.path}/node_modules/$name/package.json');
  if (!file.existsSync()) return null;
  return (jsonDecode(file.readAsStringSync()) as Map<String, Object?>)['version'] as String?;
}

String _version(Directory npm, String name) =>
    _versionOrNull(npm, name) ?? _fail('$name is missing from ${npm.path}; the npm install did not complete.');

/// The exact version [base] asks for [peer] (`^0.36.0` becomes `0.36.0`).
String _peer(Directory npm, String base, String peer) {
  final file = File('${npm.path}/node_modules/$base/package.json');
  final peers = (jsonDecode(file.readAsStringSync()) as Map<String, Object?>)['peerDependencies'] as Map? ?? const {};
  final range = peers[peer] as String? ?? _fail('$base names no $peer; this QVAC version is not supported.');
  return range.replaceFirst(RegExp(r'^[\^~]'), '');
}

Future<void> _npm(Directory dir, List<String> args) async {
  final r = await Process.run('npm', [
    ...args,
    '--save-exact',
    '--ignore-scripts',
    '--no-audit',
    '--no-fund',
  ], workingDirectory: dir.path);
  if (r.exitCode != 0) {
    stderr
      ..write(r.stdout)
      ..write(r.stderr);
    _fail('npm ${args.first} failed (exit ${r.exitCode}). Is Node.js installed and the network reachable?');
  }
}

Never _fail(String message, [int code = 1]) {
  stderr.writeln(message);
  exit(code);
}

/// Runs in the npm folder, so its imports resolve from there. The worker
/// entry comes from the SDK's own generator (what `qvac bundle sdk` writes);
/// bare-stow's `bare-kit` target with the Swift language writes the package,
/// as its React Native target does for Expo, on JavaScriptCore.
const _bundleScript = r'''
// Written by `dart run qvac:install_ios_runtime` (package:qvac).
import fs from 'node:fs'
import path from 'node:path'
import { createRequire } from 'node:module'
import { pathToFileURL } from 'node:url'
import { verifyBundle, hasErrors, formatVerifyBundleResult } from '@qvac/sdk/commands'

const [outDir, hostsArg, ...plugins] = process.argv.slice(2)
const hosts = hostsArg.split(',')
const runtimeDir = process.cwd()
const require = createRequire(import.meta.url)
const sdkDir = path.dirname(require.resolve('@qvac/sdk/package'))
const entryGen = pathToFileURL(path.join(sdkDir, 'dist/src/commands/bundle/entry-gen.js')).href
const { generateWorkerEntry } = await import(entryGen)
const entryPath = path.join(runtimeDir, 'qvac', 'worker.entry.mjs')
fs.writeFileSync(entryPath, generateWorkerEntry(plugins, '@qvac/sdk'))
const imports = JSON.parse(fs.readFileSync(path.join(sdkDir, 'bare-imports.json'), 'utf8'))
const stow = require('bare-stow')
let bundlePath
for await (const artifact of stow(pathToFileURL(entryPath).href, 'bare-kit', pathToFileURL(outDir + path.sep).href, {
  imports, hosts, language: 'swift', targetOptions: { engine: 'javascriptcore' }, compress: true
})) {
  if (artifact.type === 'bundle') bundlePath = new URL(artifact.url.href).pathname
}
const verification = await verifyBundle({
  projectRoot: runtimeDir, addonsSource: bundlePath, hosts,
  bareStowDir: path.dirname(require.resolve('bare-stow/package')), network: true, iosEngine: 'javascriptcore'
})
if (hasErrors(verification)) {
  console.error(formatVerifyBundleResult(verification))
  process.exit(3)
}
for (const issue of verification.issues) console.error(`QVAC bundle check: ${issue.message}`)
const runtime = verification.runtimes.map((r) => r.resolution.resolved
  ? `Bare ${r.resolution.runtime.version} for ${r.hosts.join(', ')}`
  : `not checked for ${r.hosts.join(', ')}`)
console.log(JSON.stringify({ check: `${verification.issues.length === 0 ? 'passed' : 'passed with notes'}, ${runtime.join('; ')}` }))
''';
