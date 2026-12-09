/// Unofficial [dartantic_ai](https://pub.dev/packages/dartantic_ai) provider
/// for [QVAC](https://qvac.tether.io/), Tether's local AI: an `Agent`'s
/// chat, tool calls, typed output and embeddings run in the QVAC worker on
/// this device, with no cloud.
///
/// ```dart
/// Agent.providerFactories['qvac'] = QvacProvider.new;
/// final agent = Agent('qvac:QWEN3_1_7B_INST_Q4');
/// print((await agent.send('Why run AI on-device?')).output);
/// ```
library;

export 'src/chat_model.dart' show QvacChatModel, qvacHistory, qvacTool;
export 'src/embeddings_model.dart';
export 'src/provider.dart';
export 'src/session.dart';
