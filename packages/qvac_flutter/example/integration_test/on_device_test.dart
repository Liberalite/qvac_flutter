// The real QVAC worker inside the app, through the plugin's native side, on
// the phone or simulator it runs on. Downloads and loads no model:
//
//   flutter test integration_test -d <device id from `flutter devices`>
//
// On a simulator QVAC is untested, so the test opts in (allowUntested).
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:qvac_flutter/qvac_flutter.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('the worker starts in the app, answers, and stops', (tester) async {
    final support = onDeviceSupport;
    debugPrint('device: ${support.device}; ${support.level.name}: ${support.reason}');
    final clock = Stopwatch()..start();
    final connection = await connectQvac(allowUntested: true);
    final started = clock.elapsedMilliseconds;
    // A full bare-rpc round trip: Dart to the native side, the worklet, and back.
    final beat = await connection.client.transport.call({'type': 'heartbeat'});
    debugPrint('started in $started ms: ${connection.description}; heartbeat reply: $beat');
    expect(beat['type'], 'heartbeat');
    await connection.close();
    final exit = (connection.client.transport as QvacMobileWorker).exitCode;
    debugPrint('stopped, exit code $exit');
    expect(exit, 0, reason: 'a worker that reports no exit blocks the next start until the app restarts');
  });

  testWidgets('on a simulator the plugin itself refuses, unless the app opts in', (tester) async {
    await expectLater(
      QvacMobileWorker.start(),
      throwsA(isA<QvacWorkerException>().having((e) => e.code, 'code', 'UNSUPPORTED_DEVICE')),
    );
  }, skip: onDeviceSupport.device?.isPhysicalDevice != false);
}
