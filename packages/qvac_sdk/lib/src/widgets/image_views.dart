import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../image_controller.dart';
import '../vision_controller.dart';
import 'common.dart';

/// A ready-made image generation screen for a [QvacImageController]: the
/// model, a prompt, size and steps, Generate and Stop, the steps as they
/// run, and the images.
class QvacImageView extends StatefulWidget {
  const QvacImageView({super.key, required this.controller, this.initialModel = '', this.modelConfig, this.onSave});

  final QvacImageController controller;

  /// A model file or `QvacModels` name for the loader.
  final String initialModel;

  /// The model's companion files and settings, as its family needs them.
  final Map<String, Object?>? modelConfig;

  /// Offers Save on each image when set.
  final QvacSaveBytes? onSave;

  @override
  State<QvacImageView> createState() => _QvacImageViewState();
}

class _QvacImageViewState extends State<QvacImageView> {
  final prompt = TextEditingController(text: 'a lighthouse on a cliff at sunset, oil painting');
  final negative = TextEditingController();
  var size = 512;
  var steps = 20.0;

  @override
  void dispose() {
    prompt.dispose();
    negative.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      final step = c.step;
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          QvacModelLoader(controller: c, initialSource: widget.initialModel, modelConfig: widget.modelConfig),
          const SizedBox(height: 16),
          TextField(
            controller: prompt,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(labelText: 'Describe the image'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: negative,
            decoration: const InputDecoration(labelText: 'Leave out (optional)', isDense: true),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<int>(
                segments: const [
                  ButtonSegment(value: 256, label: Text('256')),
                  ButtonSegment(value: 512, label: Text('512')),
                  ButtonSegment(value: 768, label: Text('768')),
                ],
                selected: {size},
                onSelectionChanged: c.running ? null : (s) => setState(() => size = s.first),
              ),
              SizedBox(
                width: 240,
                child: Row(
                  children: [
                    Text('${steps.round()} steps'),
                    Expanded(
                      child: Slider(
                        value: steps,
                        min: 4,
                        max: 50,
                        divisions: 46,
                        onChanged: c.running ? null : (v) => setState(() => steps = v),
                      ),
                    ),
                  ],
                ),
              ),
              QvacRunButton(
                controller: c,
                label: 'Generate',
                icon: Icons.auto_awesome_outlined,
                onRun: () => c.generate(
                  prompt.text,
                  negativePrompt: negative.text.trim().isEmpty ? null : negative.text.trim(),
                  width: size,
                  height: size,
                  steps: steps.round(),
                ),
              ),
            ],
          ),
          if (c.running)
            QvacProgressLine(
              value: c.fraction,
              label: step == null ? 'Starting' : 'Step ${step.step} of ${step.totalSteps}',
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final (i, png) in c.images.indexed)
                _Picture(png: png, name: 'qvac_image_${i + 1}.png', onSave: widget.onSave),
            ],
          ),
        ],
      );
    },
  );
}

/// A ready-made upscaling screen for a [QvacUpscaleController]: choose an
/// image, enlarge it, see both sizes.
class QvacUpscaleView extends StatelessWidget {
  const QvacUpscaleView({
    super.key,
    required this.controller,
    required this.pickImage,
    this.initialModel = 'REALESRGAN_X4PLUS_ANIME_6B',
    this.onSave,
  });

  final QvacUpscaleController controller;
  final QvacPickBytes? pickImage;
  final String initialModel;
  final QvacSaveBytes? onSave;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final c = controller;
      final s = c.stats;
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          QvacModelLoader(
            controller: c,
            initialSource: initialModel,
            suggestions: const ['REALESRGAN_X4PLUS_ANIME_6B'],
          ),
          const SizedBox(height: 16),
          QvacImageInput(
            image: c.source,
            pick: pickImage,
            enabled: c.ready && !c.running,
            label: 'Choose an image to enlarge',
            onPicked: c.upscale,
          ),
          if (c.running) const QvacProgressLine(value: null, label: 'Enlarging'),
          if (c.output case final png?) ...[
            const SizedBox(height: 12),
            if (s != null)
              Text(
                '${s.width} x ${s.height} px in ${s.upscaleMs?.round()} ms on the ${s.backendDevice?.toUpperCase()}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            const SizedBox(height: 8),
            _Picture(png: png, name: 'qvac_upscaled.png', onSave: onSave, size: 320),
          ],
        ],
      );
    },
  );
}

/// A ready-made text reader for a [QvacOcrController]: choose an image, see
/// each block of text with how sure the model is.
class QvacOcrView extends StatelessWidget {
  const QvacOcrView({super.key, required this.controller, required this.pickImage, this.initialModel = 'OCR_LATIN'});

  final QvacOcrController controller;
  final QvacPickBytes? pickImage;
  final String initialModel;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final c = controller;
      final theme = Theme.of(context);
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          QvacModelLoader(controller: c, initialSource: initialModel, suggestions: const ['OCR_LATIN']),
          const SizedBox(height: 16),
          QvacImageInput(
            image: c.image,
            pick: pickImage,
            enabled: c.ready && !c.running,
            label: 'Choose an image with text',
            onPicked: c.read,
          ),
          if (c.running) const QvacProgressLine(value: null, label: 'Reading'),
          if (c.blocks.isNotEmpty) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(child: Text('${c.blocks.length} blocks of text', style: theme.textTheme.titleSmall)),
                TextButton.icon(
                  onPressed: () => Clipboard.setData(ClipboardData(text: c.text)),
                  icon: const Icon(Icons.copy_outlined, size: 18),
                  label: const Text('Copy all'),
                ),
              ],
            ),
            for (final b in c.blocks)
              ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: SelectableText(b.text),
                trailing: b.confidence == null ? null : Text('${(b.confidence! * 100).round()}%'),
              ),
          ] else if (c.image != null && !c.running && c.error == null && c.stats != null)
            const Padding(padding: EdgeInsets.only(top: 12), child: Text('No text was found in this image.')),
        ],
      );
    },
  );
}

/// A ready-made classifier for a [QvacClassifyController]: choose an image,
/// see what the model thinks it shows, most likely first.
class QvacClassifyView extends StatelessWidget {
  const QvacClassifyView({
    super.key,
    required this.controller,
    required this.pickImage,
    this.initialModel = 'MOBILENETV3_3CLASS_V3_FP16',
  });

  final QvacClassifyController controller;
  final QvacPickBytes? pickImage;
  final String initialModel;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: controller,
    builder: (context, _) {
      final c = controller;
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          QvacModelLoader(
            controller: c,
            initialSource: initialModel,
            suggestions: const ['MOBILENETV3_3CLASS_V3_FP16'],
          ),
          const SizedBox(height: 16),
          QvacImageInput(
            image: c.image,
            pick: pickImage,
            enabled: c.ready && !c.running,
            label: 'Choose an image to classify',
            onPicked: c.classify,
          ),
          if (c.running) const QvacProgressLine(value: null, label: 'Looking'),
          const SizedBox(height: 12),
          for (final r in c.results)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: Text(r.label)),
                      Text('${(r.confidence * 100).toStringAsFixed(1)}%'),
                    ],
                  ),
                  const SizedBox(height: 4),
                  LinearProgressIndicator(value: r.confidence.clamp(0, 1).toDouble()),
                ],
              ),
            ),
        ],
      );
    },
  );
}

class _Picture extends StatelessWidget {
  const _Picture({required this.png, required this.name, this.onSave, this.size = 256});
  final Uint8List png;
  final String name;
  final QvacSaveBytes? onSave;
  final double size;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.memory(png, width: size, height: size, fit: BoxFit.contain, gaplessPlayback: true),
      ),
      if (onSave != null)
        TextButton.icon(
          onPressed: () => saveAndTell(context, onSave!, name, png),
          icon: const Icon(Icons.save_alt, size: 18),
          label: const Text('Save'),
        ),
    ],
  );
}
