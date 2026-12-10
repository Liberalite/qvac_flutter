/// One model of the QVAC registry, as `contract/<version>/models.json` lists
/// it. The generated `QvacModels` holds one constant per model.
class QvacModel {
  const QvacModel({
    required this.name,
    required this.src,
    required this.engine,
    required this.addon,
    required this.expectedSize,
    required this.sha256Checksum,
    this.quantization = '',
    this.params = '',
    this.registryPath,
    this.registrySource,
    this.modelId,
    this.blobCoreKey,
    this.blobBlockOffset,
    this.blobBlockLength,
    this.blobByteOffset,
    this.replacedBy,
  });

  /// A `ModelRegistryEntry` from `modelRegistryList`, `modelRegistrySearch` or
  /// `modelRegistryGetModel`. Its [src] is `registry://<source>/<path>`, the
  /// rule every model in `contract/0.26.0/models.json` follows.
  factory QvacModel.fromRegistryEntry(Map<String, Object?> entry) {
    int? n(String key) => (entry[key] as num?)?.toInt();
    final source = entry['registrySource'] as String;
    final path = entry['registryPath'] as String;
    return QvacModel(
      name: entry['name'] as String? ?? path,
      src: 'registry://$source/$path',
      engine: entry['engine'] as String? ?? '',
      addon: entry['addon'] as String? ?? '',
      expectedSize: n('expectedSize') ?? 0,
      sha256Checksum: entry['sha256Checksum'] as String? ?? '',
      quantization: entry['quantization'] as String? ?? '',
      params: entry['params'] as String? ?? '',
      registryPath: path,
      registrySource: source,
      modelId: entry['modelId'] as String?,
      blobCoreKey: entry['blobCoreKey'] as String?,
      blobBlockOffset: n('blobBlockOffset'),
      blobBlockLength: n('blobBlockLength'),
      blobByteOffset: n('blobByteOffset'),
    );
  }

  /// The constant's name, the same in the JS, Python and Kotlin SDKs.
  final String name;

  /// What `loadModel` sends as `modelSrc`, such as `registry://hf/...`.
  final String src;

  /// The canonical model type, which `loadModel` sends as `modelType`.
  final String engine;
  final String addon;

  /// Download size in bytes.
  final int expectedSize;
  final String sha256Checksum;
  final String quantization;
  final String params;
  final String? registryPath;
  final String? registrySource;
  final String? modelId;
  final String? blobCoreKey;
  final int? blobBlockOffset;
  final int? blobBlockLength;
  final int? blobByteOffset;

  /// Set on a renamed model's old constant.
  final String? replacedBy;

  bool get deprecated => replacedBy != null;

  /// The whole descriptor, as `assessModelFit` takes it.
  Map<String, Object?> toDescriptor() => {
    'name': name,
    'src': src,
    'registryPath': ?registryPath,
    'registrySource': ?registrySource,
    'blobCoreKey': ?blobCoreKey,
    'blobBlockOffset': ?blobBlockOffset,
    'blobBlockLength': ?blobBlockLength,
    'blobByteOffset': ?blobByteOffset,
    'modelId': ?modelId,
    'expectedSize': expectedSize,
    'sha256Checksum': sha256Checksum,
    'addon': addon,
    'engine': engine,
    'quantization': quantization,
    'params': params,
  };

  @override
  String toString() => 'QvacModel($name, ${(expectedSize / 1e6).toStringAsFixed(1)} MB, $engine)';
}

/// One load as `loadModel` takes it, for a fit check: the [model] (null when
/// every file is named in [modelConfig], as for an AudioGen model) loaded as
/// [modelType] with [modelConfig].
///
/// A model made of several files is checked this way, as one load: the
/// worker cannot check a companion file (a text encoder, a VAE) on its own,
/// and an upscaler or a world model only with the `mode` it loads in.
class QvacLoad {
  const QvacLoad({this.model, required this.modelType, this.modelConfig, String? label}) : _label = label;

  /// A registry model loaded as its own engine with [modelConfig].
  QvacLoad.of(QvacModel this.model, {this.modelConfig, String? label}) : modelType = model.engine, _label = label;

  final QvacModel? model;
  final String modelType;
  final Map<String, Object?>? modelConfig;
  final String? _label;

  /// What a person calls this load: the label given, else the model's name.
  String get name => _label ?? model?.name ?? modelType;

  /// The load as `assessModelFit` takes it.
  Map<String, Object?> toJson() => {
    'modelSrc': ?model?.toDescriptor(),
    'modelType': modelType,
    'modelConfig': ?modelConfig,
  };
}
