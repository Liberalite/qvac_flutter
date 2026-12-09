import 'dart:convert';
import 'dart:typed_data';

import 'errors.dart';
import 'models.dart';
import 'run.dart';

/// Audio or an image for `transcribe` and `ocr`: a file the worker reads, or
/// bytes sent with the request. The JS SDK takes a path string or a Buffer.
sealed class QvacMedia {
  const QvacMedia();

  /// A file on the worker's machine (for the on-device worker, this one).
  const factory QvacMedia.file(String path) = QvacFile;

  /// The bytes themselves, sent base64-encoded as the JS SDK does.
  factory QvacMedia.bytes(List<int> bytes) = QvacBytes;

  /// The contract's `{type, value}` shape.
  Map<String, Object?> toJson();
}

class QvacFile extends QvacMedia {
  const QvacFile(this.path);
  final String path;

  @override
  Map<String, Object?> toJson() => {'type': 'filePath', 'value': path};
}

class QvacBytes extends QvacMedia {
  QvacBytes(List<int> bytes) : bytes = Uint8List.fromList(bytes);
  final Uint8List bytes;

  @override
  Map<String, Object?> toJson() => {'type': 'base64', 'value': base64Encode(bytes)};
}

double? _double(Object? v) => (v as num?)?.toDouble();
int? _int(Object? v) => (v as num?)?.toInt();
List<double> _vector(Object? v) => [for (final x in v as List) (x as num).toDouble()];

// ---------------------------------------------------------------- completion

/// The numbers of a `completionStats` event.
class CompletionStats {
  const CompletionStats(this.raw);

  /// Every field the worker sent.
  final Map<String, Object?> raw;

  double? get tokensPerSecond => _double(raw['tokensPerSecond']);
  double? get timeToFirstToken => _double(raw['timeToFirstToken']);
  int? get promptTokens => _int(raw['promptTokens']);
  int? get generatedTokens => _int(raw['generatedTokens']);
  int? get cacheTokens => _int(raw['cacheTokens']);

  /// `cpu`, `gpu` or `npu`, when the worker says.
  String? get backendDevice => raw['backendDevice'] as String?;
}

/// The whole answer of a completion: the JS SDK's `CompletionFinal`.
class CompletionFinal {
  const CompletionFinal({
    required this.contentText,
    this.thinkingText,
    this.toolCalls = const [],
    this.toolErrors = const [],
    this.stats,
    this.stopReason,
    this.fullText,
  });

  /// The reply text, without thinking blocks or tool-call markup.
  final String contentText;

  /// The thinking text, when the model produced some and it was captured.
  final String? thinkingText;

  /// Each `{id, name, arguments}` call the model made.
  final List<Map<String, Object?>> toolCalls;

  /// Each `{code, message}` tool-call region the worker could not parse.
  final List<Map<String, Object?>> toolErrors;
  final CompletionStats? stats;

  /// `eos`, `length`, `stopSequence` or `cancelled`.
  final String? stopReason;

  /// The model's raw output (the JS `raw.fullText`), when the worker sent it.
  final String? fullText;
}

/// A running completion. Listen to it (or [events]) for each event as it
/// comes; await [result] for the [CompletionFinal]. The JS SDK names that
/// promise `final`, a reserved word in Dart.
class CompletionRun extends QvacRun<CompletionEvent, CompletionFinal> {
  CompletionRun({required super.requestId, required super.open, required super.read, required super.finish});

  /// The ordered events: this run itself.
  Stream<CompletionEvent> get events => this;
}

/// Folds completion frames into events and a [CompletionFinal].
class CompletionFolder {
  final _content = StringBuffer();
  final _thinking = StringBuffer();
  final _calls = <Map<String, Object?>>[];
  final _errors = <Map<String, Object?>>[];
  CompletionStats? _stats;
  String? _stopReason;
  String? _fullText;
  var _sawThinking = false;

  bool read(Map<String, Object?> frame, void Function(CompletionEvent) emit) {
    final events = frame['events'];
    var done = frame['done'] == true;
    if (events is List) {
      for (final e in events) {
        if (e is! Map<String, Object?>) continue;
        final event = CompletionEvent.fromJson(e);
        emit(event);
        switch (event.type) {
          case CompletionEventType.contentDelta:
            _content.write(event.text);
          case CompletionEventType.thinkingDelta:
            _sawThinking = true;
            _thinking.write(event.text);
          case CompletionEventType.toolCall:
            if (event.toolCall case final call?) _calls.add(call);
          case CompletionEventType.toolError:
            if (e['error'] case final Map<String, Object?> error) _errors.add(error);
          case CompletionEventType.completionStats:
            if (event.stats case final stats?) _stats = CompletionStats(stats);
          case CompletionEventType.completionDone:
            done = true;
            _stopReason = event.stopReason;
            if (e['raw'] case {'fullText': final String text}) _fullText = text;
            if (event.stopReason == 'error') {
              final error = e['error'];
              final message = error is Map ? error['message'] : null;
              throw QvacException(
                'Completion failed: ${message ?? 'no reason given'}',
                code: 'COMPLETION_FAILED',
                details: e,
              );
            }
          case CompletionEventType.rawDelta:
          case CompletionEventType.unknown:
            break;
        }
      }
    }
    return done;
  }

  CompletionFinal finish() => CompletionFinal(
    contentText: _content.toString(),
    thinkingText: _sawThinking ? _thinking.toString() : null,
    toolCalls: List.unmodifiable(_calls),
    toolErrors: List.unmodifiable(_errors),
    stats: _stats,
    stopReason: _stopReason,
    fullText: _fullText,
  );
}

// ---------------------------------------------------------------- embeddings

/// One vector from `embed`, with the worker's numbers.
class EmbedResult {
  const EmbedResult(this.embedding, {this.stats});
  final List<double> embedding;

  /// `totalTime`, `tokensPerSecond`, `totalTokens`, `backendDevice`, ...
  final Map<String, Object?>? stats;
}

/// One vector per input from `embedBatch`, in input order.
class EmbedBatchResult {
  const EmbedBatchResult(this.embedding, {this.stats});
  final List<List<double>> embedding;
  final Map<String, Object?>? stats;
}

EmbedResult embedResultOf(Map<String, Object?> reply) {
  final raw = reply['embedding'];
  if (reply['success'] == false || raw is! List) {
    throw QvacException('Embedding failed: ${reply['error'] ?? 'no vector'}', code: 'EMBED_FAILED', details: reply);
  }
  // A one-text request may come back as [[...]] from older workers.
  final vector = raw.isNotEmpty && raw.first is List ? raw.first : raw;
  return EmbedResult(_vector(vector), stats: reply['stats'] as Map<String, Object?>?);
}

EmbedBatchResult embedBatchResultOf(Map<String, Object?> reply) {
  final raw = reply['embedding'];
  if (reply['success'] == false || raw is! List) {
    throw QvacException('Embedding failed: ${reply['error'] ?? 'no vectors'}', code: 'EMBED_FAILED', details: reply);
  }
  return EmbedBatchResult([for (final v in raw) _vector(v)], stats: reply['stats'] as Map<String, Object?>?);
}

// ------------------------------------------------------------- transcription

/// One piece of a transcript with its timing, from `transcribe(metadata: true)`.
class TranscribeSegment {
  const TranscribeSegment(this.raw);
  final Map<String, Object?> raw;

  String get text => raw['text'] as String? ?? '';
  double get startMs => _double(raw['startMs']) ?? 0;
  double get endMs => _double(raw['endMs']) ?? 0;
  int? get id => _int(raw['id']);

  /// Whisper's language guess, when it reports one.
  String? get language => raw['language'] as String?;
}

/// What `transcribe` heard: the text, the segments when asked for (the text
/// then joins them), and the engine's numbers (the JS call's awaited value
/// plus its `stats`).
class Transcription {
  const Transcription({required this.text, this.segments = const [], this.stats});
  final String text;
  final List<TranscribeSegment> segments;
  final Map<String, Object?>? stats;
}

// ---------------------------------------------------------------- translation

/// What `translate` produced: one entry per input, and those entries joined
/// by newlines, as the JS handle's `translations` and `text`.
class Translation {
  const Translation({required this.translations, this.stats});
  final List<String> translations;
  final Map<String, Object?>? stats;
  String get text => translations.join('\n');
}

/// A running translation: its tokens as they come (the JS `tokenStream`;
/// empty for a batch, which arrives whole) and the [Translation].
class TranslateRun extends QvacRun<String, Translation> {
  TranslateRun({required super.requestId, required super.open, required super.read, required super.finish});

  Stream<String> get tokenStream => this;
  Future<String> get text => result.then((t) => t.text);
  Future<List<String>> get translations => result.then((t) => t.translations);
}

// ----------------------------------------------------------------------- OCR

/// One block of text found in an image.
class OcrTextBlock {
  const OcrTextBlock(this.raw);
  final Map<String, Object?> raw;

  String get text => raw['text'] as String? ?? '';

  /// Where the block sits, as the engine reports it; null when it does not.
  List<double>? get bbox {
    final b = raw['bbox'];
    return b is List
        ? [
            for (final x in b)
              if (x is num) x.toDouble(),
          ]
        : null;
  }

  double? get confidence => _double(raw['confidence']);

  @override
  String toString() => 'OcrTextBlock($text)';
}

class OcrResult {
  const OcrResult({required this.blocks, this.stats});
  final List<OcrTextBlock> blocks;

  /// `detectionTime`, `recognitionTime`, `totalTime`.
  final Map<String, Object?>? stats;
  String get text => blocks.map((b) => b.text).join('\n');
}

/// A running OCR call: blocks as they are found (the JS `blockStream`) and
/// the [OcrResult].
class OcrRun extends QvacRun<List<OcrTextBlock>, OcrResult> {
  OcrRun({required super.requestId, required super.open, required super.read, required super.finish});

  Stream<List<OcrTextBlock>> get blockStream => this;
  Future<List<OcrTextBlock>> get blocks => result.then((r) => r.blocks);
}

// ------------------------------------------------------------------ diffusion

/// One step of an image generation, the JS `DiffusionProgressTick`.
class DiffusionProgressTick {
  const DiffusionProgressTick({required this.step, required this.totalSteps, required this.elapsedMs});
  final int step;
  final int totalSteps;
  final double elapsedMs;

  @override
  String toString() => 'step $step of $totalSteps';
}

class DiffusionResult {
  const DiffusionResult({required this.outputs, this.stats});

  /// Each generated image, encoded as the engine wrote it (PNG).
  final List<Uint8List> outputs;
  final Map<String, Object?>? stats;
}

/// A running image generation: progress ticks (the JS `progressStream`) and
/// the images (`outputs`).
class DiffusionRun extends QvacRun<DiffusionProgressTick, DiffusionResult> {
  DiffusionRun({required super.requestId, required super.open, required super.read, required super.finish});

  Stream<DiffusionProgressTick> get progressStream => this;
  Future<List<Uint8List>> get outputs => result.then((r) => r.outputs);
}

// ------------------------------------------------------------------- finetune

/// Where a finetune's validation data comes from.
class FinetuneValidation {
  const FinetuneValidation.none() : _json = const {'type': 'none'};
  FinetuneValidation.split(double fraction) : _json = {'type': 'split', 'fraction': fraction};
  FinetuneValidation.dataset(String path) : _json = {'type': 'dataset', 'path': path};
  final Map<String, Object?> _json;
  Map<String, Object?> toJson() => _json;
}

/// The main options of a finetune run (LoRA on a loaded LLM). Every other
/// option of the contract goes in [extra].
class FinetuneOptions {
  const FinetuneOptions({
    required this.trainDatasetDir,
    required this.outputParametersDir,
    this.validation,
    this.numberOfEpochs,
    this.learningRate,
    this.contextLength,
    this.batchSize,
    this.microBatchSize,
    this.assistantLossOnly,
    this.loraRank,
    this.loraAlpha,
    this.checkpointSaveDir,
    this.checkpointSaveSteps,
    this.extra = const {},
  });

  final String trainDatasetDir;
  final String outputParametersDir;
  final FinetuneValidation? validation;
  final int? numberOfEpochs;
  final double? learningRate;
  final int? contextLength;
  final int? batchSize;
  final int? microBatchSize;
  final bool? assistantLossOnly;
  final int? loraRank;
  final double? loraAlpha;
  final String? checkpointSaveDir;
  final int? checkpointSaveSteps;
  final Map<String, Object?> extra;

  Map<String, Object?> toJson() => {
    ...extra,
    'trainDatasetDir': trainDatasetDir,
    'outputParametersDir': outputParametersDir,
    'validation': ?validation?.toJson(),
    'numberOfEpochs': ?numberOfEpochs,
    'learningRate': ?learningRate,
    'contextLength': ?contextLength,
    'batchSize': ?batchSize,
    'microBatchSize': ?microBatchSize,
    'assistantLossOnly': ?assistantLossOnly,
    'loraRank': ?loraRank,
    'loraAlpha': ?loraAlpha,
    'checkpointSaveDir': ?checkpointSaveDir,
    'checkpointSaveSteps': ?checkpointSaveSteps,
  };
}

/// One progress report of a finetune run.
class FinetuneProgress {
  const FinetuneProgress(this.raw);
  final Map<String, Object?> raw;

  bool get isTrain => raw['isTrain'] as bool? ?? false;
  double? get loss => _double(raw['loss']);
  double? get accuracy => _double(raw['accuracy']);
  int get globalSteps => _int(raw['globalSteps']) ?? 0;
  int get currentEpoch => _int(raw['currentEpoch']) ?? 0;
  int get currentBatch => _int(raw['currentBatch']) ?? 0;
  int get totalBatches => _int(raw['totalBatches']) ?? 0;
  double get elapsedMs => _double(raw['elapsedMs']) ?? 0;
  double get etaMs => _double(raw['etaMs']) ?? 0;
}

/// A finetune's state: `IDLE`, `RUNNING`, `PAUSED`, `CANCELLED` or `COMPLETED`.
class FinetuneResult {
  const FinetuneResult(this.raw);
  final Map<String, Object?> raw;

  String get status => raw['status'] as String? ?? 'IDLE';
  Map<String, Object?>? get stats => raw['stats'] as Map<String, Object?>?;
}

/// A finetune: progress as it trains (the JS `progressStream`) and the
/// [FinetuneResult]. For `pause`, `cancel` and `getState` the stream is empty
/// and the result is the worker's reply.
class FinetuneRun extends QvacRun<FinetuneProgress, FinetuneResult> {
  FinetuneRun({required super.requestId, required super.open, required super.read, required super.finish});
  FinetuneRun.done({required super.requestId, required super.value}) : super.done();

  Stream<FinetuneProgress> get progressStream => this;
}

// ------------------------------------------------------------- text to speech

/// All of one `textToSpeech` call's audio: signed 16-bit mono PCM.
class Speech {
  const Speech({required this.samples, this.sampleRate, this.stats});
  final Int16List samples;
  final int? sampleRate;
  final Map<String, Object?>? stats;

  /// Seconds of audio, when the rate is known.
  double? get seconds => sampleRate == null || sampleRate == 0 ? null : samples.length / sampleRate!;

  /// The audio as a 16-bit mono WAV file, ready for any audio player.
  Uint8List toWav() => wavBytes(samples, sampleRate ?? 16000);
}

/// A running `textToSpeech` call: audio chunks as they are made (the JS
/// `chunkStream`) and all of it as one [Speech].
class TextToSpeechRun extends QvacRun<SpeechChunk, Speech> {
  TextToSpeechRun({required super.requestId, required super.open, required super.read, required super.finish});

  Stream<SpeechChunk> get chunkStream => this;
  Future<int?> get sampleRate => result.then((s) => s.sampleRate);
}

/// [samples] (signed 16-bit mono) as a WAV file at [sampleRate].
Uint8List wavBytes(Int16List samples, int sampleRate) {
  final data = samples.length * 2;
  final b = ByteData(44 + data);
  void tag(int at, String s) {
    for (var i = 0; i < 4; i++) {
      b.setUint8(at + i, s.codeUnitAt(i));
    }
  }

  tag(0, 'RIFF');
  b.setUint32(4, 36 + data, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  b.setUint32(16, 16, Endian.little);
  b.setUint16(20, 1, Endian.little); // PCM
  b.setUint16(22, 1, Endian.little); // mono
  b.setUint32(24, sampleRate, Endian.little);
  b.setUint32(28, sampleRate * 2, Endian.little);
  b.setUint16(32, 2, Endian.little);
  b.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  b.setUint32(40, data, Endian.little);
  for (var i = 0; i < samples.length; i++) {
    b.setInt16(44 + i * 2, samples[i], Endian.little);
  }
  return b.buffer.asUint8List();
}

// -------------------------------------------------------------- model status

/// What the worker knows about a catalog model: `getModelInfo`.
class ModelInfo {
  const ModelInfo(this.raw);
  final Map<String, Object?> raw;

  String get name => raw['name'] as String? ?? '';
  String get modelId => raw['modelId'] as String? ?? '';
  bool get isCached => raw['isCached'] as bool? ?? false;
  bool get isLoaded => raw['isLoaded'] as bool? ?? false;
  int get expectedSize => _int(raw['expectedSize']) ?? 0;
  int? get actualSize => _int(raw['actualSize']);
}

// --------------------------------------------------------------- vector index

/// One search hit: the id a vector was added under, and its dot-product score.
class VectorIndexHit {
  const VectorIndexHit({required this.id, required this.score});
  factory VectorIndexHit.fromJson(Map<String, Object?> json) =>
      VectorIndexHit(id: '${json['id']}', score: _double(json['score']) ?? 0);

  /// The id as a decimal string (ids are unsigned 64-bit numbers).
  final String id;
  final double score;

  @override
  String toString() => 'VectorIndexHit($id, ${score.toStringAsFixed(4)})';
}
