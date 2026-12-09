import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:qvac_flutter/qvac_flutter.dart';

import 'files_stub.dart' if (dart.library.io) 'files_io.dart';

/// Holds the one QVAC connection the voice and search pages share.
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
            Expanded(child: widget.build(c)),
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

/// The model row every feature page starts with.
class ModelRow extends StatelessWidget {
  const ModelRow({super.key, required this.controller, required this.field, required this.onLoad});
  final QvacFeatureController controller;
  final TextEditingController field;
  final VoidCallback onLoad;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final label = c.connection.onDevice ? 'Model: a QvacModels name or a file' : 'Model alias on the server';
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: field,
            decoration: InputDecoration(labelText: label, isDense: true),
          ),
        ),
        const SizedBox(width: 12),
        FilledButton(
          onPressed: c.busy ? null : onLoad,
          child: Text(c.busy ? (c.progress == null ? 'Loading' : '${c.progress!.toStringAsFixed(0)}%') : 'Load'),
        ),
      ],
    );
  }
}

Widget _status(BuildContext context, QvacFeatureController c) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    if (c.modelSource != null) Text('Loaded: ${c.modelSource}', style: Theme.of(context).textTheme.bodySmall),
    if (c.error != null) Text(c.error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
  ],
);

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

class VoiceInPage extends StatefulWidget {
  const VoiceInPage({super.key, required this.connection});
  final QvacConnection connection;
  @override
  State<VoiceInPage> createState() => _VoiceInPageState();
}

class _VoiceInPageState extends State<VoiceInPage> {
  late final voice = QvacVoiceInController(widget.connection);
  late final model = TextEditingController(text: widget.connection.onDevice ? 'WHISPER_TINY' : 'whisper');
  final file = TextEditingController();

  @override
  void dispose() {
    voice.dispose();
    model.dispose();
    file.dispose();
    super.dispose();
  }

  /// Plays a 16 kHz mono 16-bit WAV into the live path in 100 ms pieces, as
  /// a microphone would, with half a second of silence to close the sentence.
  Future<void> _streamFile() async {
    final pcm = wavData(await readFileBytes(file.text.trim()));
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
    builder: (context, _) => ListView(
      padding: const EdgeInsets.all(16),
      children: [
        ModelRow(controller: voice, field: model, onLoad: () => voice.loadModel(model.text.trim())),
        _status(context, voice),
        const SizedBox(height: 12),
        TextField(
          controller: file,
          enabled: filesAvailable,
          decoration: const InputDecoration(labelText: 'A 16 kHz mono 16-bit WAV file', isDense: true),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton(
              onPressed: voice.ready && filesAvailable
                  ? () async => voice.transcribeRecording(await readFileBytes(file.text.trim()))
                  : null,
              child: const Text('Transcribe the file'),
            ),
            OutlinedButton(
              onPressed: voice.ready && !voice.listening && filesAvailable ? _streamFile : null,
              child: const Text('Play it live, as a microphone'),
            ),
            if (voice.listening) FilledButton.tonal(onPressed: voice.stop, child: const Text('Stop')),
            TextButton(onPressed: voice.clear, child: const Text('Clear')),
          ],
        ),
        const SizedBox(height: 16),
        SelectableText(voice.transcript.isEmpty ? 'The transcript appears here.' : voice.transcript.trim()),
      ],
    ),
  );
}

class VoiceOutPage extends StatefulWidget {
  const VoiceOutPage({super.key, required this.connection});
  final QvacConnection connection;
  @override
  State<VoiceOutPage> createState() => _VoiceOutPageState();
}

class _VoiceOutPageState extends State<VoiceOutPage> {
  late final speaker = QvacVoiceOutController(widget.connection, voice: widget.connection.onDevice ? 'F1' : null);
  late final model = TextEditingController(
    text: widget.connection.onDevice ? 'TTS_MULTILINGUAL_SUPERTONIC3_Q4_0' : 'tts',
  );
  final text = TextEditingController(text: 'Hello! This voice was made on this device by QVAC.');
  String? saved;

  @override
  void dispose() {
    speaker.dispose();
    model.dispose();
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
          ModelRow(
            controller: speaker,
            field: model,
            onLoad: () => speaker.loadModel(
              model.text.trim(),
              modelConfig: widget.connection.onDevice ? {'ttsEngine': 'supertonic', 'language': 'en'} : null,
            ),
          ),
          _status(context, speaker),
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
              if (s != null && filesAvailable)
                OutlinedButton(
                  onPressed: () async {
                    final path = await saveTempFile('qvac_speech.wav', speaker.wav!);
                    setState(() => saved = path);
                  },
                  child: const Text('Save as WAV'),
                ),
            ],
          ),
          if (s != null) Text('${s.seconds?.toStringAsFixed(2)} s of audio at ${s.sampleRate} Hz'),
          if (saved != null) SelectableText('Saved to $saved'),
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
  late final model = TextEditingController(
    text: widget.connection.onDevice ? 'EMBEDDINGGEMMA_300M_Q4_0' : 'embeddings',
  );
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
    for (final c in [model, docs, query]) {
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
        ModelRow(controller: search, field: model, onLoad: () => search.loadModel(model.text.trim())),
        _status(context, search),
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
      ],
    );
  }
}
