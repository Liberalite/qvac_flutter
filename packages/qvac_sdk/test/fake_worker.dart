import 'dart:async';

import 'package:qvac_sdk/qvac_sdk.dart';

/// A scripted QVAC worker: [reply] answers calls, [frames] answers server and
/// duplex streams (null: stays quiet until cancelled). A load with progress
/// is a stream too: [reply] answers it as one frame, unless [scriptsLoads]
/// hands it to [frames].
class FakeWorker implements QvacTransport {
  FakeWorker({required this.reply, this.frames, this.scriptsLoads = false});
  final Map<String, Object?> Function(Map<String, Object?> p) reply;
  final List<Map<String, Object?>>? Function(Map<String, Object?> p)? frames;
  final bool scriptsLoads;
  final sent = <Map<String, Object?>>[];
  final upstream = <int>[];
  var cancelled = 0;

  @override
  Future<Map<String, Object?>> call(Map<String, Object?> p) async {
    sent.add(p);
    return reply(p);
  }

  @override
  Stream<Map<String, Object?>> callStream(Map<String, Object?> p) => _script(p, null);

  @override
  Stream<Map<String, Object?>> callDuplex(Map<String, Object?> p, Stream<List<int>> up) => _script(p, up);

  Stream<Map<String, Object?>> _script(Map<String, Object?> p, Stream<List<int>>? up) {
    sent.add(p);
    final script = p['type'] == 'loadModel' && !scriptsLoads ? [reply(p)] : frames?.call(p);
    StreamSubscription<List<int>>? upSub;
    late final StreamController<Map<String, Object?>> c;
    c = StreamController(
      onListen: () {
        if (up != null) {
          // As the worker does: answer once all the audio is in.
          upSub = up.listen(upstream.addAll, onDone: () => _play(c, script));
        } else {
          _play(c, script);
        }
      },
      onCancel: () async {
        cancelled++;
        await upSub?.cancel();
      },
    );
    return c.stream;
  }

  Future<void> _play(StreamController<Map<String, Object?>> c, List<Map<String, Object?>>? script) async {
    if (script == null) return;
    for (final f in script) {
      await Future<void>.delayed(Duration.zero);
      if (c.isClosed) return;
      c.add(f);
    }
    await c.close();
  }

  @override
  Future<void> close() async {}
}

/// A device QVAC is measured to run on, for tests.
const testSupport = QvacSupport(level: QvacSupportLevel.measured, reason: 'test device');

/// An on-device connection to [worker].
OnDeviceConnection onDevice(QvacTransport worker) =>
    OnDeviceConnection(QvacClient(worker), support: testSupport, description: 'On this device: test worker');

/// What a worker answers to the calls every controller makes: loads (as
/// `id-<modelType>`), unloads, fit checks that fit, and cancels.
Map<String, Object?> baseReply(Map<String, Object?> p) => switch (p['type']) {
  'loadModel' => {'type': 'loadModel', 'success': true, 'modelId': 'id-${p['modelType']}'},
  'unloadModel' => {'type': 'unloadModel', 'success': true},
  'assessModelFit' => {'type': 'assessModelFit', 'verdict': 'fits', 'pools': <Object?>[], 'models': <Object?>[]},
  'cancel' => {'type': 'cancel', 'success': true},
  _ => throw StateError('unexpected ${p['type']}'),
};

/// A fit check that refuses: [reason] is the worker's own words.
Map<String, Object?> doesNotFit(String reason) => {
  'type': 'assessModelFit',
  'verdict': 'does-not-fit',
  'pools': <Object?>[],
  'models': [
    {'status': 'does-not-fit', 'devices': <Object?>[], 'stats': <String, Object?>{}, 'reason': reason},
  ],
};

/// A real 1x1 PNG, so image widgets decode it.
const tinyPngBase64 = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=';
