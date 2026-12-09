import 'dart:typed_data';

import 'package:qvac/qvac.dart';

import 'feature_controller.dart';

/// Image generation on this device with a diffusion model (`diffusion`).
///
/// Load a `sdcpp-generation` model (most need their companion files, such as
/// a text encoder and a VAE, named in `modelConfig`), then [generate]. Each
/// step arrives in [step] while it works; the finished images are in
/// [images] (PNG). A QVAC server does not offer this.
class QvacImageController extends QvacFeatureController {
  QvacImageController(super.connection);

  @override
  String get modelType => ModelType.diffusion;

  @override
  String get onDeviceOnly => 'Image generation';

  /// The images of the last finished run, PNG.
  List<Uint8List> images = const [];

  /// The step the running generation is on.
  DiffusionProgressTick? step;

  /// The last run's numbers, as the worker reported them.
  Map<String, Object?>? stats;

  /// How far the running generation is, 0 to 1, or null before its first step.
  double? get fraction => switch (step) {
    DiffusionProgressTick(:final step, :final totalSteps) when totalSteps > 0 => step / totalSteps,
    _ => null,
  };

  /// Makes images from [prompt]. [initImage] (PNG or JPEG bytes) makes it
  /// image to image, changed by [strength] (0 to 1). [options] carries any
  /// other field of the contract's `diffusionStream`.
  Future<void> generate(
    String prompt, {
    String? negativePrompt,
    int? width,
    int? height,
    int? steps,
    int? seed,
    double? cfgScale,
    int? batchCount,
    List<int>? initImage,
    double? strength,
    Map<String, Object?>? options,
  }) async {
    if (prompt.trim().isEmpty) return;
    step = null;
    final done = await runCall(
      (client, id) => client.diffusion(
        modelId: id,
        prompt: prompt.trim(),
        negativePrompt: negativePrompt,
        width: width,
        height: height,
        steps: steps,
        seed: seed,
        cfgScale: cfgScale,
        batchCount: batchCount,
        initImage: initImage,
        strength: strength,
        options: options,
      ),
      onItem: (tick) => step = tick,
    );
    step = null;
    if (done != null) {
      images = done.outputs;
      stats = done.stats;
    }
    notifyListeners();
  }
}

/// Enlarging images on this device (`upscale`), with a diffusion upscaler
/// such as `REALESRGAN_X4PLUS_ANIME_6B` (17.9 MB). It loads in upscale mode
/// by default. A QVAC server does not offer this.
class QvacUpscaleController extends QvacFeatureController {
  QvacUpscaleController(super.connection, {this.tileSize = 128});

  /// The size of the tiles the image is enlarged in: smaller uses less memory.
  final int tileSize;

  @override
  String get modelType => ModelType.diffusion;

  @override
  String get onDeviceOnly => 'Upscaling';

  @override
  Map<String, Object?> get defaultModelConfig => {
    'mode': 'upscale',
    'upscaler': {'tileSize': tileSize},
  };

  /// The image given to the last run.
  Uint8List? source;

  /// The enlarged image of the last finished run, PNG.
  Uint8List? output;

  /// Its numbers: size, time, CPU or GPU.
  UpscaleStats? stats;

  /// Enlarges [image] (PNG or JPEG bytes), [repeats] times.
  Future<void> upscale(List<int> image, {int? repeats}) async {
    source = Uint8List.fromList(image);
    output = null;
    final done = await runCall((client, id) => client.upscale(modelId: id, image: image, repeats: repeats));
    if (done != null) {
      output = done.outputs.isEmpty ? null : done.outputs.last;
      stats = done.stats;
    }
    notifyListeners();
  }
}
