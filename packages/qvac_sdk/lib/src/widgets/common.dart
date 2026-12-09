import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:qvac/qvac.dart';

import '../feature_controller.dart';
import '../file_picker.dart';

/// Gets the bytes of a file the user chooses, or null when they cancel. The
/// ready-made views take one for their image and audio inputs, such as
/// `QvacFilePicker.pickBytes` where it is supported.
typedef QvacPickBytes = Future<Uint8List?> Function();

/// Saves [bytes] under a name like [suggestedName] and returns a sentence to
/// show, such as where it went, or null to show nothing.
typedef QvacSaveBytes = Future<String?> Function(String suggestedName, Uint8List bytes);

/// [bytes] in the unit people read: `17.9 MB`, `2.2 GB`.
String formatBytes(num bytes) {
  if (bytes >= 1e9) return '${(bytes / 1e9).toStringAsFixed(1)} GB';
  if (bytes >= 1e6) return '${(bytes / 1e6).toStringAsFixed(1)} MB';
  if (bytes >= 1e3) return '${(bytes / 1e3).toStringAsFixed(1)} kB';
  return '${bytes.round()} B';
}

/// The line every feature view starts with: which model, and a Load button
/// that shows the download in percent. Under it: what is loaded, the fit
/// check's words, and the controller's error.
///
/// With [load] (for a model made of several files, such as
/// `QvacMusicController.loadAceStep`) there is no text field, only a button
/// reading [loadLabel].
///
/// On macOS and iOS, on device, a folder button beside the field opens the
/// system's file picker ([QvacFilePicker]), so a sandboxed app can load a
/// model from anywhere the user chooses; [onPicked] gets the file, with the
/// bookmark that opens it again on a later launch.
class QvacModelLoader extends StatefulWidget {
  const QvacModelLoader({
    super.key,
    required this.controller,
    this.initialSource = '',
    this.suggestions = const [],
    this.modelConfig,
    this.load,
    this.loadLabel = 'Load',
    this.onPicked,
  });

  final QvacFeatureController controller;

  /// What the field holds at first: a `QvacModels` name or a file path on
  /// device, a model alias on a server.
  final String initialSource;

  /// Registry names offered under the field, such as `OCR_LATIN`.
  final List<String> suggestions;

  /// The `modelConfig` the load sends; null keeps the controller's default.
  final Map<String, Object?>? modelConfig;

  /// Loads a model made of several files, in place of the field.
  final Future<void> Function()? load;
  final String loadLabel;

  /// Called with each model file chosen with the picker.
  final ValueChanged<QvacPickedFile>? onPicked;

  @override
  State<QvacModelLoader> createState() => _QvacModelLoaderState();
}

class _QvacModelLoaderState extends State<QvacModelLoader> {
  late final source = TextEditingController(text: widget.initialSource);
  String? pickError;

  @override
  void dispose() {
    source.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    setState(() => pickError = null);
    try {
      final file = await QvacFilePicker.pick(extensions: QvacFilePicker.modelExtensions, title: 'Choose a model file');
      if (file == null || !mounted) return;
      setState(() => source.text = file.path);
      widget.onPicked?.call(file);
    } on Object catch (e) {
      if (mounted) setState(() => pickError = plainError(e));
    }
  }

  Future<void> _load() async {
    final load = widget.load;
    if (load != null) return load();
    final text = source.text.trim();
    if (text.isNotEmpty) await widget.controller.loadModel(text, modelConfig: widget.modelConfig);
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      final theme = Theme.of(context);
      final progress = c.progress;
      final button = FilledButton.icon(
        onPressed: c.busy || c.running ? null : _load,
        icon: c.busy
            ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
            : const Icon(Icons.download_outlined),
        label: Text(
          c.busy
              ? (progress == null ? 'Loading' : '${progress.toStringAsFixed(0)}%')
              : (widget.load == null ? 'Load' : widget.loadLabel),
        ),
      );
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (widget.load == null)
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: source,
                    enabled: !c.busy,
                    decoration: InputDecoration(
                      labelText: c.connection.onDevice
                          ? 'Model: a QvacModels name or a file'
                          : 'Model alias on the server',
                      isDense: true,
                    ),
                    onSubmitted: (_) => _load(),
                  ),
                ),
                if (c.connection.onDevice && QvacFilePicker.isSupported)
                  IconButton(
                    tooltip: 'Choose a model file',
                    onPressed: c.busy ? null : _pick,
                    icon: const Icon(Icons.folder_open_outlined),
                  ),
                const SizedBox(width: 12),
                button,
              ],
            )
          else
            Align(alignment: Alignment.centerLeft, child: button),
          if (widget.load == null && widget.suggestions.isNotEmpty && c.modelId == null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  for (final name in widget.suggestions)
                    ActionChip(
                      label: Text(_withSize(name)),
                      onPressed: c.busy ? null : () => setState(() => source.text = name),
                    ),
                ],
              ),
            ),
          if (c.busy && progress != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(value: progress / 100),
            ),
          if (c.modelSource != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('Loaded: ${c.modelSource}', style: theme.textTheme.bodySmall),
            ),
          if (c.fit != null && c.error == null && c.modelId != null)
            Text(c.fit!.reason, style: theme.textTheme.bodySmall),
          QvacErrorText(c.error),
        ],
      );
    },
  );
}

String _withSize(String name) {
  final m = QvacModels.byName[name];
  return m == null ? name : '$name · ${formatBytes(m.expectedSize)}';
}

/// An error in plain words, in the theme's error colour; nothing when null.
class QvacErrorText extends StatelessWidget {
  const QvacErrorText(this.error, {super.key});
  final String? error;

  @override
  Widget build(BuildContext context) {
    final e = error;
    if (e == null) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.error_outline, size: 18, color: scheme.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(e, style: TextStyle(color: scheme.error)),
          ),
        ],
      ),
    );
  }
}

/// The main action of a view: [label] while idle, Stop while it runs.
class QvacRunButton extends StatelessWidget {
  const QvacRunButton({
    super.key,
    required this.controller,
    required this.label,
    required this.icon,
    required this.onRun,
  });

  final QvacFeatureController controller;
  final String label;
  final IconData icon;

  /// Null keeps the button off, such as before there is anything to send.
  final VoidCallback? onRun;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    if (c.running) {
      return FilledButton.tonalIcon(onPressed: c.stop, icon: const Icon(Icons.stop), label: const Text('Stop'));
    }
    return FilledButton.icon(onPressed: c.ready ? onRun : null, icon: Icon(icon), label: Text(label));
  }
}

/// Progress of a running call: a bar (empty until the first step) and a
/// line such as `Step 3 of 20`.
class QvacProgressLine extends StatelessWidget {
  const QvacProgressLine({super.key, required this.value, required this.label});

  /// 0 to 1, or null when not known yet.
  final double? value;
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LinearProgressIndicator(value: value),
        const SizedBox(height: 4),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );
}

/// A chosen image with a button to choose another, through [pick].
class QvacImageInput extends StatelessWidget {
  const QvacImageInput({
    super.key,
    required this.image,
    required this.pick,
    required this.onPicked,
    this.label = 'Choose an image',
    this.enabled = true,
  });

  final Uint8List? image;

  /// Null when this app offers no way to choose a file: the button is off.
  final QvacPickBytes? pick;
  final ValueChanged<Uint8List> onPicked;
  final String label;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final picked = image;
    return Row(
      children: [
        Container(
          width: 72,
          height: 72,
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(8),
          ),
          clipBehavior: Clip.antiAlias,
          child: picked == null
              ? Icon(Icons.image_outlined, color: Theme.of(context).colorScheme.onSurfaceVariant)
              : Image.memory(picked, fit: BoxFit.cover, gaplessPlayback: true),
        ),
        const SizedBox(width: 12),
        OutlinedButton.icon(
          onPressed: enabled && pick != null
              ? () async {
                  final bytes = await pick!();
                  if (bytes != null) onPicked(bytes);
                }
              : null,
          icon: const Icon(Icons.folder_open_outlined),
          label: Text(label),
        ),
      ],
    );
  }
}

/// Saves [bytes] with [save] and shows the sentence it returns at the
/// bottom of the screen, or its error in plain words.
Future<void> saveAndTell(BuildContext context, QvacSaveBytes save, String name, Uint8List bytes) async {
  final messenger = ScaffoldMessenger.maybeOf(context);
  String? message;
  try {
    message = await save(name, bytes);
  } on Object catch (e) {
    message = plainError(e);
  }
  if (message != null) messenger?.showSnackBar(SnackBar(content: Text(message)));
}
