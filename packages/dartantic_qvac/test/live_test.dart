// A real dartantic Agent on the QVAC worker on this computer. Skipped unless
// QVAC_LIVE_MODEL names a local GGUF chat model that can call tools; needs
// `dart run qvac:install_runtime` once. Downloads nothing:
//
//   QVAC_LIVE_MODEL=/path/model.gguf dart test -t live
@Tags(['live'])
library;

import 'dart:io';

import 'package:dartantic_ai/dartantic_ai.dart';
import 'package:dartantic_qvac/dartantic_qvac.dart';
import 'package:test/test.dart';

void main() {
  final model = Platform.environment['QVAC_LIVE_MODEL'];

  test(
    'an Agent calls a tool on device and answers with its result',
    () async {
      addTearDown(QvacSession.shared.close);
      final asked = <String>[];
      final agent = Agent.forProvider(
        QvacProvider(),
        chatModelName: model,
        temperature: 0,
        tools: [
          Tool<Map<String, dynamic>>(
            name: 'get_weather',
            description: 'The weather now in a city.',
            inputSchema: S.object(
              properties: {'city': S.string(description: 'The city')},
              required: ['city'],
            ),
            onCall: (args) {
              asked.add('${args['city']}');
              return {'city': args['city'], 'celsius': 23, 'sky': 'sunny'};
            },
          ),
        ],
      );
      final clock = Stopwatch()..start();
      final reply = await agent.send('What is the weather in Lisbon right now?');
      print('${clock.elapsedMilliseconds} ms: ${reply.output.trim()} (usage: ${reply.usage})');
      expect(asked, ['Lisbon']);
      expect(reply.output, contains('23'));
    },
    skip: model == null ? 'set QVAC_LIVE_MODEL to a local .gguf chat model' : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
