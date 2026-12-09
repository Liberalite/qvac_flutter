import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import '../client.dart' show newRequestId;
import '../generated/api.g.dart';
import '../run.dart';
import 'common.dart';

/// Image, video and world calls of `@qvac/sdk` 0.26.0 beyond `ocr` and
/// `diffusion`: `classify`, `estimateDisparity`, `upscale`, `video`,
/// `worldCreateScene` and `worldStep`.
mixin QvacVisionCalls {
  /// The generated calls this mixin is built on.
  QvacApi get api;

  /// What a loaded classification model sees in [image] (JPEG or PNG bytes,
  /// or raw RGB with [width], [height] and [channels] 3), highest confidence
  /// first; [topK] keeps that many. [requestId] is what
  /// `cancel(requestId: ...)` takes.
  Future<List<ClassificationResult>> classify({
    required String modelId,
    required List<int> image,
    int? topK,
    int? width,
    int? height,
    int? channels,
    String? requestId,
  }) {
    final id = requestId ?? newRequestId();
    List<ClassificationResult>? found;
    return QvacRun<void, List<ClassificationResult>>(
      requestId: id,
      open: () => api.classify(
        modelId: modelId,
        image: base64Encode(image),
        topK: topK,
        width: width,
        height: height,
        channels: channels,
        requestId: id,
      ),
      read: (frame, _) {
        if (frame['type'] != 'classify' || frame['done'] != true) return false;
        found = [
          for (final r in asList(frame['results']))
            ClassificationResult(
              label: asString(asMap(r)?['label']) ?? '',
              confidence: asDouble(asMap(r)?['confidence']) ?? 0,
            ),
        ];
        return true;
      },
      finish: () => List.unmodifiable(found!),
    ).result;
  }

  /// How far each pixel of a stereo pair moved between [left] and [right]
  /// (JPEG or PNG bytes, or raw RGB with [width], [height] and [channels]
  /// 3), from a loaded stereo-depth model. [requestId] is what
  /// `cancel(requestId: ...)` takes.
  Future<DisparityMap> estimateDisparity({
    required String modelId,
    required List<int> left,
    required List<int> right,
    int? width,
    int? height,
    int? channels,
    String? requestId,
  }) async {
    final reply = expectReply(
      await api.estimateDisparity(
        modelId: modelId,
        left: base64Encode(left),
        right: base64Encode(right),
        width: width,
        height: height,
        channels: channels,
        requestId: requestId ?? newRequestId(),
      ),
      'estimateDisparity',
    );
    final w = asInt(reply['width']), h = asInt(reply['height']);
    final bytes = decodeBase64Field(reply['disparity'], 'the disparity map');
    if (w == null || h == null || bytes.length != w * h * 4) {
      throw invalidReply('the disparity map is ${bytes.length} bytes for $w x $h', reply);
    }
    final data = ByteData.sublistView(bytes);
    final values = Float32List(w * h);
    for (var i = 0; i < values.length; i++) {
      values[i] = data.getFloat32(i * 4, Endian.little);
    }
    final stats = asMap(reply['stats']);
    return DisparityMap(width: w, height: h, disparity: values, stats: stats == null ? null : DisparityStats(stats));
  }

  /// Enlarges [image] (PNG or JPEG bytes) with a diffusion model loaded with
  /// `modelConfig: {'mode': 'upscale'}`, [repeats] times. The run streams each
  /// finished PNG; its `result` holds them with the numbers.
  UpscaleRun upscale({required String modelId, required List<int> image, int? repeats}) {
    final requestId = newRequestId();
    final outputs = <Uint8List>[];
    UpscaleStats? stats;
    return UpscaleRun(
      requestId: requestId,
      open: () =>
          api.upscaleStream(modelId: modelId, image: base64Encode(image), repeats: repeats, requestId: requestId),
      read: (frame, emit) {
        if (frame['type'] != 'upscaleStream') return false;
        if (frame['data'] != null) {
          final png = decodeBase64Field(frame['data'], 'the upscaled image');
          outputs.add(png);
          emit(png);
        }
        if (frame['done'] != true) return false;
        if (asMap(frame['stats']) case final s?) stats = UpscaleStats(s);
        return true;
      },
      finish: () => UpscaleResult(outputs: List.unmodifiable(outputs), stats: stats),
    );
  }

  /// Makes a video with a loaded video model (`txt2vid`, or `img2vid` from
  /// [initImage]). The run streams a [VideoProgressTick] per step; its
  /// `result` holds the videos (usually one AVI file). [videoFrames] must be
  /// 4k+1 for most models. [options] carries any other field of the
  /// contract's `videoStream`.
  VideoRun video({
    required String modelId,
    required String prompt,
    String mode = 'txt2vid',
    String? negativePrompt,
    int? width,
    int? height,
    int? videoFrames,
    double? fps,
    int? seed,
    int? steps,
    double? cfgScale,
    String? samplingMethod,
    String? scheduler,
    List<int>? initImage,
    double? strength,
    List<List<int>>? controlFrames,
    List<List<int>>? referenceImages,
    Map<String, Object?>? options,
  }) {
    final requestId = newRequestId();
    final outputs = <Uint8List>[];
    VideoStats? stats;
    return VideoRun(
      requestId: requestId,
      open: () => api.transport.callStream({
        ...?options,
        'type': 'videoStream',
        'modelId': modelId,
        'prompt': prompt,
        'mode': mode,
        'requestId': requestId,
        'negativePrompt': ?negativePrompt,
        'width': ?width,
        'height': ?height,
        'videoFrames': ?videoFrames,
        'fps': ?fps,
        'seed': ?seed,
        'steps': ?steps,
        'cfgScale': ?cfgScale,
        'samplingMethod': ?samplingMethod,
        'scheduler': ?scheduler,
        'initImage': ?(initImage == null ? null : base64Encode(initImage)),
        'strength': ?strength,
        'controlFrames': ?controlFrames?.map(base64Encode).toList(),
        'referenceImages': ?referenceImages?.map(base64Encode).toList(),
      }),
      read: (frame, emit) {
        if (frame['type'] != 'videoStream') return false;
        final step = asInt(frame['step']), total = asInt(frame['totalSteps']), elapsed = asDouble(frame['elapsedMs']);
        if (step != null && total != null && elapsed != null) {
          emit(VideoProgressTick(step: step, totalSteps: total, elapsedMs: elapsed));
        }
        if (frame['data'] != null) outputs.add(decodeBase64Field(frame['data'], 'the video'));
        if (frame['done'] != true) return false;
        if (asMap(frame['stats']) case final s?) stats = VideoStats(s);
        return true;
      },
      finish: () => VideoResult(outputs: List.unmodifiable(outputs), stats: stats),
    );
  }

  /// Starts a walkable world from a [prompt] and its first frame [image]
  /// (JPEG or PNG, at most 3 MB) with a diffusion model loaded with
  /// `modelConfig: {'mode': 'world', ...}`. The world then lives on that
  /// model; [worldStep] walks it. With [returnPack] the result carries the
  /// scene pack, which `loadModel(modelConfig: {'sceneSrc': path})` reopens.
  /// [requestId] is what `cancel(requestId: ...)` takes.
  Future<WorldScene> worldCreateScene({
    required String modelId,
    required String prompt,
    required List<int> image,
    int? width,
    int? height,
    bool returnPack = false,
    String? requestId,
  }) {
    final id = requestId ?? newRequestId();
    Uint8List? scene;
    WorldSceneStats? stats;
    return QvacRun<void, WorldScene>(
      requestId: id,
      open: () => api.worldSceneStream(
        modelId: modelId,
        prompt: prompt,
        image: base64Encode(image),
        width: width,
        height: height,
        returnPack: returnPack ? true : null,
        requestId: id,
      ),
      read: (frame, _) {
        if (frame['type'] != 'worldSceneStream') return false;
        if (frame['data'] != null) scene = decodeBase64Field(frame['data'], 'the scene pack');
        if (frame['done'] != true) return false;
        if (asMap(frame['stats']) case final s?) stats = WorldSceneStats(s);
        return true;
      },
      finish: () {
        if (returnPack && scene == null) throw invalidReply('worldSceneStream sent no scene pack');
        return WorldScene(scene: scene, stats: stats);
      },
    ).result;
  }

  /// Walks the world one block with [keys] held: the run streams each frame
  /// (PNG, or JPEG when the model's `world.frameJpegQuality` is set) and its
  /// `result` holds the block's frames, the engine's tick for the block and
  /// the numbers.
  WorldStepRun worldStep({required String modelId, Set<WalkKey> keys = const {}}) {
    final requestId = newRequestId();
    final frames = <Uint8List>[];
    final ticks = <WorldStepProgressTick>[];
    WorldStepStats? stats;
    return WorldStepRun(
      requestId: requestId,
      open: () => api.worldStepStream(
        modelId: modelId,
        keys: [
          for (final k in WalkKey.values)
            if (keys.contains(k)) k.wire,
        ],
        requestId: requestId,
      ),
      read: (frame, emit) {
        if (frame['type'] != 'worldStepStream') return false;
        final step = asInt(frame['step']), total = asInt(frame['totalSteps']), elapsed = asDouble(frame['elapsedMs']);
        if (step != null && total != null && elapsed != null) {
          ticks.add(WorldStepProgressTick(step: step, totalSteps: total, elapsedMs: elapsed));
        }
        if (frame['data'] != null) {
          final f = decodeBase64Field(frame['data'], 'a world frame');
          frames.add(f);
          emit(f);
        }
        if (frame['done'] != true) return false;
        if (asMap(frame['stats']) case final s?) stats = WorldStepStats(s);
        return true;
      },
      finish: () =>
          WorldStepResult(frames: List.unmodifiable(frames), progress: List.unmodifiable(ticks), stats: stats),
    );
  }
}

// ------------------------------------------------------------------ types

/// One class [QvacVisionCalls.classify] found, the JS `ClassificationResult`.
class ClassificationResult {
  const ClassificationResult({required this.label, required this.confidence});
  final String label;
  final double confidence;

  @override
  String toString() => 'ClassificationResult($label, ${confidence.toStringAsFixed(3)})';
}

/// The numbers of an `estimateDisparity` call.
class DisparityStats {
  const DisparityStats(this.raw);
  final Map<String, Object?> raw;

  double? get totalTime => asDouble(raw['totalTime']);
  int? get backendId => asInt(raw['backendId']);
  int? get cpuFallbackNodes => asInt(raw['cpuFallbackNodes']);
  double? get weightBytes => asDouble(raw['weightBytes']);
}

/// A disparity map: [width] x [height] values, row by row, the JS
/// `DisparityMap`.
class DisparityMap {
  const DisparityMap({required this.width, required this.height, required this.disparity, this.stats});
  final int width;
  final int height;
  final Float32List disparity;
  final DisparityStats? stats;

  /// The disparity at column [x], row [y].
  double at(int x, int y) => disparity[y * width + x];
}

/// The numbers of an `upscale` call.
class UpscaleStats {
  const UpscaleStats(this.raw);
  final Map<String, Object?> raw;

  double? get upscaleMs => asDouble(raw['upscaleMs']);
  double? get totalWallMs => asDouble(raw['totalWallMs']);
  int? get width => asInt(raw['width']);
  int? get height => asInt(raw['height']);
  int? get repeats => asInt(raw['repeats']);

  /// `cpu` or `gpu`.
  String? get backendDevice => asString(raw['backendDevice']);
}

class UpscaleResult {
  const UpscaleResult({required this.outputs, this.stats});

  /// Each enlarged image, PNG.
  final List<Uint8List> outputs;
  final UpscaleStats? stats;
}

/// A running `upscale`: each image as it is done, and the [UpscaleResult].
class UpscaleRun extends QvacRun<Uint8List, UpscaleResult> {
  UpscaleRun({required super.requestId, required super.open, required super.read, required super.finish});

  Future<List<Uint8List>> get outputs => result.then((r) => r.outputs);
  Future<UpscaleStats?> get stats => result.then((r) => r.stats);
}

/// One step of a video, the JS `VideoProgressTick`.
class VideoProgressTick {
  const VideoProgressTick({required this.step, required this.totalSteps, required this.elapsedMs});
  final int step;
  final int totalSteps;
  final double elapsedMs;

  @override
  String toString() => 'step $step of $totalSteps';
}

/// The numbers of a `video` call.
class VideoStats {
  const VideoStats(this.raw);
  final Map<String, Object?> raw;

  double? get generationMs => asDouble(raw['generationMs']);
  double? get totalWallMs => asDouble(raw['totalWallMs']);
  double? get stepsPerSecond => asDouble(raw['stepsPerSecond']);
  int? get width => asInt(raw['width']);
  int? get height => asInt(raw['height']);
  int? get videoFrames => asInt(raw['videoFrames']);
  double? get fps => asDouble(raw['fps']);
  int? get seed => asInt(raw['seed']);
  bool? get hasAudio => asBool(raw['hasAudio']);
}

class VideoResult {
  const VideoResult({required this.outputs, this.stats});

  /// Each video file the model wrote (usually one AVI).
  final List<Uint8List> outputs;
  final VideoStats? stats;
}

/// A running `video`: a tick per step (the JS `progressStream`) and the
/// [VideoResult].
class VideoRun extends QvacRun<VideoProgressTick, VideoResult> {
  VideoRun({required super.requestId, required super.open, required super.read, required super.finish});

  Stream<VideoProgressTick> get progressStream => this;
  Future<List<Uint8List>> get outputs => result.then((r) => r.outputs);
  Future<VideoStats?> get stats => result.then((r) => r.stats);
}

/// A key held while walking a world.
enum WalkKey {
  w('W'),
  a('A'),
  s('S'),
  d('D'),
  i('I'),
  j('J'),
  k('K'),
  l('L');

  const WalkKey(this.wire);

  /// The letter the contract sends.
  final String wire;
}

/// The numbers of a `worldCreateScene` call.
class WorldSceneStats {
  const WorldSceneStats(this.raw);
  final Map<String, Object?> raw;

  double? get sceneCreateMs => asDouble(raw['sceneCreateMs']);
  int? get width => asInt(raw['width']);
  int? get height => asInt(raw['height']);
}

/// A world that was created, the JS `WorldSceneResult`.
class WorldScene {
  const WorldScene({this.scene, this.stats});

  /// The scene pack, when asked for with `returnPack`.
  final Uint8List? scene;
  final WorldSceneStats? stats;
}

/// The engine's report for one walked block, the JS `WorldStepProgressTick`:
/// [step] counts blocks on this world, [totalSteps] the frames the block
/// delivered.
class WorldStepProgressTick {
  const WorldStepProgressTick({required this.step, required this.totalSteps, required this.elapsedMs});
  final int step;
  final int totalSteps;
  final double elapsedMs;
}

/// The numbers of a `worldStep` call.
class WorldStepStats {
  const WorldStepStats(this.raw);
  final Map<String, Object?> raw;

  double? get stepMs => asDouble(raw['stepMs']);
  int? get frames => asInt(raw['frames']);
  int? get width => asInt(raw['width']);
  int? get height => asInt(raw['height']);

  /// The keys the engine applied, as a bit mask in [WalkKey] order.
  int? get actionMask => asInt(raw['actionMask']);
}

/// One walked block, the JS `WorldStepResult`.
class WorldStepResult {
  const WorldStepResult({required this.frames, required this.progress, this.stats});
  final List<Uint8List> frames;

  /// The engine's tick for the block (one, after its frames).
  final List<WorldStepProgressTick> progress;
  final WorldStepStats? stats;
}

/// A running `worldStep`: each frame as it is delivered (the JS
/// `frameStream`) and the [WorldStepResult].
class WorldStepRun extends QvacRun<Uint8List, WorldStepResult> {
  WorldStepRun({required super.requestId, required super.open, required super.read, required super.finish});

  Stream<Uint8List> get frameStream => this;
  Future<List<Uint8List>> get frames => result.then((r) => r.frames);
  Future<WorldStepStats?> get stats => result.then((r) => r.stats);
}
