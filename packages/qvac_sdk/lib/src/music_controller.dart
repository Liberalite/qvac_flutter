import 'dart:typed_data';

import 'package:qvac/qvac.dart';

import 'feature_controller.dart';

/// Music on this device with an AudioGen model such as ACE-Step: make a
/// track from a caption (`audioGen`), change part of a recording
/// (`audioEdit`), or describe one (`audioUnderstand`). A QVAC server does not
/// offer this.
///
/// [loadAceStep] loads ACE-Step 1.5 Turbo from the QVAC registry: four files,
/// 3.3 GB, checked for fit as one load before anything is downloaded.
class QvacMusicController extends QvacFeatureController {
  QvacMusicController(super.connection);

  @override
  String get modelType => QvacModelType.audiogenGgml;

  @override
  String get onDeviceOnly => 'Music';

  /// The four files of ACE-Step 1.5 Turbo in the 0.26.0 registry, with the
  /// `modelConfig` key each one goes under.
  static final Map<String, QvacModel> aceStep = {
    'textEncModelSrc': QvacModels.AUDIOGEN_QWEN3_EMBEDDING_0_6B_Q8_0,
    'lmModelSrc': QvacModels.AUDIOGEN_ACESTEP_5HZ_LM_0_6B_Q8_0,
    'ditModelSrc': QvacModels.AUDIOGEN_ACESTEP_V15_TURBO_Q4_K_M,
    'vaeModelSrc': QvacModels.AUDIOGEN_VAE_BF16,
  };

  /// Where the running call is: a stage, a step and how many there are.
  AudioGenProgress? stage;

  /// The audio of the last finished [generate] or [edit].
  AudioGenAudio? audio;

  /// What [describe] heard last.
  AudioDescription? description;

  /// The last finished run's numbers.
  AudioGenStats? stats;

  /// [audio] as a 16-bit WAV file, for any audio player.
  Uint8List? get wav => audio?.toWav();

  /// Loads ACE-Step from the QVAC registry ([aceStep]), on the GPU where
  /// there is one: measured 2026-12-10 on an M5 Max, a 9.2 s track took
  /// 26.0 s on the CPU (ACE-Step's default) and 2.8 s with `useGpu`.
  Future<void> loadAceStep() => loadParts(
    modelConfig: {for (final MapEntry(:key, :value) in aceStep.entries) key: value.src, 'useGpu': true},
    label: 'ACE-Step 1.5 Turbo',
  );

  /// Makes a track from [caption] (the style, such as `warm ambient piano`)
  /// and optional [lyrics], [seconds] long.
  Future<void> generate(String caption, {String? lyrics, double? seconds, int? seed, int? bpm, String? keyScale}) =>
      _audio(
        (client, id) => client.audioGen(
          modelId: id,
          caption: caption.trim(),
          lyrics: lyrics == null || lyrics.trim().isEmpty ? null : lyrics,
          duration: seconds,
          seed: seed,
          bpm: bpm,
          keyScale: keyScale,
        ),
      );

  /// Changes [source] (a [QvacMedia.file] the worker can read, or
  /// [audioGenSourceFromWav] of a WAV file's bytes) with [operations], in
  /// order: such as [AudioEditOperation.repaint] for one stretch of time.
  Future<void> edit(QvacMedia source, List<AudioEditOperation> operations, {int? seed}) =>
      _audio((client, id) => client.audioEdit(modelId: id, sourceAudio: source, operations: operations, seed: seed));

  /// Describes [source] (as for [edit]): caption, tempo, key, time signature
  /// and language.
  Future<void> describe(QvacMedia source) => _describe(() => source);

  /// Describes a WAV file from its bytes, as a file picker hands them over.
  /// A file that is not a WAV this can read fails in [error], in plain words.
  Future<void> describeWav(List<int> wav) => _describe(() => audioGenSourceFromWav(wav));

  Future<void> _describe(QvacMedia Function() source) async {
    description = null;
    stage = null;
    final done = await runCall(
      (client, id) => client.audioUnderstand(modelId: id, sourceAudio: source()),
      onItem: (p) => stage = p,
    );
    stage = null;
    if (done != null) {
      description = done.description;
      stats = done.stats;
    }
    notifyListeners();
  }

  Future<void> _audio(AudioGenRun Function(QvacClient client, String modelId) start) async {
    stage = null;
    final done = await runCall(start, onItem: (p) => stage = p);
    stage = null;
    if (done != null) {
      audio = done.audio;
      stats = done.stats;
    }
    notifyListeners();
  }
}
