// Typed decisions about a text (`decide`) and ranking documents against a
// query (`rerank`).
//
//   dart run example/qvac_decide_rerank.dart [--decider LAYA_MULTILINGUAL_322M_Q8_0] [--reranker /path/reranker.gguf]
//
// The decider downloads on first use (348.4 MB). QVAC 0.26.0's registry has
// no reranker; pass a local reranker GGUF to run that half.
import 'dart:io';

import 'package:qvac/io.dart';

import 'common.dart';

Future<void> main(List<String> args) async {
  final client = await startClient();
  try {
    final decider = await loadFor(
      client,
      option(args, '--decider', 'LAYA_MULTILINGUAL_322M_Q8_0'),
      QvacModelType.llamacppDecision,
      config: {'device': 'cpu'},
    );
    final results = await client.decide(
      modelId: decider,
      states: ['The server is down and customers cannot pay.', 'Lunch is at noon on Friday.'],
      questions: {
        'urgent': DecisionQuestion.noul(instructions: 'Does this need action today?'),
        'topic': DecisionQuestion.choice(
          instructions: 'What is this about?',
          criteria: ['outage', 'social', 'billing'],
        ),
      },
    );
    for (final r in results) {
      final topic = r.answers['topic'], urgent = r.answers['urgent'];
      stdout.writeln(
        'topic ${topic?.choice} (${topic?.confidence.toStringAsFixed(2)}), '
        'urgent ${urgent?.noul?.toStringAsFixed(2)}',
      );
    }

    final rerankerPath = option(args, '--reranker', '');
    if (rerankerPath.isEmpty) return;
    final reranker = await client.loadModel(modelSrc: rerankerPath, modelType: QvacModelType.llamacppRerank);
    const docs = ['Titan has lakes of liquid methane.', 'Bees dance to share where flowers are.'];
    final scores = await client.rerank(modelId: reranker, query: 'Which moon has lakes?', documents: docs);
    for (var i = 0; i < docs.length; i++) {
      stdout.writeln('${scores[i].toStringAsFixed(3)}  ${docs[i]}');
    }
  } finally {
    await client.close();
  }
}
