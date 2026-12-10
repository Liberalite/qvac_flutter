import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'calls/audio.dart';
import 'calls/common.dart';
import 'calls/runtime.dart';
import 'calls/text.dart';
import 'calls/vision.dart';
import 'errors.dart';
import 'generated/api.g.dart';
import 'model_catalog.dart';
import 'models.dart';
import 'results.dart';
import 'run.dart';
import 'session.dart';
import 'transport.dart';
import 'vector_index.dart';

/// A typed client for the QVAC worker contract (SDK 0.26.0).
///
/// Every one of the contract's 54 methods has a function here named as in
/// the JS SDK (`@qvac/sdk` 0.26.0), with typed results: text
/// ([completion], [QvacTextCalls.batchCompletion], [QvacTextCalls.decide],
/// [QvacTextCalls.rerank], ...), speech, vision, music, brain signals, the
/// runtime, sessions ([openSession]) and the registry. Long calls return a
/// [QvacRun]: the stream of what arrives, plus a `result` future, the way
/// the JS handles pair a stream with promises. `docs/COVERAGE.md` maps each
/// contract method to its function.
///
/// [api] holds every method again, typed by request and returning the
/// worker's JSON.
class QvacClient with QvacTextCalls, QvacAudioCalls, QvacVisionCalls, QvacRuntimeCalls {
  QvacClient(this.transport);

  final QvacTransport transport;

  /// Typed calls for all 54 methods of the contract, generated from it.
  @override
  late final QvacApi api = QvacApi(transport);

  /// Round-trips the worker; returns the number it echoes.
  Future<num> heartbeat() async {
    final reply = await transport.call({'type': 'heartbeat'});
    return reply['number'] as num? ?? 0;
  }

  // ------------------------------------------------------------ models

  /// Loads a model and returns the id later calls name it by.
  ///
  /// [modelSrc] is a local file path, an HTTP(S) URL, or a `registry://`
  /// source; a model made of several files (an AudioGen model) passes them
  /// in [modelConfig] instead. [modelType] is the canonical engine, such as
  /// [ModelType.llm] for a GGUF chat model.
  Future<String> loadModel({
    String? modelSrc,
    required String modelType,
    Map<String, Object?>? modelConfig,
    String? modelName,
    void Function(ModelProgress progress)? onProgress,
  }) async {
    final request = {
      'type': 'loadModel',
      // Measured 2026-12-10: the worker refuses a load with no modelSrc; for a
      // model named only in modelConfig (AudioGen) the JS SDK sends ''.
      'modelSrc': modelSrc ?? '',
      'modelType': modelType,
      'requestId': newRequestId(),
      'modelName': ?modelName,
      'modelConfig': ?modelConfig,
    };
    if (onProgress == null) return _modelIdOf(await transport.call(request));

    // With progress, download frames come first and the reply is the last frame.
    Map<String, Object?>? reply;
    await for (final frame in transport.callStream({...request, 'withProgress': true})) {
      if (frame['type'] == 'modelProgress') {
        onProgress(ModelProgress.fromJson(frame));
      } else if (frame['type'] == 'loadModel') {
        reply = frame;
      }
    }
    if (reply == null) throw QvacException.plain('MODEL_LOAD_FAILED', details: const {'reason': 'no reply'});
    return _modelIdOf(reply);
  }

  /// Loads a model from the QVAC registry, such as `QvacModels.QWEN3_600M_INST_Q4`,
  /// downloading and checking it first when it is not cached.
  Future<String> loadRegistryModel(
    QvacModel model, {
    Map<String, Object?>? modelConfig,
    void Function(ModelProgress progress)? onProgress,
  }) => loadModel(modelSrc: model.src, modelType: model.engine, modelConfig: modelConfig, onProgress: onProgress);

  Future<void> unloadModel(String modelId) async {
    await transport.call({'type': 'unloadModel', 'modelId': modelId});
  }

  /// Whether [models] and [loads] fit in this machine's memory together,
  /// before anything is downloaded or loaded. Each of [models] is checked as
  /// its own engine with no config; a model loaded with a config, or made of
  /// several files, goes in [loads] as it loads (see [QvacLoad]).
  Future<ModelFit> assessModelFit(List<QvacModel> models, {List<QvacLoad> loads = const []}) async {
    final reply = await transport.call({
      'type': 'assessModelFit',
      'models': [for (final m in models) QvacLoad.of(m).toJson(), for (final l in loads) l.toJson()],
    });
    return ModelFit(reply);
  }

  /// Downloads a model or other asset into the worker's cache without
  /// loading it; returns the asset id. [onProgress] gets download frames.
  Future<String> downloadAsset({required String assetSrc, void Function(ModelProgress progress)? onProgress}) async {
    Map<String, Object?>? reply;
    if (onProgress == null) {
      reply = await api.downloadAsset(assetSrc: assetSrc);
    } else {
      await for (final frame in api.downloadAssetWithProgress(assetSrc: assetSrc)) {
        if (frame['type'] == 'modelProgress') {
          onProgress(ModelProgress.fromJson(frame));
        } else if (frame['type'] == 'downloadAsset') {
          reply = frame;
        }
      }
    }
    final assetId = reply?['assetId'];
    if (reply?['success'] != true || assetId is! String) {
      throw QvacException.plain('DOWNLOAD_FAILED', details: reply ?? const {'reason': 'no reply'});
    }
    return assetId;
  }

  /// What the worker knows about a catalog model by its registry [name]
  /// (such as `QvacModels.WHISPER_TINY.name`): cached, loaded, sizes.
  Future<ModelInfo> getModelInfo({required String name}) async {
    final reply = await api.getModelInfo(name: name);
    final info = reply['modelInfo'];
    if (info is! Map<String, Object?>) {
      throw QvacException.plain('MODEL_NOT_FOUND', details: {...reply, 'name': name});
    }
    return ModelInfo(info);
  }

  /// Every model the worker's QVAC registry knows.
  Future<List<QvacModel>> modelRegistryList() async => _registryModels(await api.modelRegistryList());

  /// Registry models matching every filter given: free text in [filter], an
  /// [engine] such as [ModelType.llm], a [quantization] such as `Q4_K_M`, an
  /// [addon] such as `llm` or `whisper`.
  Future<List<QvacModel>> modelRegistrySearch({
    String? filter,
    String? engine,
    String? quantization,
    String? addon,
  }) async => _registryModels(
    await api.modelRegistrySearch(filter: filter, engine: engine, quantization: quantization, addon: addon),
  );

  /// One registry model by its path and source.
  Future<QvacModel> modelRegistryGetModel(String registryPath, String registrySource) async {
    final reply = await api.modelRegistryGetModel(registryPath: registryPath, registrySource: registrySource);
    final model = reply['model'];
    if (reply['success'] != true || model is! Map<String, Object?>) {
      throw QvacException.plain(
        'MODEL_NOT_FOUND',
        details: {...reply, 'registryPath': registryPath, 'registrySource': registrySource},
      );
    }
    return QvacModel.fromRegistryEntry(model);
  }

  List<QvacModel> _registryModels(Map<String, Object?> reply) {
    final models = reply['models'];
    if (reply['success'] != true || models is! List) {
      throw QvacException.plain('REGISTRY_QUERY_FAILED', details: reply);
    }
    return [for (final m in models) QvacModel.fromRegistryEntry(m as Map<String, Object?>)];
  }

  String _modelIdOf(Map<String, Object?> reply) {
    final modelId = reply['modelId'];
    if (reply['success'] != true || modelId is! String) {
      throw QvacException.plain('MODEL_LOAD_FAILED', details: reply);
    }
    return modelId;
  }

  /// Stops a call: by the [requestId] of a run (`run.requestId`), or every
  /// call on [modelId], optionally only one [kind] (`completion`,
  /// `transcribe`, ...). As the JS `cancel`.
  Future<void> cancel({String? requestId, String? modelId, String? kind, bool? clearCache}) async {
    if ((requestId == null) == (modelId == null)) {
      throw ArgumentError('Pass exactly one of requestId or modelId');
    }
    final reply = await transport.call({
      'type': 'cancel',
      if (requestId != null) ...{'operation': 'request', 'requestId': requestId, 'clearCache': ?clearCache},
      if (modelId != null) ...{'operation': 'broad', 'modelId': modelId, 'kind': ?kind},
    });
    if (reply['success'] != true) {
      throw QvacException.plain('CANCEL_FAILED', details: reply);
    }
  }

  // --------------------------------------------------------------- text

  /// A chat completion. The run streams each event (text deltas, tool calls,
  /// stats, done) and its `result` is the [CompletionFinal]. Cancelling the
  /// subscription stops generation. The model calls [tools] only when it was
  /// loaded with `modelConfig: {'tools': true}`.
  CompletionRun completion({
    required String modelId,
    required List<ChatMessage> history,
    Map<String, Object?>? generationParams,
    List<Map<String, Object?>>? tools,
    bool? captureThinking,
    bool? emitRawDeltas,
    Object? kvCache,
    Map<String, Object?>? responseFormat,
  }) {
    final requestId = newRequestId();
    final folder = CompletionFolder();
    return CompletionRun(
      requestId: requestId,
      open: () => api.completionStream(
        modelId: modelId,
        history: [for (final m in history) m.toJson()],
        stream: true,
        requestId: requestId,
        generationParams: generationParams,
        tools: tools,
        captureThinking: captureThinking,
        emitRawDeltas: emitRawDeltas,
        kvCache: kvCache,
        responseFormat: responseFormat,
      ),
      read: folder.read,
      finish: folder.finish,
    );
  }

  /// Convenience: the whole reply text of a completion.
  Future<String> complete({required String modelId, required List<ChatMessage> history}) async =>
      (await completion(modelId: modelId, history: history).result).contentText;

  /// One embedding vector for [text], with the worker's numbers.
  Future<EmbedResult> embed({required String modelId, required String text}) async =>
      embedResultOf(await api.embed(modelId: modelId, text: text));

  /// One vector per input, in input order.
  Future<EmbedBatchResult> embedBatch({required String modelId, required List<String> inputs}) async =>
      embedBatchResultOf(await api.embedBatch(modelId: modelId, inputs: inputs));

  /// Translates [text] (streamed token by token) or each of [texts] (whole
  /// translations, no tokens) with a loaded model. [modelType] says which
  /// kind of model [modelId] is: `nmt` (a Bergamot or other NMT model, one
  /// fixed language pair, so no [from], [to] or [context]) or `llm` (a chat
  /// model prompted to translate). Without [from] the worker detects the
  /// source language.
  TranslateRun translate({
    required String modelId,
    required String modelType,
    String? text,
    List<String>? texts,
    String? from,
    String? to,
    String? context,
  }) {
    if ((text == null) == (texts == null)) throw ArgumentError('Pass exactly one of text or texts');
    if ((modelType == 'nmt' || modelType == 'nmtcpp-translation') && (from ?? to ?? context) != null) {
      throw ArgumentError('An NMT model translates one fixed language pair: pass from, to and context only with llm');
    }
    final batch = texts != null;
    final requestId = newRequestId();
    final out = <String>[];
    final single = StringBuffer();
    Map<String, Object?>? stats;
    return TranslateRun(
      requestId: requestId,
      open: () => api.translate(
        modelId: modelId,
        modelType: modelType,
        stream: !batch,
        text: texts ?? text!,
        from: from,
        to: to,
        context: context,
        requestId: requestId,
      ),
      read: (frame, emit) {
        throwIfFrameError(frame, 'Translation', 'TRANSLATION_FAILED');
        if (frame['done'] == true) {
          stats = frame['stats'] as Map<String, Object?>?;
          return true;
        }
        final token = frame['token'] as String? ?? '';
        if (batch) {
          out.add(token);
        } else {
          single.write(token);
          if (token.isNotEmpty) emit(token);
        }
        return false;
      },
      finish: () => Translation(translations: batch ? List.unmodifiable(out) : [single.toString()], stats: stats),
    );
  }

  // -------------------------------------------------------------- speech

  /// Transcribes a whole recording: a file the worker can read, or its bytes
  /// (WAV, or whatever the model was loaded to take). With [metadata] the
  /// [Transcription] also carries timed segments.
  Future<Transcription> transcribe({
    required String modelId,
    required QvacMedia audioChunk,
    String? prompt,
    bool metadata = false,
  }) {
    final requestId = newRequestId();
    final text = StringBuffer();
    final segments = <TranscribeSegment>[];
    Map<String, Object?>? stats;
    return QvacRun<void, Transcription>(
      requestId: requestId,
      open: () => api.transcribe(
        modelId: modelId,
        audioChunk: audioChunk.toJson(),
        prompt: prompt,
        metadata: metadata ? true : null,
        requestId: requestId,
      ),
      read: (frame, _) {
        throwIfFrameError(frame, 'Transcription', 'TRANSCRIPTION_FAILED');
        if (frame['text'] case final String t) text.write(t);
        if (frame['segment'] case final Map<String, Object?> s) segments.add(TranscribeSegment(s));
        if (frame['done'] != true) return false;
        stats = frame['stats'] as Map<String, Object?>?;
        return true;
      },
      // With metadata the worker sends segments, not text: the text joins them.
      finish: () => Transcription(
        text: text.isEmpty ? segments.map((s) => s.text).join() : text.toString(),
        segments: List.unmodifiable(segments),
        stats: stats,
      ),
    ).result;
  }

  /// Live transcription: [audio] is raw PCM in the format the model was
  /// loaded with (`modelConfig.audioFormat`, such as `s16le` or `f32le` at
  /// 16 kHz mono). Yields each piece of recognised text; ends when the
  /// worker is done. Cancelling the subscription stops both directions at
  /// once, even while the worker is waiting for audio.
  Stream<String> transcribeStream({required String modelId, required Stream<List<int>> audio, String? prompt}) {
    final requestId = newRequestId();
    return QvacRun<String, void>(
      requestId: requestId,
      open: () => api.transcribeStream(modelId: modelId, prompt: prompt, requestId: requestId, upstream: audio),
      read: (frame, emit) {
        throwIfFrameError(frame, 'Transcription', 'TRANSCRIPTION_FAILED');
        if (frame['done'] == true) return true;
        final text = frame['text'];
        if (text is String && text.trim().isNotEmpty) emit(text);
        return false;
      },
      finish: () {},
    );
  }

  /// Speaks [text] with a loaded text-to-speech model. The run streams the
  /// audio as it is made ([SpeechChunk]s) and its `result` is all of it as
  /// one [Speech]. [voice] picks a baked voice, such as Supertonic's `F1`;
  /// [options] carries any other field of the contract's `textToSpeech`.
  TextToSpeechRun textToSpeech({
    required String modelId,
    required String text,
    String? voice,
    bool? sentenceStream,
    Map<String, Object?>? options,
  }) {
    final requestId = newRequestId();
    final all = <Int16List>[];
    int? sampleRate;
    Map<String, Object?>? stats;
    return TextToSpeechRun(
      requestId: requestId,
      open: () => transport.callStream({
        ...?options,
        'type': 'textToSpeech',
        'modelId': modelId,
        'text': text,
        'inputType': 'text',
        'stream': true,
        'requestId': requestId,
        'voice': ?voice,
        'sentenceStream': ?sentenceStream,
      }),
      read: (frame, emit) {
        throwIfFrameError(frame, 'Speech', 'TTS_FAILED');
        sampleRate ??= (frame['sampleRate'] as num?)?.toInt();
        if (frame['stats'] case final Map<String, Object?> s) stats = s;
        final samples = _speechSamples(frame);
        if (samples.isNotEmpty) {
          all.add(samples);
          emit(
            SpeechChunk(
              samples: samples,
              sampleRate: sampleRate,
              sentence: frame['sentenceChunk'] as String?,
              chunkIndex: (frame['chunkIndex'] as num?)?.toInt(),
              isLast: frame['isLast'] as bool?,
            ),
          );
        }
        return frame['done'] == true;
      },
      finish: () {
        final joined = Int16List(all.fold<int>(0, (n, c) => n + c.length));
        var at = 0;
        for (final c in all) {
          joined.setAll(at, c);
          at += c.length;
        }
        return Speech(samples: joined, sampleRate: sampleRate, stats: stats);
      },
    );
  }

  /// Streaming speech, the other direction of [transcribeStream]: [text]
  /// arrives in pieces (a chat model's deltas, say) and the audio comes back
  /// as it is made, each [SpeechChunk] with its sample rate. Ends when the
  /// worker is done; cancelling the subscription stops both directions at
  /// once, even while the worker is waiting for more text.
  ///
  /// [accumulateSentences] makes the worker wait for whole sentences before
  /// speaking, which suits token deltas. [voice] picks a baked voice, such as
  /// Supertonic's `F1` or `M1`. Every other option of the contract is on
  /// `api.textToSpeechStream`.
  Stream<SpeechChunk> textToSpeechStream({
    required String modelId,
    required Stream<String> text,
    bool? accumulateSentences,
    String? voice,
  }) {
    int? sampleRate;
    StreamSubscription<Map<String, Object?>>? sub;
    late final StreamController<SpeechChunk> out;
    // A controller, not `async*`: an `async*` body sees a cancel only at its
    // next `yield`, and a worker waiting for text sends nothing.
    out = StreamController<SpeechChunk>(
      onListen: () {
        sub = api
            .textToSpeechStream(
              modelId: modelId,
              accumulateSentences: accumulateSentences,
              voice: voice,
              upstream: text.where((t) => t.isNotEmpty).map(utf8.encode),
            )
            .listen(
              (frame) {
                final Int16List samples;
                try {
                  samples = _speechSamples(frame);
                } on QvacException catch (e, st) {
                  out.addError(e, st);
                  return;
                }
                sampleRate = (frame['sampleRate'] as num?)?.toInt() ?? sampleRate;
                if (samples.isNotEmpty) {
                  out.add(
                    SpeechChunk(
                      samples: samples,
                      sampleRate: sampleRate,
                      sentence: frame['sentenceChunk'] as String?,
                      chunkIndex: (frame['chunkIndex'] as num?)?.toInt(),
                      isLast: frame['isLast'] as bool?,
                    ),
                  );
                }
                if (frame['done'] == true) {
                  unawaited(sub?.cancel());
                  unawaited(out.close());
                }
              },
              onError: out.addError,
              onDone: out.close,
            );
      },
      onPause: () => sub?.pause(),
      onResume: () => sub?.resume(),
      onCancel: () => sub?.cancel(),
    );
    return out.stream;
  }

  // --------------------------------------------------------------- vision

  /// Reads the text in an image with a loaded OCR model (such as
  /// `QvacModels.OCR_LATIN`). The run streams blocks as they are found and
  /// its `result` holds them all. [paragraph] merges lines into paragraphs.
  OcrRun ocr({required String modelId, required QvacMedia image, bool? paragraph}) {
    final requestId = newRequestId();
    final blocks = <OcrTextBlock>[];
    Map<String, Object?>? stats;
    return OcrRun(
      requestId: requestId,
      open: () => api.ocrStream(
        modelId: modelId,
        image: image.toJson(),
        options: paragraph == null ? null : {'paragraph': paragraph},
        requestId: requestId,
      ),
      read: (frame, emit) {
        throwIfFrameError(frame, 'OCR', 'OCR_FAILED');
        final found = frame['blocks'];
        if (found is List && found.isNotEmpty) {
          final batch = [for (final b in found) OcrTextBlock(b as Map<String, Object?>)];
          blocks.addAll(batch);
          emit(batch);
        }
        if (frame['done'] != true) return false;
        stats = frame['stats'] as Map<String, Object?>?;
        return true;
      },
      finish: () => OcrResult(blocks: List.unmodifiable(blocks), stats: stats),
    );
  }

  /// Generates images with a loaded diffusion model. The run streams a
  /// [DiffusionProgressTick] per step; its `result` holds the encoded images.
  /// [initImage] (encoded image bytes) turns it into image-to-image; [options]
  /// carries any other field of the contract's `diffusionStream`.
  DiffusionRun diffusion({
    required String modelId,
    required String prompt,
    String? negativePrompt,
    int? width,
    int? height,
    int? steps,
    int? seed,
    double? cfgScale,
    double? guidance,
    String? samplingMethod,
    List<int>? initImage,
    double? strength,
    int? batchCount,
    Map<String, Object?>? options,
  }) {
    final requestId = newRequestId();
    final outputs = <Uint8List>[];
    Map<String, Object?>? stats;
    return DiffusionRun(
      requestId: requestId,
      open: () => transport.callStream({
        ...?options,
        'type': 'diffusionStream',
        'modelId': modelId,
        'prompt': prompt,
        'requestId': requestId,
        'negativePrompt': ?negativePrompt,
        'width': ?width,
        'height': ?height,
        'steps': ?steps,
        'seed': ?seed,
        'cfgScale': ?cfgScale,
        'guidance': ?guidance,
        'samplingMethod': ?samplingMethod,
        'initImage': ?(initImage == null ? null : base64Encode(initImage)),
        'strength': ?strength,
        'batchCount': ?batchCount,
      }),
      read: (frame, emit) {
        throwIfFrameError(frame, 'Image generation', 'DIFFUSION_FAILED');
        final step = frame['step'], total = frame['totalSteps'], elapsed = frame['elapsedMs'];
        if (step is num && total is num && elapsed is num) {
          emit(DiffusionProgressTick(step: step.toInt(), totalSteps: total.toInt(), elapsedMs: elapsed.toDouble()));
        }
        if (frame['data'] case final String data) outputs.add(base64Decode(data));
        if (frame['done'] != true) return false;
        stats = frame['stats'] as Map<String, Object?>?;
        return true;
      },
      finish: () => DiffusionResult(outputs: List.unmodifiable(outputs), stats: stats),
    );
  }

  // ------------------------------------------------------------- training

  /// Finetunes (LoRA) a loaded model. Without [operation], or with `start`
  /// or `resume`, the run streams [FinetuneProgress] and its `result` is the
  /// final [FinetuneResult]. With `pause`, `cancel` or `getState` the run has
  /// no progress and its `result` is the worker's answer; `getState` takes the
  /// [options] of the run it asks about, as the contract requires.
  FinetuneRun finetune({required String modelId, FinetuneOptions? options, String? operation}) {
    final requestId = newRequestId();
    if (operation == 'getState' && options == null) {
      throw ArgumentError('getState needs the options of the run it asks about');
    }
    if (operation == 'pause' || operation == 'cancel' || operation == 'getState') {
      return FinetuneRun.done(
        requestId: requestId,
        value: api
            .finetune(modelId: modelId, operation: operation, options: options?.toJson(), requestId: requestId)
            .then(_finetuneResultOf),
      );
    }
    if (options == null) throw ArgumentError('A finetune run needs options');
    FinetuneResult? last;
    return FinetuneRun(
      requestId: requestId,
      open: () => api.finetuneWithProgress(
        modelId: modelId,
        operation: operation,
        options: options.toJson(),
        requestId: requestId,
      ),
      read: (frame, emit) {
        switch (frame['type']) {
          case 'finetune:progress':
            emit(FinetuneProgress(frame));
            return false;
          case 'finetune':
            last = _finetuneResultOf(frame);
            return true;
          default:
            throw QvacException.plain('INVALID_REPLY', details: frame);
        }
      },
      finish: () => last!,
    );
  }

  static FinetuneResult _finetuneResultOf(Map<String, Object?> reply) {
    if (reply['type'] != 'finetune') {
      throw QvacException.plain('INVALID_REPLY', details: reply);
    }
    return FinetuneResult(reply);
  }

  // ------------------------------------------------------------ retrieval

  /// An empty vector index in the worker's memory; see [VectorIndex]. With
  /// `embed`/`embedBatch` it is how QVAC 0.26.0 does retrieval (RAG).
  Future<VectorIndex> createVectorIndex({required int dim, String? storage}) =>
      VectorIndex.create(api, dim: dim, storage: storage);

  /// A vector index snapshot written by `VectorIndex.write`.
  Future<VectorIndex> loadVectorIndex({required String path}) => VectorIndex.load(api, path: path);

  // ------------------------------------------------------------- sessions

  /// Opens a caller session on this worker (the JS `openSession`): a
  /// [QvacSession] is a client whose calls run as that session, with their
  /// own model leases, cancelled together by `session.close()`. [grant]
  /// limits what it may do; [name] labels it in the worker's logs. Usable at
  /// once: its calls wait for `session.opened`.
  QvacSession openSession({String? name, List<String>? grant}) => QvacSession.open(transport, name: name, grant: grant);

  // ------------------------------------------------------------------ raw

  /// Any request-reply method of the contract, by its raw JSON payload.
  Future<Map<String, Object?>> call(Map<String, Object?> payload) => transport.call(payload);

  /// Any server-stream method of the contract, by its raw JSON payload.
  Stream<Map<String, Object?>> callStream(Map<String, Object?> payload) => transport.callStream(payload);

  Future<void> close() => transport.close();
}

/// The samples of a TTS frame: base64 little-endian int16 in `pcm`, or a
/// number list in `buffer` (older workers, float engines).
Int16List _speechSamples(Map<String, Object?> frame) {
  final pcm = frame['pcm'];
  if (pcm is String) {
    final Uint8List bytes;
    try {
      bytes = base64Decode(pcm);
    } on FormatException catch (e) {
      throw QvacException.plain('INVALID_REPLY', details: {'reason': 'speech frame has invalid PCM: ${e.message}'});
    }
    if (bytes.length.isOdd) {
      throw QvacException.plain(
        'INVALID_REPLY',
        details: {'reason': 'speech frame has ${bytes.length} PCM bytes, not whole samples'},
      );
    }
    final data = ByteData.sublistView(bytes);
    final samples = Int16List(bytes.length ~/ 2);
    for (var i = 0; i < samples.length; i++) {
      samples[i] = data.getInt16(i * 2, Endian.little);
    }
    return samples;
  }
  final buffer = frame['buffer'];
  if (buffer is List && buffer.isNotEmpty) {
    return Int16List.fromList([for (final s in buffer) (s as num).toInt()]);
  }
  return Int16List(0);
}

final Random _random = Random.secure();

/// A random UUIDv4, the request id format the other QVAC clients send.
String newRequestId() {
  final b = List<int>.generate(16, (_) => _random.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  String hex(int from, int to) => [for (var i = from; i < to; i++) b[i].toRadixString(16).padLeft(2, '0')].join();
  return '${hex(0, 4)}-${hex(4, 6)}-${hex(6, 8)}-${hex(8, 10)}-${hex(10, 16)}';
}
