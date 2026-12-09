// A dartantic_ai Agent with a tool, running on this computer through QVAC.
// Set up once with `dart run qvac:install_runtime` (from package qvac), then:
//
//   dart run example/dartantic_qvac_example.dart
//
// The first run downloads QWEN3_1_7B_INST_Q4 (about 1,057 MB) from the QVAC
// registry, once the worker says it fits in memory.
import 'package:dartantic_ai/dartantic_ai.dart';
import 'package:dartantic_qvac/dartantic_qvac.dart';

Future<void> main() async {
  Agent.providerFactories['qvac'] = QvacProvider.new; // once, at startup

  final agent = Agent(
    'qvac:QWEN3_1_7B_INST_Q4', // was 'openai:gpt-4o'
    tools: [
      Tool<Map<String, dynamic>>(
        name: 'local_time',
        description: 'The current local time on this computer.',
        onCall: (_) => DateTime.now().toIso8601String(),
      ),
    ],
  );
  try {
    final reply = await agent.send('What time is it here? Answer in one sentence.');
    print(reply.output.trim());
  } finally {
    await QvacSession.shared.close(); // stops the worker
  }
}
