import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:qvac_sdk/qvac_sdk.dart';

import 'files_stub.dart' if (dart.library.io) 'files_io.dart';

/// Holds the one QVAC connection the feature pages share.
class ConnectionHolder extends ChangeNotifier {
  ConnectionHolder([this.connection]);
  QvacConnection? connection;
  bool connecting = false;
  String? error;

  /// On this device, or the reason QVAC cannot run here.
  Future<void> connectHere() => _connect(connectQvac);

  /// The QVAC server at [server], only because the user chose it.
  Future<void> connectServer(String server) => _connect(() async => connectQvacServer(Uri.parse(server.trim())));

  Future<void> _connect(Future<QvacConnection> Function() open) async {
    connecting = true;
    error = null;
    notifyListeners();
    try {
      await connection?.close();
      connection = null;
      connection = await open();
    } on Object catch (e) {
      error = plainError(e);
    } finally {
      connecting = false;
      notifyListeners();
    }
  }

  @override
  void dispose() {
    unawaited(connection?.close());
    super.dispose();
  }
}

/// Shows [build] once connected; until then a Connect card with the reason.
class ConnectionGate extends StatefulWidget {
  const ConnectionGate({super.key, required this.holder, required this.build});
  final ConnectionHolder holder;
  final Widget Function(QvacConnection connection) build;

  @override
  State<ConnectionGate> createState() => _ConnectionGateState();
}

class _ConnectionGateState extends State<ConnectionGate> {
  final server = TextEditingController(text: 'http://127.0.0.1:11435/v1/');

  @override
  void dispose() {
    server.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.holder,
    builder: (context, _) {
      final c = widget.holder.connection;
      if (c != null) {
        return Column(
          children: [
            ListTile(
              dense: true,
              leading: Icon(c.onDevice ? Icons.memory : Icons.dns_outlined),
              title: Text(c.description),
              subtitle: Text(c.support.reason),
            ),
            // A new connection gets new controllers.
            Expanded(
              child: KeyedSubtree(key: ObjectKey(c), child: widget.build(c)),
            ),
          ],
        );
      }
      return Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(onDeviceStatus, textAlign: TextAlign.center),
                const SizedBox(height: 16),
                FilledButton.icon(
                  onPressed: widget.holder.connecting || !onDeviceSupported ? null : widget.holder.connectHere,
                  icon: const Icon(Icons.memory),
                  label: Text(widget.holder.connecting ? 'Connecting' : 'Run on this device'),
                ),
                const SizedBox(height: 24),
                TextField(
                  controller: server,
                  decoration: const InputDecoration(
                    labelText: 'Or a QVAC server you choose (prompts leave this device)',
                  ),
                ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: widget.holder.connecting ? null : () => widget.holder.connectServer(server.text),
                  icon: const Icon(Icons.dns_outlined),
                  label: const Text('Use this server'),
                ),
                if (widget.holder.error != null) ...[
                  const SizedBox(height: 12),
                  Text(widget.holder.error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
                ],
              ],
            ),
          ),
        ),
      );
    },
  );
}

/// A file's bytes: the system picker on macOS and iOS (any folder, even in a
/// sandboxed app), a typed path on Windows and Linux, nothing on the web.
QvacPickBytes? filePicker(BuildContext context, List<String> extensions) {
  if (QvacFilePicker.isSupported) return () => QvacFilePicker.pickBytes(extensions: extensions);
  if (!filesAvailable) return null;
  return () async {
    final path = await askPath(context, extensions);
    return path == null ? null : readFileBytes(path);
  };
}

/// Asks for a file's path, on a page of its own. (Not `showDialog`: with
/// Flutter 3.47.9 any `showDialog` in an app makes `flutter build macos
/// --release` fail in the AOT snapshotter, measured 2026-12-09.)
Future<String?> askPath(BuildContext context, List<String> extensions) =>
    Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => _PathPage(extensions: extensions)));

class _PathPage extends StatefulWidget {
  const _PathPage({required this.extensions});
  final List<String> extensions;

  @override
  State<_PathPage> createState() => _PathPageState();
}

class _PathPageState extends State<_PathPage> {
  final field = TextEditingController();

  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Open a file')),
    body: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          TextField(
            controller: field,
            autofocus: true,
            decoration: InputDecoration(labelText: 'Path to a ${widget.extensions.join(', ')} file'),
            onSubmitted: (p) => Navigator.of(context).pop(p.trim()),
          ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton(
              onPressed: () => Navigator.of(context).pop(field.text.trim()),
              child: const Text('Open'),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Saves outputs to the app's temporary folder; off on the web.
final QvacSaveBytes? saveOutput = filesAvailable
    ? (name, bytes) async => 'Saved to ${await saveTempFile(name, bytes)}'
    : null;

/// The 16-bit samples of a WAV file: the bytes of its `data` chunk.
Uint8List wavData(Uint8List wav) {
  final b = ByteData.sublistView(wav);
  for (var i = 12; i + 8 <= wav.length;) {
    final size = b.getUint32(i + 4, Endian.little);
    if (String.fromCharCodes(wav.sublist(i, i + 4)) == 'data') {
      return Uint8List.sublistView(wav, i + 8, (i + 8 + size).clamp(0, wav.length));
    }
    i += 8 + size + (size.isOdd ? 1 : 0);
  }
  throw const FormatException('Not a WAV file: it has no data chunk');
}

/// A page that owns one controller for as long as it is shown.
abstract class ControllerPage<C extends ChangeNotifier> extends StatefulWidget {
  const ControllerPage({super.key, required this.connection});
  final QvacConnection connection;

  C create(QvacConnection connection);
  Widget view(BuildContext context, C controller);

  @override
  State<ControllerPage<C>> createState() => _ControllerPageState<C>();
}

class _ControllerPageState<C extends ChangeNotifier> extends State<ControllerPage<C>> {
  late final C controller = widget.create(widget.connection);

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.view(context, controller);
}

class VoiceInPage extends StatefulWidget {
  const VoiceInPage({super.key, required this.connection});
  final QvacConnection connection;
  @override
  State<VoiceInPage> createState() => _VoiceInPageState();
}

class _VoiceInPageState extends State<VoiceInPage> {
  late final voice = QvacVoiceInController(widget.connection);
  final file = TextEditingController();
  Uint8List? picked;

  @override
  void dispose() {
    voice.dispose();
    file.dispose();
    super.dispose();
  }

  Future<Uint8List> _wav() async => picked ?? await readFileBytes(file.text.trim());

  /// Plays a 16 kHz mono 16-bit WAV into the live path in 100 ms pieces, as
  /// a microphone would, with half a second of silence to close the sentence.
  Future<void> _streamFile() async {
    final pcm = wavData(await _wav());
    Stream<List<int>> mic() async* {
      for (var i = 0; i < pcm.length; i += 3200) {
        yield pcm.sublist(i, i + 3200 > pcm.length ? pcm.length : i + 3200);
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      yield Uint8List(16000);
    }

    await voice.listen(mic());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: voice,
    builder: (context, _) {
      final hasAudio = picked != null || (filesAvailable && file.text.trim().isNotEmpty);
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          QvacModelLoader(
            controller: voice,
            initialSource: widget.connection.onDevice ? 'WHISPER_TINY' : 'whisper',
            suggestions: widget.connection.onDevice ? const ['WHISPER_TINY'] : const [],
          ),
          const SizedBox(height: 12),
          if (QvacFilePicker.isSupported)
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () async {
                  final wav = await QvacFilePicker.pickBytes(extensions: const ['wav']);
                  if (wav != null) setState(() => picked = wav);
                },
                icon: const Icon(Icons.folder_open_outlined),
                label: Text(picked == null ? 'Choose a 16 kHz mono WAV file' : 'WAV file chosen'),
              ),
            )
          else
            TextField(
              controller: file,
              enabled: filesAvailable,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'A 16 kHz mono 16-bit WAV file', isDense: true),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              OutlinedButton(
                onPressed: voice.ready && hasAudio ? () async => voice.transcribeRecording(await _wav()) : null,
                child: const Text('Transcribe the file'),
              ),
              OutlinedButton(
                onPressed: voice.ready && !voice.listening && hasAudio ? _streamFile : null,
                child: const Text('Play it live, as a microphone'),
              ),
              if (voice.listening) FilledButton.tonal(onPressed: voice.stop, child: const Text('Stop')),
              TextButton(onPressed: voice.clear, child: const Text('Clear')),
            ],
          ),
          const SizedBox(height: 16),
          SelectableText(voice.transcript.isEmpty ? 'The transcript appears here.' : voice.transcript.trim()),
        ],
      );
    },
  );
}

class VoiceOutPage extends StatefulWidget {
  const VoiceOutPage({super.key, required this.connection});
  final QvacConnection connection;
  @override
  State<VoiceOutPage> createState() => _VoiceOutPageState();
}

class _VoiceOutPageState extends State<VoiceOutPage> {
  // Supertonic takes its voice when it loads (modelConfig below); the worker
  // refuses a voice sent with each request for it.
  late final speaker = QvacVoiceOutController(widget.connection);
  final text = TextEditingController(text: 'Hello! This voice was made on this device by QVAC.');

  @override
  void dispose() {
    speaker.dispose();
    text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: speaker,
    builder: (context, _) {
      final s = speaker.speech;
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          QvacModelLoader(
            controller: speaker,
            initialSource: widget.connection.onDevice ? 'TTS_MULTILINGUAL_SUPERTONIC3_Q4_0' : 'tts',
            modelConfig: widget.connection.onDevice
                ? {'ttsEngine': 'supertonic', 'language': 'en', 'voice': 'F1'}
                : null,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: text,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(labelText: 'Text to speak'),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.icon(
                onPressed: speaker.ready && !speaker.speaking ? () => speaker.speak(text.text) : null,
                icon: const Icon(Icons.record_voice_over),
                label: Text(speaker.speaking ? '${speaker.secondsSoFar.toStringAsFixed(1)} s made' : 'Speak'),
              ),
              if (speaker.speaking) TextButton(onPressed: speaker.stop, child: const Text('Stop')),
              if (s != null && saveOutput != null)
                OutlinedButton(
                  onPressed: () => saveAndTell(context, saveOutput!, 'qvac_speech.wav', speaker.wav!),
                  child: const Text('Save as WAV'),
                ),
            ],
          ),
          if (s != null) Text('${s.seconds?.toStringAsFixed(2)} s of audio at ${s.sampleRate} Hz'),
        ],
      );
    },
  );
}

class SearchPage extends StatefulWidget {
  const SearchPage({super.key, required this.connection});
  final QvacConnection connection;
  @override
  State<SearchPage> createState() => _SearchPageState();
}

class _SearchPageState extends State<SearchPage> {
  late final search = QvacSearchController(widget.connection);
  final docs = TextEditingController(
    text:
        'Saturn moon Titan has lakes and rain made of liquid methane.\n'
        'Solar panels convert sunlight into electricity.\n'
        'Honeybees tell each other where flowers are with a waggle dance.\n'
        'The Pacific is the largest and deepest ocean on Earth.',
  );
  final query = TextEditingController(text: 'Which moon has methane lakes?');

  @override
  void dispose() {
    search.dispose();
    for (final c in [docs, query]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: search,
    builder: (context, _) => ListView(
      padding: const EdgeInsets.all(16),
      children: [
        QvacModelLoader(
          controller: search,
          initialSource: widget.connection.onDevice ? 'EMBEDDINGGEMMA_300M_Q4_0' : 'embeddings',
        ),
        const SizedBox(height: 12),
        TextField(
          controller: docs,
          minLines: 3,
          maxLines: 8,
          decoration: const InputDecoration(labelText: 'Documents, one per line'),
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: search.ready
              ? () {
                  final lines = docs.text.split('\n').where((l) => l.trim().isNotEmpty).toList();
                  search.clearDocuments();
                  search.addDocuments({for (var i = 0; i < lines.length; i++) '${i + 1}': lines[i].trim()});
                }
              : null,
          child: Text('Index ${search.documents.length} documents'.replaceFirst('Index 0', 'Index the')),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: query,
          decoration: const InputDecoration(labelText: 'Ask', isDense: true),
          onSubmitted: (q) => search.search(q),
        ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: search.ready && search.documents.isNotEmpty ? () => search.search(query.text) : null,
          child: const Text('Search'),
        ),
        for (final hit in search.results)
          ListTile(dense: true, leading: Text(hit.score.toStringAsFixed(3)), title: Text(hit.text)),
      ],
    ),
  );
}

class TranslatePage extends ControllerPage<QvacTranslateController> {
  const TranslatePage({super.key, required super.connection});
  @override
  QvacTranslateController create(QvacConnection c) => QvacTranslateController(c, from: 'en', to: 'es');
  @override
  Widget view(BuildContext context, QvacTranslateController c) => QvacTranslateView(controller: c);
}

class MusicPage extends ControllerPage<QvacMusicController> {
  const MusicPage({super.key, required super.connection});
  @override
  QvacMusicController create(QvacConnection c) => QvacMusicController(c);
  @override
  Widget view(BuildContext context, QvacMusicController c) =>
      QvacMusicView(controller: c, pickAudio: filePicker(context, const ['wav']), onSave: saveOutput);
}

class ImagePage extends ControllerPage<QvacImageController> {
  const ImagePage({super.key, required super.connection});
  @override
  QvacImageController create(QvacConnection c) => QvacImageController(c);
  @override
  Widget view(BuildContext context, QvacImageController c) => QvacImageView(controller: c, onSave: saveOutput);
}

class UpscalePage extends ControllerPage<QvacUpscaleController> {
  const UpscalePage({super.key, required super.connection});
  @override
  QvacUpscaleController create(QvacConnection c) => QvacUpscaleController(c);
  @override
  Widget view(BuildContext context, QvacUpscaleController c) => QvacUpscaleView(
    controller: c,
    pickImage: filePicker(context, QvacFilePicker.imageExtensions),
    onSave: saveOutput,
  );
}

class OcrPage extends ControllerPage<QvacOcrController> {
  const OcrPage({super.key, required super.connection});
  @override
  QvacOcrController create(QvacConnection c) => QvacOcrController(c);
  @override
  Widget view(BuildContext context, QvacOcrController c) =>
      QvacOcrView(controller: c, pickImage: filePicker(context, QvacFilePicker.imageExtensions));
}

class ClassifyPage extends ControllerPage<QvacClassifyController> {
  const ClassifyPage({super.key, required super.connection});
  @override
  QvacClassifyController create(QvacConnection c) => QvacClassifyController(c);
  @override
  Widget view(BuildContext context, QvacClassifyController c) =>
      QvacClassifyView(controller: c, pickImage: filePicker(context, QvacFilePicker.imageExtensions));
}

class VideoPage extends ControllerPage<QvacVideoController> {
  const VideoPage({super.key, required super.connection});
  @override
  QvacVideoController create(QvacConnection c) => QvacVideoController(c);
  @override
  Widget view(BuildContext context, QvacVideoController c) => QvacVideoView(controller: c, onSave: saveOutput);
}

class WorldPage extends ControllerPage<QvacWorldController> {
  const WorldPage({super.key, required super.connection});
  @override
  QvacWorldController create(QvacConnection c) => QvacWorldController(c);
  @override
  Widget view(BuildContext context, QvacWorldController c) =>
      QvacWorldView(controller: c, pickImage: filePicker(context, QvacFilePicker.imageExtensions));
}

class ModelsPage extends ControllerPage<QvacModelsController> {
  const ModelsPage({super.key, required super.connection});
  @override
  QvacModelsController create(QvacConnection c) => QvacModelsController(c);
  @override
  Widget view(BuildContext context, QvacModelsController c) => QvacModelCatalogView(controller: c);
}

class StatusPage extends ControllerPage<QvacRuntimeController> {
  const StatusPage({super.key, required super.connection});

  /// The worker pauses while the app is hidden.
  @override
  QvacRuntimeController create(QvacConnection c) => QvacRuntimeController(c, pauseInBackground: true);
  @override
  Widget view(BuildContext context, QvacRuntimeController c) => QvacRuntimeView(controller: c);
}

/// What QvacSupport says about this device.
class DevicePage extends StatelessWidget {
  const DevicePage({super.key});

  @override
  Widget build(BuildContext context) {
    final support = onDeviceSupport;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        ListTile(title: const Text('This device'), subtitle: Text('${support.device ?? currentDevice}')),
        ListTile(
          title: Text(switch (support.level) {
            QvacSupportLevel.measured => 'Runs QVAC on this device (measured)',
            QvacSupportLevel.documented => 'Runs QVAC on this device (QVAC docs)',
            QvacSupportLevel.untested => 'Untested here: QVAC does not start unless the app opts in',
            QvacSupportLevel.unsupported => 'QVAC cannot run on this device',
          }),
          subtitle: Text(support.reason),
        ),
        ListTile(
          title: const Text('Opening files'),
          subtitle: Text(
            QvacFilePicker.isSupported
                ? 'The system picker opens a model from any folder, and the app reopens it on the next launch.'
                : 'Enter a file\'s path: the system picker is used on macOS and iOS.',
          ),
        ),
      ],
    );
  }
}
