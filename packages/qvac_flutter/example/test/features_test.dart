import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qvac_flutter/qvac_flutter.dart';
import 'package:qvac_flutter_example/main.dart';

/// Answers loadModel and embedBatch like a worker with an embedding model.
class EmbeddingWorker implements QvacTransport {
  final sent = <Map<String, Object?>>[];

  @override
  Future<Map<String, Object?>> call(Map<String, Object?> p) async {
    sent.add(p);
    return switch (p['type']) {
      'loadModel' => {'type': 'loadModel', 'success': true, 'modelId': 'e1'},
      'assessModelFit' => {'type': 'assessModelFit', 'verdict': 'fits', 'pools': <Object?>[], 'models': <Object?>[]},
      'embedBatch' => {
        'type': 'embedBatch',
        'success': true,
        'embedding': [
          for (final t in p['inputs'] as List) (t as String).toLowerCase().contains('moon') ? [1.0, 0.0] : [0.0, 1.0],
        ],
      },
      _ => throw StateError('unexpected ${p['type']}'),
    };
  }

  @override
  Stream<Map<String, Object?>> callStream(Map<String, Object?> p) => const Stream.empty();

  @override
  Stream<Map<String, Object?>> callDuplex(Map<String, Object?> p, Stream<List<int>> up) => const Stream.empty();

  @override
  Future<void> close() async {}
}

void main() {
  testWidgets('the tabs: chat first, then voice, search and the device check', (tester) async {
    await tester.pumpWidget(const QvacExampleApp());
    for (final label in ['Chat', 'Voice in', 'Voice out', 'Search', 'Device']) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.tap(find.text('Device'));
    await tester.pumpAndSettle();
    expect(find.text('This device'), findsOneWidget);
    expect(find.text(onDeviceStatus), findsOneWidget);

    await tester.tap(find.text('Voice in'));
    await tester.pumpAndSettle();
    expect(find.text('Run on this device'), findsOneWidget, reason: 'no connection yet: the gate asks for one');
    expect(find.text('Use this server'), findsOneWidget, reason: 'a server only as the user\'s own choice');
  });

  testWidgets('search: load, index, ask, and the closest document comes first', (tester) async {
    final worker = EmbeddingWorker();
    final connection = OnDeviceConnection(
      QvacClient(worker),
      support: const QvacSupport(level: QvacSupportLevel.measured, reason: 'test device'),
      description: 'On this device: test worker',
    );
    // Tall enough that the whole search page is on screen.
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: HomePage(connection: connection)));
    await tester.tap(find.text('Search'));
    await tester.pumpAndSettle();
    expect(find.text('On this device: test worker'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Model: a QvacModels name or a file'), '/models/e.gguf');
    await tester.tap(find.text('Load'));
    await tester.pumpAndSettle();
    expect(find.text('Loaded: /models/e.gguf'), findsOneWidget);

    await tester.tap(find.text('Index the documents'));
    await tester.pumpAndSettle();
    expect(find.text('Index 4 documents'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Search'));
    await tester.pumpAndSettle();
    final first = tester.widget<ListTile>(find.byType(ListTile).at(1));
    expect((first.title! as Text).data, contains('Titan'));
    expect(worker.sent.where((p) => p['type'] == 'embedBatch'), hasLength(2));
  });
}
