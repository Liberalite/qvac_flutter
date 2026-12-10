import 'dart:async';
import 'dart:typed_data';

import '../client.dart' show newRequestId;
import '../errors.dart';
import '../generated/api.g.dart';
import '../results.dart';
import '../run.dart';
import 'common.dart';

/// Music and brain-signal calls of `@qvac/sdk` 0.26.0: `audioGen`,
/// `audioEdit`, `audioUnderstand` (an AudioGen model such as ACE-Step or
/// MiniMax), `bciTranscribe` and `bciTranscribeStream` (a BCI model).
mixin QvacAudioCalls {
  /// The generated calls this mixin is built on.
  QvacApi get api;

  /// Makes music with a loaded AudioGen model from a [caption] and optional
  /// [lyrics]. The run streams [AudioGenProgress] and its `result` holds the
  /// audio (interleaved signed 16-bit PCM), the file asked for with
  /// [outputFormat] (`QvacAudioGenOutputFormat`), the numbers and the backend
  /// that ran it. [sourceAudio] and [referenceAudio] are a file the worker
  /// reads or 48 kHz stereo float PCM bytes; [options] carries any other
  /// field of the contract's `audioGenStream`.
  AudioGenRun audioGen({
    required String modelId,
    required String caption,
    String? lyrics,
    double? duration,
    int? seed,
    int? bpm,
    String? keyScale,
    String? timeSignature,
    String? vocalLanguage,
    String? taskType,
    String? track,
    int? inferenceSteps,
    List<int>? audioCodes,
    QvacMedia? sourceAudio,
    QvacMedia? referenceAudio,
    String? outputFormat,
    Map<String, Object?>? options,
  }) {
    final requestId = newRequestId();
    return _audioRun('audioGenStream', requestId, outputFormat != null, {
      ...?options,
      'type': 'audioGenStream',
      'modelId': modelId,
      'caption': caption,
      'requestId': requestId,
      'lyrics': ?lyrics,
      'duration': ?duration,
      'seed': ?seed,
      'bpm': ?bpm,
      'keyScale': ?keyScale,
      'timeSignature': ?timeSignature,
      'vocalLanguage': ?vocalLanguage,
      'taskType': ?taskType,
      'track': ?track,
      'inferenceSteps': ?inferenceSteps,
      'audioCodes': ?audioCodes,
      'sourceAudio': ?sourceAudio?.toJson(),
      'referenceAudio': ?referenceAudio?.toJson(),
      'outputFormat': ?outputFormat,
    });
  }

  /// Edits [sourceAudio] with a loaded ACE-Step model: [operations] run in
  /// order ([AudioEditOperation.flowEdit] re-conditions the whole clip,
  /// [AudioEditOperation.repaint] regenerates a time range). The run is
  /// shaped like [audioGen]'s. [options] carries any other field of the
  /// contract's `audioEditStream`.
  AudioGenRun audioEdit({
    required String modelId,
    required QvacMedia sourceAudio,
    required List<AudioEditOperation> operations,
    QvacMedia? referenceAudio,
    int? seed,
    int? bpm,
    String? keyScale,
    String? timeSignature,
    String? vocalLanguage,
    int? inferenceSteps,
    String? outputFormat,
    Map<String, Object?>? options,
  }) {
    final requestId = newRequestId();
    return _audioRun('audioEditStream', requestId, outputFormat != null, {
      ...?options,
      'type': 'audioEditStream',
      'modelId': modelId,
      'sourceAudio': sourceAudio.toJson(),
      'operations': [for (final o in operations) o.toJson()],
      'requestId': requestId,
      'referenceAudio': ?referenceAudio?.toJson(),
      'seed': ?seed,
      'bpm': ?bpm,
      'keyScale': ?keyScale,
      'timeSignature': ?timeSignature,
      'vocalLanguage': ?vocalLanguage,
      'inferenceSteps': ?inferenceSteps,
      'outputFormat': ?outputFormat,
    });
  }

  /// Describes a recording with a loaded ACE-Step model: caption, tempo,
  /// key, time signature, language and the semantic codes that re-make it
  /// with [audioGen]. The run streams [AudioGenProgress]; its `result` holds
  /// the [AudioDescription].
  AudioUnderstandRun audioUnderstand({
    required String modelId,
    required QvacMedia sourceAudio,
    int? seed,
    String? vocalLanguage,
    double? lmTemperature,
    double? lmTopP,
    int? lmTopK,
  }) {
    final requestId = newRequestId();
    AudioDescription? seen;
    AudioGenStats? stats;
    BackendDiagnostics? diagnostics;
    return AudioUnderstandRun(
      requestId: requestId,
      open: () => api.audioUnderstand(
        modelId: modelId,
        sourceAudio: sourceAudio.toJson(),
        seed: seed,
        vocalLanguage: vocalLanguage,
        lmTemperature: lmTemperature,
        lmTopP: lmTopP,
        lmTopK: lmTopK,
        requestId: requestId,
      ),
      read: (frame, emit) {
        if (frame['type'] != 'audioUnderstand') return false;
        if (asMap(frame['progress']) case final p?) emit(AudioGenProgress(p));
        if (asMap(frame['understand']) case final u?) seen = AudioDescription(u);
        if (frame['done'] != true) return false;
        if (frame['stopReason'] == 'cancelled') throw QvacException.plain('CANCELLED');
        stats = asMap(frame['stats']) == null ? null : AudioGenStats(asMap(frame['stats'])!);
        diagnostics = asMap(frame['diagnostics']) == null ? null : BackendDiagnostics(asMap(frame['diagnostics'])!);
        return true;
      },
      finish: () {
        final description = stats?.understand ?? seen;
        if (description == null) throw invalidReply('audioUnderstand sent no description');
        return AudioUnderstanding(description: description, stats: stats, diagnostics: diagnostics);
      },
    );
  }

  AudioGenRun _audioRun(String type, String requestId, bool wantsFile, Map<String, Object?> request) {
    final chunks = <Uint8List>[];
    int? sampleRate, channels, bitsPerSample;
    AudioGenEncodedAudio? encoded;
    QvacException? encodeError;
    AudioGenStats? stats;
    BackendDiagnostics? diagnostics;
    return AudioGenRun(
      requestId: requestId,
      open: () => api.transport.callStream(request),
      read: (frame, emit) {
        if (frame['type'] != type) return false;
        if (asMap(frame['progress']) case final p?) emit(AudioGenProgress(p));
        if (asMap(frame['encoded']) case final e?) {
          encoded = AudioGenEncodedAudio(
            data: decodeBase64Field(e['data'], 'the encoded audio'),
            format: asString(e['format']) ?? '',
            mimeType: asString(e['mimeType']) ?? '',
            extension: asString(e['extension']) ?? '',
          );
        }
        if (asMap(frame['encodeError']) case final e?) {
          encodeError = QvacException.plain('AUDIO_ENCODE_FAILED', details: e);
        }
        if (frame['data'] != null) {
          chunks.add(decodeBase64Field(frame['data'], 'the audio'));
          sampleRate = asInt(frame['sampleRate']);
          channels = asInt(frame['channels']);
          bitsPerSample = asInt(frame['bitsPerSample']);
        }
        if (frame['done'] != true) return false;
        if (frame['stopReason'] == 'cancelled') throw QvacException.plain('CANCELLED');
        if (asMap(frame['stats']) case final s?) stats = AudioGenStats(s);
        if (asMap(frame['diagnostics']) case final d?) diagnostics = BackendDiagnostics(d);
        return true;
      },
      finish: () {
        if (sampleRate == null || channels == null || bitsPerSample == null) {
          throw invalidReply('$type sent no audio');
        }
        if (wantsFile && encoded == null && encodeError == null) throw invalidReply('$type sent no encoded file');
        final pcm = BytesBuilder(copy: false);
        chunks.forEach(pcm.add);
        return AudioGenResult(
          audio: AudioGenAudio(
            pcm: pcm.takeBytes(),
            sampleRate: sampleRate!,
            channels: channels!,
            bitsPerSample: bitsPerSample!,
          ),
          chunks: [for (final c in chunks) int16Samples(c, 'an audio chunk')],
          encoded: encoded,
          encodeError: encodeError,
          stats: stats,
          diagnostics: diagnostics,
        );
      },
    );
  }

  // ------------------------------------------------------------------ BCI

  /// Turns a whole recording of brain signals into text with a loaded BCI
  /// model. [neuralData] is a file the worker reads or its bytes. With
  /// [metadata] the [Transcription] also carries the timed segments (the
  /// JS call then resolves to the segments; here the text joins them).
  /// [requestId] is what `cancel(requestId: ...)` takes.
  Future<Transcription> bciTranscribe({
    required String modelId,
    required QvacMedia neuralData,
    bool metadata = false,
    String? requestId,
  }) {
    final id = requestId ?? newRequestId();
    final text = StringBuffer();
    final segments = <TranscribeSegment>[];
    Map<String, Object?>? stats;
    return QvacRun<void, Transcription>(
      requestId: id,
      open: () => api.bciTranscribe(
        modelId: modelId,
        neuralData: neuralData.toJson(),
        metadata: metadata ? true : null,
        requestId: id,
      ),
      read: (frame, _) {
        throwIfFrameError(frame, 'Brain-signal transcription', 'TRANSCRIPTION_FAILED');
        if (frame['text'] case final String t) text.write(t);
        if (asMap(frame['segment']) case final s?) segments.add(TranscribeSegment(s));
        if (frame['done'] != true) return false;
        stats = asMap(frame['stats']);
        return true;
      },
      finish: () => Transcription(
        text: text.isEmpty ? segments.map((s) => s.text).join() : text.toString(),
        segments: List.unmodifiable(segments),
        stats: stats,
      ),
    ).result;
  }

  /// Live brain-signal transcription: [neuralData] streams the signal's bytes
  /// in and each update comes out as it is decoded. The worker decodes a
  /// window of [windowTimesteps] that moves [hopTimesteps] at a time; [emit]
  /// is `delta` (only the new text, the default) or `full` (the whole
  /// transcript each time). With [metadata] each update carries its segment.
  /// Cancelling the subscription stops both directions at once.
  Stream<BciTranscriptUpdate> bciTranscribeStream({
    required String modelId,
    required Stream<List<int>> neuralData,
    bool metadata = false,
    int? windowTimesteps,
    int? hopTimesteps,
    String? emit,
  }) {
    final requestId = newRequestId();
    final streamOpts = {'windowTimesteps': ?windowTimesteps, 'hopTimesteps': ?hopTimesteps, 'emit': ?emit};
    return QvacRun<BciTranscriptUpdate, void>(
      requestId: requestId,
      open: () => api.bciTranscribeStream(
        modelId: modelId,
        metadata: metadata ? true : null,
        streamOpts: streamOpts.isEmpty ? null : streamOpts,
        requestId: requestId,
        upstream: neuralData,
      ),
      read: (frame, add) {
        throwIfFrameError(frame, 'Brain-signal transcription', 'TRANSCRIPTION_FAILED');
        if (frame['done'] == true) return true;
        // As the JS session: segments only with metadata, non-blank text only without.
        if (metadata) {
          if (asMap(frame['segment']) case final s?) {
            add(BciTranscriptUpdate(text: asString(s['text']) ?? '', segment: TranscribeSegment(s)));
          }
        } else if (asString(frame['text']) case final t? when t.trim().isNotEmpty) {
          add(BciTranscriptUpdate(text: t));
        }
        return false;
      },
      finish: () {},
    );
  }
}

/// A WAV file's bytes as the `sourceAudio` or `referenceAudio` of an
/// AudioGen call ([QvacAudioCalls.audioEdit], [QvacAudioCalls.audioUnderstand]).
///
/// As bytes, the worker takes only 48 kHz interleaved stereo 32-bit float
/// samples in -1..1: a WAV file sent as it is fails (measured 2026-12-10,
/// QVAC 0.26.0). This reads 16-, 24- or 32-bit PCM and 32-bit float WAV,
/// mono or stereo, at any rate, and converts it: a mono file plays on both
/// sides, another rate is resampled linearly. A file the worker can read
/// itself is simpler as [QvacMedia.file]: the worker decodes WAV, MP3, M4A,
/// OGG, FLAC and AAC.
QvacMedia audioGenSourceFromWav(List<int> wav) {
  const notWav = QvacException('This file is not a WAV file. Choose a .wav file.', code: 'INVALID_AUDIO_INPUT');
  final bytes = wav is Uint8List ? wav : Uint8List.fromList(wav);
  final d = ByteData.sublistView(bytes);
  String tag(int at) => String.fromCharCodes(bytes, at, at + 4);
  if (bytes.length < 12 || tag(0) != 'RIFF' || tag(8) != 'WAVE') throw notWav;
  int? format, channels, rate, bits, dataAt, dataLength;
  for (var at = 12; at + 8 <= bytes.length;) {
    final id = tag(at), size = d.getUint32(at + 4, Endian.little), body = at + 8;
    if (id == 'fmt ' && size >= 16 && body + 16 <= bytes.length) {
      format = d.getUint16(body, Endian.little);
      channels = d.getUint16(body + 2, Endian.little);
      rate = d.getUint32(body + 4, Endian.little);
      bits = d.getUint16(body + 14, Endian.little);
      // WAVE_FORMAT_EXTENSIBLE: the real format leads its sub-format GUID.
      if (format == 0xFFFE && size >= 26 && body + 26 <= bytes.length) format = d.getUint16(body + 24, Endian.little);
    } else if (id == 'data') {
      dataAt = body;
      dataLength = size > bytes.length - body ? bytes.length - body : size;
      break;
    }
    at = body + size + (size.isOdd ? 1 : 0);
  }
  if (format == null || channels == null || rate == null || bits == null || dataAt == null) throw notWav;
  final double Function(int at)? sample = switch ((format, bits)) {
    (1, 16) => (at) => d.getInt16(at, Endian.little) / 32768,
    (1, 24) => (at) => (d.getUint16(at, Endian.little) | d.getInt8(at + 2) << 16) / 8388608,
    (1, 32) => (at) => d.getInt32(at, Endian.little) / 2147483648,
    (3, 32) => (at) => d.getFloat32(at, Endian.little),
    _ => null,
  };
  if (sample == null || channels < 1 || rate < 1) {
    throw const QvacException(
      'This WAV file is stored in a way QVAC cannot read here. Save it as 16-bit PCM and try again.',
      code: 'INVALID_AUDIO_INPUT',
    );
  }
  final step = bits ~/ 8, frame = step * channels, frames = dataLength! ~/ frame;
  double at(int i, int side) => sample(dataAt! + i * frame + (channels! > 1 ? side * step : 0)).clamp(-1.0, 1.0);
  const outRate = 48000;
  final outFrames = rate == outRate ? frames : frames * outRate ~/ rate;
  final out = ByteData(outFrames * 8);
  for (var i = 0; i < outFrames; i++) {
    final pos = i * rate / outRate, i0 = pos.floor(), i1 = i0 + 1 < frames ? i0 + 1 : i0, t = pos - i0;
    for (var side = 0; side < 2; side++) {
      out.setFloat32((i * 2 + side) * 4, at(i0, side) * (1 - t) + at(i1, side) * t, Endian.little);
    }
  }
  return QvacMedia.bytes(out.buffer.asUint8List());
}

// ------------------------------------------------------------------ types

/// One update of [QvacAudioCalls.bciTranscribeStream].
class BciTranscriptUpdate {
  const BciTranscriptUpdate({required this.text, this.segment});

  /// The text decoded: only the new part with `emit: delta`, all of it with
  /// `emit: full`.
  final String text;

  /// The timed segment, when the stream was opened with `metadata: true`.
  /// With `emit: delta` its times are window-local; its `raw`
  /// `windowStartTimestep` places them on the stream.
  final TranscribeSegment? segment;

  @override
  String toString() => 'BciTranscriptUpdate($text)';
}

/// One edit of [QvacAudioCalls.audioEdit].
class AudioEditOperation {
  /// Re-conditions the whole clip from one prompt to another (turbo DiT
  /// models only), over an optional `nMin`..`nMax` diffusion window.
  AudioEditOperation.flowEdit({
    required String fromCaption,
    required String toCaption,
    String? fromLyrics,
    String? toLyrics,
    double? nMin,
    double? nMax,
    int? nAvg,
  }) : _json = {
         'type': 'flow-edit',
         'from': {'caption': fromCaption, 'lyrics': ?fromLyrics},
         'to': {'caption': toCaption, 'lyrics': ?toLyrics},
         'nMin': ?nMin,
         'nMax': ?nMax,
         'nAvg': ?nAvg,
       };

  /// Regenerates [start]..[end] (seconds; to the end when null) against a
  /// new [caption], keeping the rest. [mode] is a `QvacAudioGenRepaintMode`.
  AudioEditOperation.repaint({
    required String caption,
    required double start,
    double? end,
    String? lyrics,
    String? mode,
    double? strength,
  }) : _json = {
         'type': 'repaint',
         'caption': caption,
         'start': start,
         'end': ?end,
         'lyrics': ?lyrics,
         'mode': ?mode,
         'strength': ?strength,
       };

  final Map<String, Object?> _json;
  Map<String, Object?> toJson() => _json;
}

/// One progress report of an audio run. [total] at or below zero means the
/// stage has no known length.
class AudioGenProgress {
  const AudioGenProgress(this.raw);
  final Map<String, Object?> raw;

  String get stage => asString(raw['stage']) ?? '';
  int get step => asInt(raw['step']) ?? 0;
  int get total => asInt(raw['total']) ?? 0;

  @override
  String toString() => total > 0 ? '$stage $step of $total' : '$stage $step';
}

/// All of a run's audio: interleaved PCM as the engine made it.
class AudioGenAudio {
  const AudioGenAudio({
    required this.pcm,
    required this.sampleRate,
    required this.channels,
    required this.bitsPerSample,
  });

  /// The PCM bytes, little-endian.
  final Uint8List pcm;
  final int sampleRate;
  final int channels;
  final int bitsPerSample;

  /// The samples, when the engine wrote 16-bit PCM (it does today).
  Int16List get samples => int16Samples(pcm, 'the audio');

  /// Seconds of audio.
  double get seconds =>
      sampleRate == 0 || channels == 0 ? 0 : pcm.length / (bitsPerSample ~/ 8) / channels / sampleRate;

  /// The audio as a 16-bit WAV file.
  Uint8List toWav() => wavBytes(samples, sampleRate, channels: channels);
}

/// The file a run was asked for with `outputFormat`.
class AudioGenEncodedAudio {
  const AudioGenEncodedAudio({
    required this.data,
    required this.format,
    required this.mimeType,
    required this.extension,
  });

  /// The whole file, container and all.
  final Uint8List data;
  final String format;

  /// Such as `audio/wav`.
  final String mimeType;

  /// Without the dot; `alac` comes as `m4a`.
  final String extension;
}

/// The musical details a model rendered or heard.
class AudioGenMetadata {
  const AudioGenMetadata(this.raw);
  final Map<String, Object?> raw;

  String get caption => asString(raw['caption']) ?? '';
  String get lyrics => asString(raw['lyrics']) ?? '';
  double? get bpm => asDouble(raw['bpm']);
  String? get keyScale => asString(raw['keyScale']);
  int? get beatsPerBar => asInt(raw['beatsPerBar']);
  String? get vocalLanguage => asString(raw['vocalLanguage']);

  /// The seed that replays the take.
  int? get seed => asInt(raw['seed']);
  int? get codeFrames => asInt(raw['codeFrames']);
}

/// What `audioUnderstand` heard in a recording, the JS
/// `AudioGenUnderstandResult`.
class AudioDescription {
  const AudioDescription(this.raw);
  final Map<String, Object?> raw;

  String get caption => asString(raw['caption']) ?? '';
  double? get bpm => asDouble(raw['bpm']);

  /// Seconds.
  double? get duration => asDouble(raw['duration']);
  String? get keyScale => asString(raw['keyScale']);
  String? get timeSignature => asString(raw['timeSignature']);
  String? get vocalLanguage => asString(raw['vocalLanguage']);

  /// The semantic codes; `audioGen(audioCodes: ...)` re-makes the piece.
  List<int> get audioCodes => [for (final c in asList(raw['audioCodes'])) ?asInt(c)];
  int? get seed => asInt(raw['seed']);
}

/// The numbers of an audio run.
class AudioGenStats {
  const AudioGenStats(this.raw);
  final Map<String, Object?> raw;

  double? get audioDurationMs => asDouble(raw['audioDurationMs']);
  double? get totalTimeMs => asDouble(raw['totalTimeMs']);
  double? get realTimeFactor => asDouble(raw['realTimeFactor']);

  /// The engine's code for a GPU request that ran on the CPU.
  double? get gpuFallbackReason => asDouble(raw['gpuFallbackReason']);

  /// Karaoke-style lyrics with times, when asked for with `generateLrc`.
  String? get lrc => asString(raw['lrc']);
  double? get lyricsScore => asDouble(raw['lyricsScore']);
  double? get qualityScore => asDouble(raw['qualityScore']);

  /// What an ACE-Step run rendered, with its seed.
  AudioGenMetadata? get metadata => asMap(raw['metadata']) == null ? null : AudioGenMetadata(asMap(raw['metadata'])!);
  AudioDescription? get understand =>
      asMap(raw['understand']) == null ? null : AudioDescription(asMap(raw['understand'])!);
}

/// Which backend a run used, and why it fell back when it did.
class BackendDiagnostics {
  const BackendDiagnostics(this.raw);
  final Map<String, Object?> raw;

  String get selectedBackend => asString(raw['selectedBackend']) ?? '';

  /// `cpu` or `gpu`.
  String get selectedDevice => asString(raw['selectedDevice']) ?? '';

  /// Such as `metal`, `vulkan` or `cuda`.
  String? get graphicsApi => asString(raw['graphicsApi']);
  String? get driverName => asString(asMap(raw['driver'])?['name']);
  String? get driverVersion => asString(asMap(raw['driver'])?['version']);
  String? get gpuId => asString(raw['gpuId']);

  /// Why the run did not use the backend asked for; null when it did.
  String? get fallbackReason => asString(asMap(raw['fallback'])?['reason']);
}

/// The end of an `audioGen` or `audioEdit` run.
class AudioGenResult {
  const AudioGenResult({
    required this.audio,
    required this.chunks,
    this.encoded,
    this.encodeError,
    this.stats,
    this.diagnostics,
  });

  final AudioGenAudio audio;

  /// The same PCM as one sample list per engine chunk (the JS `chunkStream`;
  /// today the engines send the whole track as one chunk).
  final List<Int16List> chunks;

  /// The file asked for with `outputFormat`; null when none was asked for, or
  /// when [encodeError] says why it could not be made.
  final AudioGenEncodedAudio? encoded;
  final QvacException? encodeError;
  final AudioGenStats? stats;
  final BackendDiagnostics? diagnostics;
}

/// A running `audioGen` or `audioEdit`: progress as it works (the JS
/// `progressStream`) and the [AudioGenResult].
class AudioGenRun extends QvacRun<AudioGenProgress, AudioGenResult> {
  AudioGenRun({required super.requestId, required super.open, required super.read, required super.finish});

  Stream<AudioGenProgress> get progressStream => this;
  Future<AudioGenAudio> get audio => result.then((r) => r.audio);

  /// The file asked for with `outputFormat`, or null; fails with code
  /// `AUDIO_ENCODE_FAILED` when it could not be made (the audio still came).
  Future<AudioGenEncodedAudio?> get encoded =>
      result.then((r) => r.encodeError == null ? r.encoded : throw r.encodeError!);
  Future<AudioGenStats?> get stats => result.then((r) => r.stats);
  Future<BackendDiagnostics?> get diagnostics => result.then((r) => r.diagnostics);
}

/// The end of an `audioUnderstand` run.
class AudioUnderstanding {
  const AudioUnderstanding({required this.description, this.stats, this.diagnostics});
  final AudioDescription description;
  final AudioGenStats? stats;
  final BackendDiagnostics? diagnostics;
}

/// A running `audioUnderstand`: progress, then the [AudioUnderstanding].
class AudioUnderstandRun extends QvacRun<AudioGenProgress, AudioUnderstanding> {
  AudioUnderstandRun({required super.requestId, required super.open, required super.read, required super.finish});

  Stream<AudioGenProgress> get progressStream => this;
  Future<AudioDescription> get description => result.then((r) => r.description);
  Future<AudioGenStats?> get stats => result.then((r) => r.stats);
  Future<BackendDiagnostics?> get diagnostics => result.then((r) => r.diagnostics);
}
