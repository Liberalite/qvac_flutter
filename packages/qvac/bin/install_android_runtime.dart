// Installs QVAC's Android runtime for qvac_flutter's Android build: Tether's
// Maven archive for one capability profile (the io.tether:qvac-sdk-android*
// AAR with the worker, its native add-ons and the Kotlin modules they need),
// downloaded from QVAC's GitHub release, checked against the release's
// SHA-256, and unpacked into ~/.qvac_flutter/android/<version> (or [folder]):
//
//   dart run qvac:install_android_runtime [profile] [folder]
//
// profile: llm (the default: chat and embeddings), aio (every capability),
// assistant, speech, vision, media or robotics. Profiles share one folder.
// No model is downloaded. Needs `unzip` (macOS, Linux) or `tar` (Windows).
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:qvac/io.dart';

/// SHA-256 of each archive, from the release's
/// `qvac-sdk-kotlin-0.26.0-SHA256SUMS` (read 2026-12-09).
const archiveSha256 = {
  'llm': '9c678b688bcd66968205a129d2d3ac595e7508a4e80ccb214640d3b8c703eca1',
  'aio': '5ca9e6443c46fe3998dd500acaac6c3a6a2f76fa707779ad9c6508dd615c0560',
  'assistant': '84cc24aaccc254a9ea4b72cf86df364239d260d059014505bc3f41e180515e01',
  'speech': '2bf1f167965bdcfecd8a95d1e3cea3f233c2c8715b94845b632ae9aee976c671',
  'vision': '67800b2607ae8bc397122b90fe2a6fb93217faa9ba331cd55237077f5c5b6d02',
  'media': '5a14aa64684cc0424cdfb43107056933ecee7a76287df305e30c2f6808250015',
  'robotics': '10f2ac11d1c0f8b26967703b6a7ad13da7af83d60b66c75a00cfb510a1080269',
};

Future<void> main(List<String> args) async {
  final profile = args.isNotEmpty ? args[0] : 'llm';
  final expected = archiveSha256[profile];
  if (expected == null) {
    stderr.writeln('Unknown profile "$profile". Use one of: ${archiveSha256.keys.join(', ')}.');
    exitCode = 64;
    return;
  }
  final sep = Platform.pathSeparator;
  final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
  final target = Directory(args.length > 1 ? args[1] : '$home$sep.qvac_flutter${sep}android$sep$supportedSdkVersion')
    ..createSync(recursive: true);
  final artifact = profile == 'aio' ? 'qvac-sdk-android' : 'qvac-sdk-android-$profile';
  final aar = File(
    [target.path, 'io', 'tether', artifact, supportedSdkVersion, '$artifact-$supportedSdkVersion.aar'].join(sep),
  );
  if (aar.existsSync()) {
    stdout.writeln('Already installed: ${aar.path}');
    _next(profile, args.length > 1 ? target.path : null);
    return;
  }

  final name = '$artifact-$supportedSdkVersion-maven.zip';
  final url = Uri.parse('https://github.com/tetherto/qvac/releases/download/sdk-v$supportedSdkVersion/$name');
  final tmp = await Directory.systemTemp.createTemp('qvac_android_');
  try {
    final zip = File('${tmp.path}$sep$name');
    stdout.writeln('Downloading $url');
    final client = HttpClient();
    try {
      final response = await (await client.getUrl(url)).close();
      if (response.statusCode != HttpStatus.ok) {
        stderr.writeln('HTTP ${response.statusCode} for $url. Nothing was installed.');
        exitCode = 1;
        return;
      }
      await response.pipe(zip.openWrite());
    } finally {
      client.close();
    }
    final digest = '${await sha256.bind(zip.openRead()).first}';
    if (digest != expected) {
      stderr.writeln('Checksum mismatch for $name: got $digest, expected $expected. Nothing was installed.');
      exitCode = 1;
      return;
    }
    final size = zip.lengthSync();
    final unpack = Platform.isWindows
        ? await Process.run('tar', ['-xf', zip.path, '-C', target.path])
        : await Process.run('unzip', ['-q', '-o', zip.path, '-d', target.path]);
    if (unpack.exitCode != 0 || !aar.existsSync()) {
      stderr.writeln('Unpacking $name failed: ${unpack.stderr}');
      exitCode = 1;
      return;
    }
    stdout.writeln('Ready: $artifact $supportedSdkVersion (${(size / 1e6).toStringAsFixed(1)} MB, SHA-256 checked).');
    _next(profile, args.length > 1 ? target.path : null);
  } finally {
    await tmp.delete(recursive: true);
  }
}

void _next(String profile, String? folder) {
  final lines = [if (profile != 'llm') 'qvacAndroidProfile=$profile', if (folder != null) 'qvacAndroidMaven=$folder'];
  if (lines.isEmpty) return;
  stdout.writeln('Add to your app\'s android/gradle.properties:\n  ${lines.join('\n  ')}');
}
