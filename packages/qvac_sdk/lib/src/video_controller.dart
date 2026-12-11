import 'dart:typed_data';

import 'package:qvac/qvac.dart';

import 'feature_controller.dart';

/// Video on this device (`video`): text to video, or an image set in motion.
///
/// [loadWan] loads Wan 2.2 TI2V 5B Turbo from the QVAC registry: three
/// files, 16.3 GB, checked for fit together first, so a device without the
/// memory for it is told so before anything is downloaded. Desktop-class
/// machines only, in practice: a clip took 16 to 20 minutes on an Apple M5
/// Max. It makes video from text only; a start image needs a CLIP vision file
/// that is not in its set. A QVAC server does not offer this.
class QvacVideoController extends QvacFeatureController {
  QvacVideoController(super.connection);

  @override
  String get modelType => ModelType.diffusion;

  @override
  String get onDeviceOnly => 'Video';

  /// Wan 2.2 TI2V 5B in the 0.26.0 registry: the model, then its companions
  /// with the `modelConfig` key each one goes under.
  static final QvacModel wan = QvacModels.WAN2_2_TI2V_5B_Q5_K_S;
  static final Map<String, QvacModel> wanParts = {
    't5XxlModelSrc': QvacModels.UMT5_XXL_FP16,
    'vaeModelSrc': QvacModels.WAN_2_2_COMFYUI_REPACKAGED_VAE,
  };

  // How Tether's Wan 2.2 example (`@qvac/sdk` dist/examples/
  // diffusion-txt2vid-wan22.js) loads and runs this Turbo model, at the
  // cheaper shape it names: 640 x 352, 49 frames. At 17 frames the clip
  // comes out smeared; at 49, 4 of the 5 prompt and seed pairs tried came out
  // broken into blocks, whatever the load options (docs/BENCHMARKS.md).
  // Tether's trained shape, 1280 x 704 and 121 frames, was not run.
  static const _wanLoad = <String, Object?>{
    'device': 'gpu',
    'threads': 4,
    'diffusionFlashAttention': true,
    'offloadToCpu': true,
    'vaeTiling': true,
  };

  /// The clip a Wan 2.2 run makes unless asked otherwise: [wanFrames] frames
  /// at [wanFps] (about 2 s), [wanWidth] x [wanHeight], [wanSteps] steps
  /// with guidance [wanCfgScale] and flow shift [wanFlowShift].
  static const wanFrames = 49, wanWidth = 640, wanHeight = 352, wanSteps = 4;
  static const wanFps = 24.0, wanCfgScale = 1.0, wanFlowShift = 5.0;
  static const wanNegativePrompt =
      'flickering, temporal jitter, morphing, duplicated subject, warped geometry, '
      'distorted anatomy, blurry details, low resolution, text, watermark, logo';

  /// Whether the loaded model is Wan 2.2, from [loadWan].
  bool get isWan => modelSource == wan.name;

  /// The step the running video is on.
  VideoProgressTick? step;

  /// The video file of the last finished run (usually AVI).
  Uint8List? video;
  VideoStats? stats;

  /// How far the running video is, 0 to 1, or null before its first step.
  double? get fraction => switch (step) {
    VideoProgressTick(:final step, :final totalSteps) when totalSteps > 0 => step / totalSteps,
    _ => null,
  };

  /// Loads Wan 2.2 from the QVAC registry ([wan] and [wanParts]), as Tether's
  /// example loads it.
  Future<void> loadWan() => loadParts(
    model: wan,
    modelConfig: {'mode': 'video', for (final MapEntry(:key, :value) in wanParts.entries) key: value.src, ..._wanLoad},
    label: wan.name,
  );

  /// Makes a video from [prompt]: [frames] long (4k+1 for most models), at
  /// [fps]. With [initImage] (PNG or JPEG bytes) it sets that image in
  /// motion, on a model that can. On Wan 2.2 ([isWan]) every value left out
  /// is Tether's Turbo recipe ([wanFrames] and the rest); on another model it
  /// is the worker's default.
  Future<void> generate(
    String prompt, {
    int? frames,
    double? fps,
    int? width,
    int? height,
    int? steps,
    double? cfgScale,
    double? flowShift,
    String? negativePrompt,
    int? seed,
    List<int>? initImage,
  }) async {
    if (prompt.trim().isEmpty) return;
    step = null;
    final wanRun = isWan;
    final done = await runCall(
      (client, id) => client.video(
        modelId: id,
        prompt: prompt.trim(),
        mode: initImage == null ? 'txt2vid' : 'img2vid',
        negativePrompt: negativePrompt ?? (wanRun ? wanNegativePrompt : null),
        videoFrames: frames ?? (wanRun ? wanFrames : null),
        fps: fps ?? (wanRun ? wanFps : null),
        width: width ?? (wanRun ? wanWidth : null),
        height: height ?? (wanRun ? wanHeight : null),
        steps: steps ?? (wanRun ? wanSteps : null),
        cfgScale: cfgScale ?? (wanRun ? wanCfgScale : null),
        seed: seed,
        initImage: initImage,
        options: {'flowShift': ?(flowShift ?? (wanRun ? wanFlowShift : null))},
      ),
      onItem: (tick) => step = tick,
    );
    step = null;
    if (done != null) {
      video = done.outputs.isEmpty ? null : done.outputs.first;
      stats = done.stats;
    }
    notifyListeners();
  }
}

/// A walkable world on this device (`worldCreateScene`, `worldStep`): start
/// it from a picture and a prompt, then walk it with the keys held.
///
/// [loadAbotWorld] loads ABot World 0.5B from the QVAC registry: four files,
/// 13.4 GB, checked for fit together first. Desktop-class machines only, in
/// practice. A QVAC server does not offer this.
class QvacWorldController extends QvacFeatureController {
  QvacWorldController(super.connection);

  @override
  String get modelType => ModelType.diffusion;

  @override
  String get onDeviceOnly => 'Worlds';

  /// ABot World 0.5B in the 0.26.0 registry: the model, then its companions
  /// with the `modelConfig` key each one goes under.
  static final QvacModel abot = QvacModels.ABOT_WORLD_0_5B_Q8_0;
  static final Map<String, QvacModel> abotParts = {
    'taehvModelSrc': QvacModels.ABOT_WORLD_0_5B_LF_TAEHV_VAE,
    't5XxlModelSrc': QvacModels.UMT5_XXL_ENC_Q8_0,
    'vaeModelSrc': QvacModels.ABOT_WORLD_0_5B_LF_WAN_VAE,
  };

  /// Whether a world has been created on the loaded model.
  bool get hasWorld => scene != null;

  /// The world that was created.
  WorldScene? scene;

  /// The newest frame: the start picture, then each walked frame.
  Uint8List? frame;

  /// The frames of the last walked block.
  List<Uint8List> frames = const [];
  WorldStepStats? stats;

  /// Loads ABot World from the QVAC registry ([abot] and [abotParts]).
  Future<void> loadAbotWorld() => loadParts(
    model: abot,
    modelConfig: {'mode': 'world', for (final MapEntry(:key, :value) in abotParts.entries) key: value.src},
    label: abot.name,
  );

  /// Starts a world from [image] (JPEG or PNG, at most 3 MB) and [prompt].
  Future<void> create(String prompt, List<int> image, {int? width, int? height}) async {
    if (prompt.trim().isEmpty) return;
    scene = null;
    frames = const [];
    final made = await runRequest(
      (client, id, requestId) => client.worldCreateScene(
        modelId: id,
        prompt: prompt.trim(),
        image: image,
        width: width,
        height: height,
        requestId: requestId,
      ),
    );
    if (made != null) {
      scene = made;
      frame = Uint8List.fromList(image);
    }
    notifyListeners();
  }

  /// Walks one block with [keys] held: W A S D move, I J K L look. Each
  /// frame shows in [frame] as it arrives.
  Future<void> step(Set<WalkKey> keys) async {
    if (!hasWorld) {
      error = 'Create a world first.';
      notifyListeners();
      return;
    }
    final walked = <Uint8List>[];
    final done = await runCall(
      (client, id) => client.worldStep(modelId: id, keys: keys),
      onItem: (f) => frame = (walked..add(f)).last,
    );
    if (done != null) {
      frames = done.frames;
      stats = done.stats;
      if (done.frames.isNotEmpty) frame = done.frames.last;
    }
    notifyListeners();
  }
}
