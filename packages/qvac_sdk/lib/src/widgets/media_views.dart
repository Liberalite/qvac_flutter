import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qvac/qvac.dart';

import '../music_controller.dart';
import '../translate_controller.dart';
import '../video_controller.dart';
import 'common.dart';

/// A ready-made translator for a [QvacTranslateController]: the model, the
/// language pair, the text, and the translation as it streams in.
class QvacTranslateView extends StatefulWidget {
  const QvacTranslateView({
    super.key,
    required this.controller,
    this.initialModel = 'BERGAMOT_EN_ES',
    this.initialText = 'Running AI on the device keeps your words on it.',
  });

  final QvacTranslateController controller;
  final String initialModel;
  final String initialText;

  @override
  State<QvacTranslateView> createState() => _QvacTranslateViewState();
}

class _QvacTranslateViewState extends State<QvacTranslateView> {
  late final text = TextEditingController(text: widget.initialText);

  @override
  void dispose() {
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      final theme = Theme.of(context);
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          QvacModelLoader(controller: c, initialSource: widget.initialModel, suggestions: const ['BERGAMOT_EN_ES']),
          const SizedBox(height: 8),
          Text(
            c.chatModel
                ? 'A chat model translates ${c.from.isEmpty ? 'from any language' : 'from ${c.from}'} to ${c.to}.'
                : 'This translation model turns ${c.from} into ${c.to}; the pair is fixed when it loads.',
            style: theme.textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: text,
            minLines: 3,
            maxLines: 8,
            decoration: const InputDecoration(labelText: 'Text to translate'),
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: QvacRunButton(
              controller: c,
              label: 'Translate',
              icon: Icons.translate,
              onRun: () => c.translate(text.text),
            ),
          ),
          const SizedBox(height: 16),
          if (c.output.isNotEmpty)
            Card.outlined(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: SelectableText(c.output, style: theme.textTheme.bodyLarge)),
                    IconButton(
                      tooltip: 'Copy',
                      onPressed: () => Clipboard.setData(ClipboardData(text: c.output)),
                      icon: const Icon(Icons.copy_outlined),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    },
  );
}

/// A ready-made music screen for a [QvacMusicController]: load ACE-Step,
/// make a track from a caption and lyrics, save it, and describe a
/// recording.
class QvacMusicView extends StatefulWidget {
  const QvacMusicView({super.key, required this.controller, this.pickAudio, this.onSave});

  final QvacMusicController controller;

  /// Chooses a WAV file to describe; null hides that part.
  final QvacPickBytes? pickAudio;
  final QvacSaveBytes? onSave;

  @override
  State<QvacMusicView> createState() => _QvacMusicViewState();
}

class _QvacMusicViewState extends State<QvacMusicView> {
  final caption = TextEditingController(text: 'warm ambient piano, slow, soft rain');
  final lyrics = TextEditingController();
  var seconds = 10.0;

  @override
  void dispose() {
    caption.dispose();
    lyrics.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      final theme = Theme.of(context);
      final stage = c.stage;
      final size = QvacMusicController.aceStep.values.fold<int>(0, (s, m) => s + m.expectedSize);
      final audio = c.audio;
      final d = c.description;
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          QvacModelLoader(controller: c, load: c.loadAceStep, loadLabel: 'Load ACE-Step (${formatBytes(size)})'),
          const SizedBox(height: 16),
          TextField(
            controller: caption,
            decoration: const InputDecoration(labelText: 'Style: instruments, mood, tempo'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: lyrics,
            minLines: 2,
            maxLines: 6,
            decoration: const InputDecoration(labelText: 'Lyrics (optional)'),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Text('${seconds.round()} s'),
              Expanded(
                child: Slider(
                  value: seconds,
                  min: 5,
                  max: 60,
                  divisions: 11,
                  onChanged: c.running ? null : (v) => setState(() => seconds = v),
                ),
              ),
              QvacRunButton(
                controller: c,
                label: 'Make music',
                icon: Icons.music_note_outlined,
                onRun: () => c.generate(caption.text, lyrics: lyrics.text, seconds: seconds),
              ),
            ],
          ),
          if (c.running)
            QvacProgressLine(
              value: stage == null || stage.total <= 0 ? null : stage.step / stage.total,
              label: stage == null ? 'Starting' : '$stage',
            ),
          if (audio != null) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${audio.seconds.toStringAsFixed(1)} s at ${audio.sampleRate} Hz'
                    '${c.stats?.metadata?.seed == null ? '' : ', seed ${c.stats!.metadata!.seed}'}',
                  ),
                ),
                if (widget.onSave != null)
                  OutlinedButton.icon(
                    onPressed: () => saveAndTell(context, widget.onSave!, 'qvac_music.wav', c.wav!),
                    icon: const Icon(Icons.save_alt),
                    label: const Text('Save as WAV'),
                  ),
              ],
            ),
          ],
          if (widget.pickAudio != null) ...[
            const Divider(height: 32),
            Text('Describe a recording', style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: c.ready && !c.running
                    ? () async {
                        final wav = await widget.pickAudio!();
                        if (wav != null) await c.describeWav(wav);
                      }
                    : null,
                icon: const Icon(Icons.hearing_outlined),
                label: const Text('Choose a WAV file'),
              ),
            ),
            if (d != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: SelectableText(
                  [
                    d.caption,
                    [
                      if (d.bpm != null) '${d.bpm!.round()} bpm',
                      ?d.keyScale,
                      ?d.timeSignature,
                      ?d.vocalLanguage,
                    ].join(', '),
                  ].where((l) => l.isNotEmpty).join('\n'),
                ),
              ),
          ],
        ],
      );
    },
  );
}

/// A ready-made video screen for a [QvacVideoController]: load Wan 2.2, make
/// a 2-second clip from a prompt with Tether's Turbo recipe, save it.
class QvacVideoView extends StatefulWidget {
  const QvacVideoView({super.key, required this.controller, this.onSave});

  final QvacVideoController controller;
  final QvacSaveBytes? onSave;

  /// The prompt the screen starts with: Tether's own Wan 2.2 example's.
  static const tetherPrompt =
      'A single white porcelain espresso cup on a dark walnut table beside a sunlit window, '
      'delicate steam curling upward, slow circular camera move, warm morning light, '
      'sharp ceramic texture, realistic continuous motion';

  /// Tether's tip for this Turbo model. At the quick size this screen asks
  /// for, most clips still come out broken into blocks, with this prompt too
  /// (measured 2026-12-10, docs/BENCHMARKS.md).
  static const promptTip =
      'Works best when you name the camera move and the light, and describe continuous motion, not a pose.';

  /// How long one clip took on the machine it was measured on (2026-12-10).
  static const expectedTime =
      'A clip takes 16 to 20 minutes on an Apple M5 Max, and longer on a smaller machine. '
      'Keep the app open until it is done.';

  @override
  State<QvacVideoView> createState() => _QvacVideoViewState();
}

class _QvacVideoViewState extends State<QvacVideoView> {
  final prompt = TextEditingController(text: QvacVideoView.tetherPrompt);

  @override
  void dispose() {
    prompt.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      final step = c.step;
      final size = [
        QvacVideoController.wan,
        ...QvacVideoController.wanParts.values,
      ].fold<int>(0, (s, m) => s + m.expectedSize);
      final video = c.video;
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          QvacModelLoader(controller: c, load: c.loadWan, loadLabel: 'Load Wan 2.2 (${formatBytes(size)})'),
          const SizedBox(height: 16),
          TextField(
            controller: prompt,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(
              labelText: 'Describe the clip',
              helperText: QvacVideoView.promptTip,
              helperMaxLines: 2,
            ),
          ),
          const SizedBox(height: 8),
          Text(QvacVideoView.expectedTime, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 8),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: QvacRunButton(
              controller: c,
              label: 'Make video',
              icon: Icons.movie_outlined,
              onRun: () => c.generate(prompt.text),
            ),
          ),
          if (c.running)
            // After its steps the worker reports one more stage, 0 of 1: the
            // frames being made from them, the longest part of the run.
            switch (step) {
              null => const QvacProgressLine(value: null, label: 'Starting'),
              VideoProgressTick(totalSteps: 1) => const QvacProgressLine(
                value: null,
                label: 'Making the frames: the longest part',
              ),
              VideoProgressTick(:final step, :final totalSteps) => QvacProgressLine(
                value: c.fraction,
                label: 'Step $step of $totalSteps',
              ),
            },
          if (video != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${c.stats?.videoFrames} frames, ${c.stats?.width} x ${c.stats?.height}, '
                      '${formatBytes(video.length)}',
                    ),
                  ),
                  if (widget.onSave != null)
                    OutlinedButton.icon(
                      onPressed: () => saveAndTell(context, widget.onSave!, 'qvac_video.avi', video),
                      icon: const Icon(Icons.save_alt),
                      label: const Text('Save video'),
                    ),
                ],
              ),
            ),
        ],
      );
    },
  );
}

/// A ready-made world for a [QvacWorldController]: load ABot World, start a
/// world from a picture and a prompt, then walk it with W A S D (move) and
/// I J K L (look), on screen or on a keyboard.
class QvacWorldView extends StatefulWidget {
  const QvacWorldView({super.key, required this.controller, required this.pickImage});

  final QvacWorldController controller;
  final QvacPickBytes? pickImage;

  @override
  State<QvacWorldView> createState() => _QvacWorldViewState();
}

class _QvacWorldViewState extends State<QvacWorldView> {
  final prompt = TextEditingController(text: 'a quiet forest path in the morning');
  final focus = FocusNode(debugLabel: 'world keys');
  Uint8List? start;
  final held = <WalkKey>{};

  static final _keys = {
    LogicalKeyboardKey.keyW: WalkKey.w,
    LogicalKeyboardKey.keyA: WalkKey.a,
    LogicalKeyboardKey.keyS: WalkKey.s,
    LogicalKeyboardKey.keyD: WalkKey.d,
    LogicalKeyboardKey.keyI: WalkKey.i,
    LogicalKeyboardKey.keyJ: WalkKey.j,
    LogicalKeyboardKey.keyK: WalkKey.k,
    LogicalKeyboardKey.keyL: WalkKey.l,
  };

  @override
  void dispose() {
    prompt.dispose();
    focus.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final key = _keys[event.logicalKey];
    if (key == null || event is! KeyDownEvent) return KeyEventResult.ignored;
    final pressed = {for (final k in HardwareKeyboard.instance.logicalKeysPressed) ?_keys[k], key};
    widget.controller.step(pressed);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      final size = [
        QvacWorldController.abot,
        ...QvacWorldController.abotParts.values,
      ].fold<int>(0, (s, m) => s + m.expectedSize);
      final frame = c.frame;
      return Focus(
        focusNode: focus,
        onKeyEvent: _onKey,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            QvacModelLoader(controller: c, load: c.loadAbotWorld, loadLabel: 'Load ABot World (${formatBytes(size)})'),
            const SizedBox(height: 16),
            TextField(
              controller: prompt,
              decoration: const InputDecoration(labelText: 'Describe the world'),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: QvacImageInput(
                    image: start,
                    pick: widget.pickImage,
                    label: 'Its first picture',
                    onPicked: (b) => setState(() => start = b),
                  ),
                ),
                QvacRunButton(
                  controller: c,
                  label: 'Create world',
                  icon: Icons.public,
                  onRun: start == null ? null : () => c.create(prompt.text, start!),
                ),
              ],
            ),
            if (c.running) const QvacProgressLine(value: null, label: 'Working'),
            if (frame != null) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(frame, fit: BoxFit.contain, gaplessPlayback: true, height: 360),
              ),
            ],
            if (c.hasWorld) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final k in WalkKey.values)
                    FilterChip(
                      label: Text(k.wire),
                      selected: held.contains(k),
                      onSelected: (on) => setState(() => on ? held.add(k) : held.remove(k)),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  FilledButton.icon(
                    onPressed: c.running ? null : () => c.step({...held}),
                    icon: const Icon(Icons.directions_walk),
                    label: const Text('Walk one block'),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Or press W A S D to move and I J K L to look, with this screen focused.',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ),
                ],
              ),
              if (c.stats case final s?)
                Text('${s.frames} frames in ${s.stepMs?.round()} ms', style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
        ),
      );
    },
  );
}
