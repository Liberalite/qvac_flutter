import 'dart:typed_data';

import 'package:qvac/qvac.dart';

import 'feature_controller.dart';

/// Reading the text in an image on this device (`ocr`), with a model such as
/// `OCR_LATIN`. Blocks arrive in [blocks] as they are found. A QVAC server
/// does not offer this.
class QvacOcrController extends QvacFeatureController {
  QvacOcrController(super.connection);

  @override
  String get modelType => ModelType.ocr;

  @override
  String get onDeviceOnly => 'Reading text in images';

  /// The image of the last run.
  Uint8List? image;

  /// The blocks found so far, in the order the model found them.
  List<OcrTextBlock> blocks = const [];

  /// The last finished run's numbers (`detectionTime`, `recognitionTime`,
  /// `totalTime`).
  Map<String, Object?>? stats;

  /// All the text found, one block per line.
  String get text => blocks.map((b) => b.text).join('\n');

  /// Reads the text in [image] (PNG or JPEG bytes). [paragraph] merges lines
  /// into paragraphs.
  Future<void> read(List<int> image, {bool? paragraph}) async {
    this.image = Uint8List.fromList(image);
    blocks = const [];
    stats = null;
    final found = <OcrTextBlock>[];
    final done = await runCall(
      (client, id) => client.ocr(modelId: id, image: QvacMedia.bytes(image), paragraph: paragraph),
      onItem: (batch) => blocks = List.unmodifiable(found..addAll(batch)),
    );
    if (done != null) {
      blocks = done.blocks;
      stats = done.stats;
    }
    notifyListeners();
  }
}

/// Telling what an image shows on this device (`classify`), with a model
/// such as `MOBILENETV3_3CLASS_V3_FP16` (3.1 MB). A QVAC server does not
/// offer this.
class QvacClassifyController extends QvacFeatureController {
  QvacClassifyController(super.connection);

  @override
  String get modelType => QvacModelType.ggmlClassification;

  @override
  String get onDeviceOnly => 'Image classification';

  /// The image of the last run.
  Uint8List? image;

  /// What the model saw in it, most confident first.
  List<ClassificationResult> results = const [];

  /// Classifies [image] (PNG or JPEG bytes), keeping the [topK] best.
  Future<void> classify(List<int> image, {int topK = 3}) async {
    this.image = Uint8List.fromList(image);
    results = const [];
    final found = await runRequest(
      (client, id, requestId) => client.classify(modelId: id, image: image, topK: topK, requestId: requestId),
    );
    if (found != null) results = found;
    notifyListeners();
  }
}
