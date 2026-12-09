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
