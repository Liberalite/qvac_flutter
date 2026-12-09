import 'package:qvac/qvac.dart';

import 'feature_controller.dart';

/// Translation on this device (`translate`).
///
/// With a translation model (Bergamot, such as `BERGAMOT_EN_ES`, 31.6 MB) the
/// language pair is fixed when it loads: [from] and [to] go in its config.
/// With a chat model (`QvacModels` chat names, or a GGUF file when
/// [chatModel] is set) the pair goes with each call. The translation streams
/// into [output]. A QVAC server does not offer this.
class QvacTranslateController extends QvacFeatureController {
  QvacTranslateController(super.connection, {this.from = 'en', this.to = 'es', this.chatModel = false});

  /// The language to translate from, such as `en`. A chat model detects it
  /// when it is empty.
  String from;

  /// The language to translate to, such as `es`.
  String to;

  /// Whether the loaded model is a chat model prompted to translate. Set
  /// from the registry when a `QvacModels` name loads; set it yourself for a
  /// chat model file.
  bool chatModel;

  @override
  String get modelType => chatModel ? ModelType.llm : QvacModelType.nmtcppTranslation;

  @override
  String get onDeviceOnly => 'Translation';

  /// A Bergamot model is one language pair, named when it loads.
  @override
  Map<String, Object?>? get defaultModelConfig => chatModel ? null : {'engine': 'Bergamot', 'from': from, 'to': to};

  /// The translation so far, then the whole of it.
  String output = '';

  /// The last finished run's numbers, as the worker reported them.
  Map<String, Object?>? stats;

  @override
  Future<void> loadModel(String source, {Map<String, Object?>? modelConfig}) {
    final engine = QvacModels.byName[source]?.engine;
    if (engine != null) chatModel = engine == ModelType.llm;
    return super.loadModel(source, modelConfig: modelConfig);
  }

  /// Translates [text], streaming it into [output].
  Future<void> translate(String text) async {
    if (text.trim().isEmpty) return;
    output = '';
    stats = null;
    final done = await runCall(
      (client, id) => client.translate(
        modelId: id,
        modelType: chatModel ? 'llm' : 'nmt',
        text: text,
        from: chatModel && from.isNotEmpty ? from : null,
        to: chatModel ? to : null,
      ),
      onItem: (token) => output += token,
    );
    if (done != null) {
      output = done.text;
      stats = done.stats;
    }
    notifyListeners();
  }
}
