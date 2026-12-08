import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qvac_flutter/qvac_flutter.dart';
import 'package:qvac_flutter_example/main.dart';

class EchoBackend implements QvacChatBackend {
  @override
  String get description => 'echo backend';
  @override
  bool get onDevice => true;
  @override
  Future<void> loadModel(String source) async {}
  @override
  Stream<ChatChunk> chat(List<ChatMessage> history) => Stream.fromIterable([
    ChatChunk.text('echo: ${history.last.content}'),
    const ChatChunk.done(ChatStats(tokens: 3, tokensPerSecond: 140, firstTokenMs: 40, measuredBy: 'test')),
  ]);
  @override
  Future<void> close() async {}
}

void main() {
  testWidgets('shows the setup row and an empty state', (tester) async {
    await tester.pumpWidget(const QvacExampleApp());
    expect(find.text('qvac_flutter'), findsOneWidget);
    expect(find.text('Load a model to start.'), findsOneWidget);
    expect(find.text('QVAC server'), findsOneWidget);
  });

  testWidgets('a sent message streams back with its stats', (tester) async {
    final chat = QvacChatController();
    await chat.connect(() async => EchoBackend());
    await chat.loadModel('model');
    await tester.pumpWidget(MaterialApp(home: ChatPage(controller: chat)));

    await tester.enterText(find.widgetWithText(TextField, 'Message'), 'hello');
    await tester.tap(find.byTooltip('Send'));
    await tester.pumpAndSettle();

    expect(find.text('hello'), findsOneWidget);
    expect(find.text('echo: hello'), findsOneWidget);
    expect(find.textContaining('140 tok/s'), findsOneWidget);
    chat.dispose();
  });
}
