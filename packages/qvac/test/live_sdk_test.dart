// The typed SDK layer against a real QVAC worker.
//
// No download: QVAC_LIVE_MODEL (a local chat GGUF) drives completion and LLM
// translation; the vector index takes hand-made vectors; transcription uses
// WHISPER_TINY only when it is already in the QVAC cache.
// Downloads, each with its own skip, only with QVAC_LIVE_DOWNLOAD=1:
//   OCR_LATIN (15.4 MB; also needs QVAC_LIVE_OCR_IMAGE), BERGAMOT_EN_ES (NMT),
//   EMBEDDINGGEMMA_300M_Q4_0 (280.5 MB).
@Tags(['live'])
library;

import 'dart:io';

import 'package:qvac/io.dart';
import 'package:test/test.dart';

void main() {
  final model = Platform.environment['QVAC_LIVE_MODEL'];
  final download = Platform.environment['QVAC_LIVE_DOWNLOAD'] == '1';
  final ocrImage = Platform.environment['QVAC_LIVE_OCR_IMAGE'];
  const noModel = 'set QVAC_LIVE_MODEL to a local chat .gguf';
  const noDownload = 'set QVAC_LIVE_DOWNLOAD=1 to download test models from the QVAC registry';
  late QvacClient client;

  setUpAll(() async => client = QvacClient(await QvacWorker.start()));
  tearDownAll(() => client.close());

  test('this machine passes the device check, and the worker\'s fit check answers', () async {
    final device = detectQvacDevice();
    final support = QvacSupport.check(device);
    print('device: $device -> $support');
    expect(support.reason, isNotEmpty);
    final fit = await QvacSupport.checkFit(client, [QvacModels.QWEN3_600M_INST_Q4]);
    print('fit: $fit');
    expect(fit.reason, contains('QWEN3_600M_INST_Q4'));
  });

  group('with a local chat model', () {
    late String llm;
    setUpAll(() async {
      if (model == null) return;
      llm = await client.loadModel(modelSrc: model, modelType: ModelType.llm, modelConfig: {'ctxSize': 2048});
    });
    tearDownAll(() async {
      if (model != null) await client.unloadModel(llm);
    });

    test('completion: events stream, result is the typed CompletionFinal', () async {
      final run = client.completion(
        modelId: llm,
        history: [const ChatMessage.user('Reply with the single word: ready')],
        generationParams: {'temperature': 0, 'predict': 16},
      );
      final deltas = await run.where((e) => e.type == CompletionEventType.contentDelta).length;
      final done = await run.result;
      print('reply: ${done.contentText.trim()} | ${done.stats?.raw}');
      expect(deltas, greaterThan(0));
      expect(done.contentText.toLowerCase(), contains('ready'));
      expect(done.stats?.tokensPerSecond, greaterThan(0));
      expect(done.stopReason, isNotNull);
    }, skip: model == null ? noModel : false);

    test('translate with the chat model (modelType llm): the run ends with the worker\'s stats', () async {
      // Measured 2026-12-09: Qwen3 4B Instruct 2507 answers this request with
      // one empty token, through api.translate too, so the text is checked
      // with a translation model in the download group instead.
      final run = client.translate(
        modelId: llm,
        modelType: 'llm',
        text: 'Good morning, my friend.',
        from: 'en',
        to: 'es',
      );
      final tokens = await run.tokenStream.toList();
      final result = await run.result;
      print('llm translation: ${tokens.length} tokens, "${result.text}", stats ${result.stats}');
      expect(result.stats?['totalTokens'], isA<num>());
    }, skip: model == null ? noModel : false);
  });

  test('vector index in the worker: create, add, search, write, load, dispose', () async {
    // Hand-made unit vectors: the index needs no embedding model. Measured
    // 2026-12-09: a chat GGUF does not load as an embedding model.
    final index = await client.createVectorIndex(dim: 8, storage: QvacVectorIndexStorage.F32);
    List<double> axis(int i) => [for (var d = 0; d < 8; d++) d == i ? 1.0 : 0.0];
    expect(await index.add(ids: ['10', '11', '12'], vectors: [axis(0), axis(1), axis(2)]), 3);
    final hits = await index.search(query: axis(1), k: 2);
    print('hits: $hits');
    expect(hits.first.id, '11');
    expect(hits.first.score, closeTo(1, 1e-6));
    expect(await index.contains(['12', '99']), [true, false]);
    final dir = await Directory.systemTemp.createTemp('qvac_index_');
    final path = await index.write('${dir.path}/ix.qvi');
    await index.dispose();
    final again = await client.loadVectorIndex(path: path);
    expect(again.length, 3);
    expect((await again.search(query: axis(2), k: 1)).single.id, '12');
    await again.dispose();
  });

  test('transcribe a whole recording from a file and from bytes (WHISPER_TINY, cached only)', () async {
    final info = await client.getModelInfo(name: QvacModels.WHISPER_TINY.name);
    if (!info.isCached) {
      markTestSkipped('WHISPER_TINY is not in the QVAC cache; this test does not download');
      return;
    }
    final wav = await _say('The quick brown fox jumps over the lazy dog.');
    final w = await client.loadRegistryModel(QvacModels.WHISPER_TINY, modelConfig: {'language': 'en'});
    try {
      final fromFile = await client.transcribe(modelId: w, audioChunk: QvacMedia.file(wav.path));
      final fromBytes = await client.transcribe(
        modelId: w,
        audioChunk: QvacMedia.bytes(await wav.readAsBytes()),
        metadata: true,
      );
      print('file: ${fromFile.text} | bytes: ${fromBytes.text} | segments ${fromBytes.segments.length}');
      expect(fromFile.text.toLowerCase(), contains('fox'));
      expect(fromBytes.segments, isNotEmpty);
      expect(fromBytes.segments.first.endMs, greaterThan(0));
      expect(fromBytes.text.toLowerCase(), contains('fox'), reason: 'with metadata the text joins the segments');
    } finally {
      await client.unloadModel(w);
    }
  }, skip: Platform.isMacOS ? false : 'needs macOS say and afconvert');

  group('downloads from the QVAC registry', () {
    test(
      'ocr reads the text of QVAC_LIVE_OCR_IMAGE (OCR_LATIN, 15.4 MB)',
      () async {
        final o = await client.loadRegistryModel(QvacModels.OCR_LATIN, onProgress: (_) {});
        final r = await client.ocr(modelId: o, image: QvacMedia.file(ocrImage!)).result;
        print('ocr: ${r.text}');
        expect(r.blocks, isNotEmpty);
        await client.unloadModel(o);
      },
      skip: !download
          ? noDownload
          : (ocrImage == null ? 'set QVAC_LIVE_OCR_IMAGE to an image with printed text' : false),
    );

    test('translate with an NMT model (BERGAMOT_EN_ES)', () async {
      // An NMT model loads with its engine and language pair, as in @qvac/sdk's Bergamot examples.
      final t = await client.loadRegistryModel(
        QvacModels.BERGAMOT_EN_ES,
        modelConfig: {'engine': 'Bergamot', 'from': 'en', 'to': 'es'},
        onProgress: (_) {},
      );
      // An NMT model is one fixed pair (English to Spanish here): no from or to.
      final run = client.translate(modelId: t, modelType: 'nmt', texts: ['Good morning.', 'Thank you.']);
      final out = await run.translations;
      print('nmt: $out');
      expect(out, hasLength(2));
      await client.unloadModel(t);
    }, skip: download ? false : noDownload);

    test('embedBatch with an embedding model (EMBEDDINGGEMMA_300M_Q4_0, 280.5 MB)', () async {
      final e = await client.loadRegistryModel(QvacModels.EMBEDDINGGEMMA_300M_Q4_0, onProgress: (_) {});
      final r = await client.embedBatch(modelId: e, inputs: ['a cat', 'a kitten', 'a tax form']);
      expect(r.embedding, hasLength(3));
      await client.unloadModel(e);
    }, skip: download ? false : noDownload);
  });
}

/// A 16 kHz mono 16-bit WAV of [text], spoken by macOS.
Future<File> _say(String text) async {
  final dir = await Directory.systemTemp.createTemp('qvac_say_');
  final aiff = '${dir.path}/s.aiff';
  final wav = '${dir.path}/s.wav';
  await Process.run('say', ['-o', aiff, text]);
  await Process.run('afconvert', ['-f', 'WAVE', '-d', 'LEI16@16000', '-c', '1', aiff, wav]);
  return File(wav);
}
