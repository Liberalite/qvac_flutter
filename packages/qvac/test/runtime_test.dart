// Finding a QVAC runtime: an installed SDK, or a self-contained folder made by
// `dart run qvac:bundle_runtime`. No Bare is started here.
import 'dart:convert';
import 'dart:io';

import 'package:qvac/io.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmp;
  setUp(() async => tmp = await Directory.systemTemp.createTemp('qvac_runtime_test_'));
  tearDown(() => tmp.delete(recursive: true));

  /// A folder with the files of a bundled runtime (empty stand-ins).
  String bundleAt(String path) {
    final exe = Platform.isWindows ? 'bare.exe' : 'bare';
    for (final f in [exe, 'bridge.bundle', 'worker/index.bundle']) {
      File('$path/$f').createSync(recursive: true);
    }
    File('$path/worker/package.json').writeAsStringSync(jsonEncode({'qvacSdkVersion': '0.26.0'}));
    return path;
  }

  test('bundled() names the folder layout and reads the stamped SDK version', () {
    final dir = bundleAt('${tmp.path}/qvac');
    final rt = QvacRuntime.bundled(dir);
    expect(rt.bareExecutable, endsWith(Platform.isWindows ? 'bare.exe' : 'bare'));
    expect(rt.bridgeBundle, endsWith('bridge.bundle'));
    expect(rt.workerBundle, endsWith('index.bundle'));
    expect(rt.nodeModulesDir, isNull);
    expect(rt.missingFiles, isEmpty);
    expect(rt.sdkVersion, '0.26.0');
    expect(() => rt.workerEntry, throwsStateError, reason: 'a bundle has no SDK folder');
  });

  test('QVAC_RUNTIME_DIR wins, and an incomplete one fails instead of falling back', () {
    final dir = bundleAt('${tmp.path}/qvac');
    final rt = QvacRuntime.locate(environment: {'QVAC_RUNTIME_DIR': dir}, searchFrom: tmp.path);
    expect(rt.bridgeBundle, isNotNull);

    File('$dir/bridge.bundle').deleteSync();
    expect(
      () => QvacRuntime.locate(environment: {'QVAC_RUNTIME_DIR': dir}, searchFrom: tmp.path),
      throwsA(
        isA<QvacWorkerException>()
            .having((e) => e.code, 'code', 'RUNTIME_NOT_FOUND')
            .having((e) => e.message, 'message', startsWith('On-device AI is not installed in this app.'))
            .having((e) => '${e.details['missing']}', 'missing', contains('bridge.bundle')),
      ),
    );
  });

  test('a macOS app finds the folder it carries in Contents/Resources/qvac', () {
    final app = '${tmp.path}/Demo.app/Contents';
    final exe = '$app/MacOS/Demo';
    expect(QvacRuntime.appBundledDir(exe), '$app/Resources/qvac'.replaceAll('/', Platform.pathSeparator));
    expect(QvacRuntime.appBundledDir('${tmp.path}/bin/dart'), isNull);

    bundleAt('$app/Resources/qvac');
    final rt = QvacRuntime.locate(environment: const {}, searchFrom: tmp.path, executable: exe);
    expect(rt.bridgeBundle, startsWith(File('$app/Resources/qvac').path));
  });

  test('a Windows or Linux Flutter app finds the folder it carries in data/qvac', () {
    final sep = Platform.pathSeparator;
    final app = '${tmp.path}${sep}bundle';
    final exe = '$app${sep}demo${Platform.isWindows ? '.exe' : ''}';
    final carried = '$app${sep}data${sep}qvac';
    expect(QvacRuntime.appBundledDir(exe), isNull, reason: 'not a Flutter app: no data/flutter_assets');

    Directory('$app${sep}data${sep}flutter_assets').createSync(recursive: true);
    expect(QvacRuntime.appBundledDir(exe), carried);

    bundleAt(carried);
    final rt = QvacRuntime.locate(environment: const {}, searchFrom: tmp.path, executable: exe);
    expect(rt.bridgeBundle, startsWith(carried));
  });

  test('with nothing installed, the error names every place it looked', () {
    expect(
      () => QvacRuntime.locate(environment: const {}, searchFrom: tmp.path, executable: '${tmp.path}/bin/dart'),
      throwsA(
        isA<QvacWorkerException>()
            .having((e) => e.code, 'code', 'RUNTIME_NOT_FOUND')
            .having((e) => '${e.details['reason']}', 'reason', contains('qvac:bundle_runtime')),
      ),
    );
  });

  test('the packed bridge imports by package name; the installed one by file URL', () {
    expect(bundledBridgeSource, contains("import tcp from 'bare-tcp'"));
    expect(bundledBridgeSource, contains("import env from 'bare-env'"));
    expect(bundledBridgeSource, isNot(contains('file:')));
    expect(bundledBridgeSource, contains('Bare.IPC = socket\nawait import(entry)'));

    final installed = QvacRuntime(
      bareExecutable: '/rt/node_modules/bare-runtime-darwin-arm64/bin/bare',
      sdkDir: '/rt/node_modules/@qvac/sdk',
      nodeModulesDir: '/rt/node_modules',
    );
    final script = bridgeScript(installed);
    expect(script, contains('import tcp from "file:///rt/node_modules/bare-tcp/index.js"'));
    expect(script, contains('runEntry(socket, entry)'));
  }, testOn: '!windows');
}
