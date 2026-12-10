// The worker and this device, with no model: system resources, runtime
// capabilities, the log, pausing and resuming, a session, the shared model
// store, and peer-to-peer compute sharing.
//
//   dart run example/qvac_runtime.dart
import 'dart:io';

import 'package:qvac/io.dart';

import 'common.dart';

Future<void> main() async {
  final client = await startClient();
  try {
    final r = await client.getSystemResources(sample: true);
    final cpu = r.cpu.value;
    stdout.writeln('cpu: ${cpu?.name}, ${cpu?.logicalCores} cores; memory: ${r.memoryTotalBytes} bytes');
    for (final gpu in r.gpus.value ?? const <GpuInfo>[]) {
      final apis = [
        for (final MapEntry(:key, :value) in gpu.drivers.entries)
          if (value.value == true) key,
      ];
      stdout.writeln('gpu: ${gpu.name}, ${apis.join(', ')}');
    }
    final caps = await client.getRuntimeCapabilities();
    stdout.writeln('this worker can do: ${caps.map((c) => c.id).join(', ')}');

    final log = client.loggingStream(id: sdkAllLogId).listen((line) => stdout.writeln('  log $line'));

    // What an app does when it goes to the background, and back.
    await client.suspend();
    stdout.writeln('state: ${(await client.state()).name}');
    await client.resume();
    stdout.writeln('state: ${(await client.state()).name}');

    // A session: its own model leases and requests, closed together.
    final session = client.openSession(name: 'example');
    stdout.writeln('session ${session.sessionId}: heartbeat ${await session.heartbeat()}');
    final closed = await session.close();
    stdout.writeln('session closed, ${closed.cancelled} requests cancelled');

    // `list` is the default action: it removes nothing.
    final store = await client.cleanupStorage();
    for (final app in store.apps) {
      final mb = app.models.fold<int>(0, (n, m) => n + m.bytes) / 1e6;
      stdout.writeln(
        'app ${app.appName}${app.current ? ' (this one)' : ''}: '
        '${app.models.length} models, ${mb.toStringAsFixed(1)} MB',
      );
    }

    // Sharing this device's compute needs a worker bundled with
    // `rpcServerProvider`; the default worker says it has none.
    try {
      final server = await client.startRpcServer(host: '127.0.0.1', port: 50052);
      stdout.writeln('sharing compute at ${server.url}');
      await client.stopRpcServer(serverId: server.serverId);
    } on QvacException catch (e) {
      stdout.writeln('compute sharing: ${e.message}');
    }
    await log.cancel();
  } finally {
    await client.close();
  }
}
