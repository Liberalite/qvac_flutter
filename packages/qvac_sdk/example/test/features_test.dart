import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qvac_sdk/qvac_sdk.dart';
import 'package:qvac_sdk_example/main.dart';

/// Answers loadModel and embedBatch like a worker with an embedding model.
class EmbeddingWorker implements QvacTransport {
  final sent = <Map<String, Object?>>[];

  @override
  Future<Map<String, Object?>> call(Map<String, Object?> p) async {
    sent.add(p);
    return switch (p['type']) {
      'loadModel' => {'type': 'loadModel', 'success': true, 'modelId': 'e1'},
      'assessModelFit' => {'type': 'assessModelFit', 'verdict': 'fits', 'pools': <Object?>[], 'models': <Object?>[]},
      'unloadModel' => {'type': 'unloadModel', 'success': true},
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
  testWidgets('the side menu: every feature has a screen; each asks for a connection first', (tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const QvacExampleApp());
    Finder item(String label) => find.widgetWithText(NavigationDrawerDestination, label);
    for (final d in destinations) {
      expect(item(d.label), findsOneWidget, reason: d.label);
    }
    for (final group in ['Text', 'Voice', 'Vision', 'Runtime']) {
      expect(find.text(group), findsOneWidget);
    }
    await tester.tap(item('Device'));
    await tester.pumpAndSettle();
    expect(find.text('This device'), findsOneWidget);
    expect(find.text(onDeviceStatus), findsOneWidget);

    for (final label in ['Voice in', 'Images', 'Read text', 'Music', 'Status', 'Models']) {
      await tester.tap(item(label));
      await tester.pumpAndSettle();
      expect(
        find.text('Run on this device'),
        findsOneWidget,
        reason: '$label: no connection yet, the gate asks for one',
      );
      expect(find.text('Use this server'), findsOneWidget, reason: 'a server only as the user\'s own choice');
    }
  });

  testWidgets('narrow screens: the menu opens from the app bar', (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(const QvacExampleApp());
    expect(find.byType(NavigationDrawer), findsNothing);
    await tester.tap(find.byTooltip('Open navigation menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(NavigationDrawerDestination, 'Translate'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(AppBar, 'Translate'), findsOneWidget);
    expect(find.byType(NavigationDrawer), findsNothing, reason: 'the menu closes after a pick');
  });

  testWidgets('with a connection each feature screen shows its own view', (tester) async {
    tester.view.physicalSize = const Size(1200, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final connection = OnDeviceConnection(
      QvacClient(EmbeddingWorker()),
      support: const QvacSupport(level: QvacSupportLevel.measured, reason: 'test device'),
      description: 'On this device: test worker',
    );
    await tester.pumpWidget(MaterialApp(home: HomePage(connection: connection)));
    final screens = {
      'Translate': QvacTranslateView,
      'Music': QvacMusicView,
      'Images': QvacImageView,
      'Upscale': QvacUpscaleView,
      'Read text': QvacOcrView,
      'Classify': QvacClassifyView,
      'Video': QvacVideoView,
      'World': QvacWorldView,
      'Models': QvacModelCatalogView,
    };
    for (final MapEntry(key: label, value: type) in screens.entries) {
      await tester.tap(find.widgetWithText(NavigationDrawerDestination, label));
      await tester.pumpAndSettle();
      expect(find.byType(type), findsOneWidget, reason: label);
    }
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
