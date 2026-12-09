import 'package:flutter/material.dart';
import 'package:qvac_sdk/qvac_sdk.dart';

import 'features.dart';
import 'files_stub.dart' if (dart.library.io) 'files_io.dart';

void main() => runApp(const QvacExampleApp());

class QvacExampleApp extends StatelessWidget {
  const QvacExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF009393));
    return MaterialApp(
      title: 'qvac_sdk',
      theme: ThemeData(colorScheme: scheme, useMaterial3: true),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF009393), brightness: Brightness.dark),
      ),
      home: const HomePage(),
    );
  }
}

/// One screen in the side menu.
class Destination {
  const Destination(this.label, this.icon, this.build, {this.group});
  final String label;
  final IconData icon;

  /// The section heading above this item, on the first item of a section.
  final String? group;
  final Widget Function(ConnectionHolder holder) build;
}

/// Every feature has a screen. Chat keeps its own on-device/server switch;
/// the others share one connection: on this device (`connectQvac`), or a
/// server the user picks (`connectQvacServer`), for the features a server
/// offers.
final destinations = <Destination>[
  Destination('Chat', Icons.chat_bubble_outline, (_) => const ChatPage(), group: 'Text'),
  Destination('Translate', Icons.translate, (h) => gated(h, (c) => TranslatePage(connection: c))),
  Destination('Search', Icons.manage_search, (h) => gated(h, (c) => SearchPage(connection: c))),
  Destination('Voice in', Icons.mic_none, (h) => gated(h, (c) => VoiceInPage(connection: c)), group: 'Voice'),
  Destination('Voice out', Icons.volume_up_outlined, (h) => gated(h, (c) => VoiceOutPage(connection: c))),
  Destination('Music', Icons.music_note_outlined, (h) => gated(h, (c) => MusicPage(connection: c))),
  Destination('Images', Icons.auto_awesome_outlined, (h) => gated(h, (c) => ImagePage(connection: c)), group: 'Vision'),
  Destination('Upscale', Icons.zoom_out_map, (h) => gated(h, (c) => UpscalePage(connection: c))),
  Destination('Read text', Icons.document_scanner_outlined, (h) => gated(h, (c) => OcrPage(connection: c))),
  Destination('Classify', Icons.category_outlined, (h) => gated(h, (c) => ClassifyPage(connection: c))),
  Destination('Video', Icons.movie_outlined, (h) => gated(h, (c) => VideoPage(connection: c))),
  Destination('World', Icons.public, (h) => gated(h, (c) => WorldPage(connection: c))),
  Destination('Models', Icons.download_outlined, (h) => gated(h, (c) => ModelsPage(connection: c)), group: 'Runtime'),
  Destination('Status', Icons.monitor_heart_outlined, (h) => gated(h, (c) => StatusPage(connection: c))),
  Destination('Device', Icons.developer_board, (_) => const DevicePage()),
];

Widget gated(ConnectionHolder holder, Widget Function(QvacConnection c) build) =>
    ConnectionGate(holder: holder, build: build);

class HomePage extends StatefulWidget {
  const HomePage({super.key, this.connection});

  /// Injected by tests; the app connects when asked.
  final QvacConnection? connection;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final holder = ConnectionHolder(widget.connection);
  var selected = 0;

  /// Screens stay alive once opened, so a loaded model stays loaded.
  final opened = <int>{0};

  @override
  void dispose() {
    holder.dispose();
    super.dispose();
  }

  void _select(int i) => setState(() {
    selected = i;
    opened.add(i);
  });

  Widget _menu(BuildContext context, {required bool modal}) => NavigationDrawer(
    selectedIndex: selected,
    onDestinationSelected: (i) {
      _select(i);
      if (modal) Navigator.of(context).pop();
    },
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(28, 20, 16, 8),
        child: Text('qvac_sdk', style: Theme.of(context).textTheme.titleLarge),
      ),
      for (final d in destinations) ...[
        if (d.group != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(28, 12, 16, 4),
            child: Text(d.group!, style: Theme.of(context).textTheme.labelMedium),
          ),
        NavigationDrawerDestination(icon: Icon(d.icon), label: Text(d.label)),
      ],
    ],
  );

  @override
  Widget build(BuildContext context) {
    final body = IndexedStack(
      index: selected,
      children: [
        for (var i = 0; i < destinations.length; i++)
          opened.contains(i) ? destinations[i].build(holder) : const SizedBox.shrink(),
      ],
    );
    final wide = MediaQuery.sizeOf(context).width >= 720;
    if (wide) {
      return Scaffold(
        body: Row(
          children: [
            SizedBox(width: 240, child: _menu(context, modal: false)),
            const VerticalDivider(width: 1),
            Expanded(child: SafeArea(child: body)),
          ],
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: Text(destinations[selected].label)),
      drawer: Builder(builder: (context) => _menu(context, modal: true)),
      body: SafeArea(child: body),
    );
  }
}

enum Mode { onDevice, server }

class ChatPage extends StatefulWidget {
  const ChatPage({super.key, this.controller});

  /// Injected by tests; the app makes its own.
  final QvacChatController? controller;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  late final QvacChatController chat = widget.controller ?? QvacChatController();
  // On this device by default; the server is only ever the user's own pick.
  var mode = Mode.onDevice;
  final source = TextEditingController();
  final server = TextEditingController(text: 'http://127.0.0.1:11435/v1/');
  final input = TextEditingController();

  /// The model file picked on an earlier launch, reopened from its bookmark.
  String? lastModel;
  String? lastBookmark;
  String? fileError;

  /// Demo launch: `--dart-define=QVAC_MODEL=/path/model.gguf` loads that model
  /// at start, and `--dart-define=QVAC_PROMPT=...` then sends a first message.
  static const _demoModel = String.fromEnvironment('QVAC_MODEL');
  static const _demoPrompt = String.fromEnvironment('QVAC_PROMPT');

  @override
  void initState() {
    super.initState();
    if (QvacFilePicker.isSupported && widget.controller == null) {
      readSetting('model_bookmark')
          .then((mark) {
            if (mark != null && mounted) setState(() => lastBookmark = mark);
            return readSetting('model_name');
          })
          .then((name) {
            if (name != null && mounted) setState(() => lastModel = name);
          });
    }
    if (_demoModel.isEmpty || widget.controller != null) return;
    source.text = _demoModel;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      await _connectAndLoad();
      if (_demoPrompt.isNotEmpty && chat.ready) {
        input.text = _demoPrompt;
        _send();
      }
    });
  }

  @override
  void dispose() {
    if (widget.controller == null) chat.dispose();
    for (final c in [source, server, input]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _connectAndLoad() async {
    final model = source.text.trim();
    if (model.isEmpty) return;
    if (chat.backend == null || chat.backend!.onDevice != (mode == Mode.onDevice)) {
      await chat.connect(
        // On this device, or an error saying why QVAC cannot run here; the
        // server only when the user picked it.
        () async => mode == Mode.onDevice ? startOnDevice() : ServerChatBackend(Uri.parse(server.text.trim())),
      );
      if (chat.backend == null) return;
    }
    await chat.loadModel(model);
  }

  /// The system's picker (macOS, iOS): the model can sit anywhere, even in a
  /// sandboxed app. Its bookmark opens it again on the next launch.
  Future<void> _choose() async {
    setState(() => fileError = null);
    try {
      final file = await QvacFilePicker.pick(extensions: QvacFilePicker.modelExtensions, title: 'Choose a model file');
      if (file == null) return;
      await _remember(file);
    } on Object catch (e) {
      setState(() => fileError = plainError(e));
    }
  }

  Future<void> _reopen() async {
    setState(() => fileError = null);
    try {
      await _remember(await QvacFilePicker.reopen(lastBookmark!));
      await _connectAndLoad();
    } on Object catch (e) {
      setState(() => fileError = plainError(e));
    }
  }

  Future<void> _remember(QvacPickedFile file) async {
    setState(() {
      source.text = file.path;
      lastModel = file.name;
      lastBookmark = file.bookmark;
    });
    if (file.bookmark != null) {
      await writeSetting('model_bookmark', file.bookmark!);
      await writeSetting('model_name', file.name);
    }
  }

  void _send() {
    final text = input.text;
    input.clear();
    chat.send(text);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: chat,
      builder: (context, _) => Scaffold(
        appBar: AppBar(
          title: const Text('Chat'),
          actions: [
            if (chat.turns.isNotEmpty)
              IconButton(tooltip: 'Clear chat', onPressed: chat.clear, icon: const Icon(Icons.delete_sweep_outlined)),
          ],
        ),
        body: Column(
          children: [
            _setup(theme),
            if ((chat.error ?? fileError) != null)
              MaterialBanner(
                content: Text((chat.error ?? fileError)!, maxLines: 4, overflow: TextOverflow.ellipsis),
                backgroundColor: theme.colorScheme.errorContainer,
                actions: [
                  TextButton(
                    onPressed: () => setState(() {
                      chat.error = null;
                      fileError = null;
                    }),
                    child: const Text('Dismiss'),
                  ),
                ],
              ),
            Expanded(child: _messages(theme)),
            _statsBar(theme),
            _composer(),
          ],
        ),
      ),
    );
  }

  Widget _setup(ThemeData theme) {
    final onDevice = mode == Mode.onDevice;
    final picker = onDevice && QvacFilePicker.isSupported;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Wrap(
        spacing: 12,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SegmentedButton<Mode>(
            segments: [
              ButtonSegment(
                value: Mode.onDevice,
                label: const Text('On this device'),
                icon: const Icon(Icons.memory),
                tooltip: onDeviceStatus,
              ),
              const ButtonSegment(value: Mode.server, label: Text('QVAC server'), icon: Icon(Icons.dns_outlined)),
            ],
            selected: {mode},
            onSelectionChanged: (s) => setState(() => mode = s.first),
          ),
          if (!onDevice)
            SizedBox(
              width: 260,
              child: TextField(
                controller: server,
                decoration: const InputDecoration(labelText: 'Server URL', isDense: true),
              ),
            ),
          SizedBox(
            width: 380,
            child: TextField(
              controller: source,
              decoration: InputDecoration(
                labelText: onDevice ? 'Model file (.gguf)' : 'Model alias',
                hintText: onDevice ? '/path/to/model.gguf' : 'my-llm',
                isDense: true,
              ),
              onSubmitted: (_) => _connectAndLoad(),
            ),
          ),
          if (picker)
            OutlinedButton.icon(
              onPressed: chat.busy ? null : _choose,
              icon: const Icon(Icons.folder_open_outlined),
              label: const Text('Choose a file'),
            ),
          FilledButton.icon(
            onPressed: chat.busy ? null : _connectAndLoad,
            icon: chat.busy
                ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.play_arrow),
            label: Text(chat.busy ? 'Loading' : 'Load'),
          ),
          if (picker && lastBookmark != null && chat.modelSource == null)
            TextButton.icon(
              onPressed: chat.busy ? null : _reopen,
              icon: const Icon(Icons.history),
              label: Text('Open ${lastModel ?? 'the last model'} again'),
            ),
          if (chat.modelSource != null) Text('${chat.backend?.description}', style: theme.textTheme.bodySmall),
        ],
      ),
    );
  }

  Widget _messages(ThemeData theme) {
    if (chat.turns.isEmpty) {
      return Center(
        child: Text(
          chat.modelSource == null
              ? 'Load a model to start.'
              : 'Ask anything. Nothing leaves this machine in on-device mode.',
          style: theme.textTheme.bodyLarge,
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: chat.turns.length,
      itemBuilder: (context, i) {
        final turn = chat.turns[i];
        final mine = turn.role == 'user';
        return Align(
          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 640),
            margin: const EdgeInsets.symmetric(vertical: 4),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: mine ? theme.colorScheme.primaryContainer : theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(14),
            ),
            child: SelectableText(turn.text.isEmpty && chat.generating ? '…' : turn.text),
          ),
        );
      },
    );
  }

  Widget _statsBar(ThemeData theme) {
    final s = chat.lastStats;
    if (s == null) return const SizedBox.shrink();
    String n(double? v, String unit) => v == null ? '–' : '${v.toStringAsFixed(v >= 100 ? 0 : 1)} $unit';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Text(
        '${s.tokens ?? '–'} tokens · ${n(s.tokensPerSecond, 'tok/s')} · first token ${n(s.firstTokenMs, 'ms')} · measured by ${s.measuredBy}',
        style: theme.textTheme.bodySmall,
      ),
    );
  }

  Widget _composer() {
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: input,
                enabled: chat.ready,
                decoration: const InputDecoration(hintText: 'Message', border: OutlineInputBorder()),
                onSubmitted: (_) => _send(),
              ),
            ),
            const SizedBox(width: 8),
            chat.generating
                ? IconButton.filledTonal(tooltip: 'Stop', onPressed: chat.stop, icon: const Icon(Icons.stop))
                : IconButton.filled(
                    tooltip: 'Send',
                    onPressed: chat.ready ? _send : null,
                    icon: const Icon(Icons.send),
                  ),
          ],
        ),
      ),
    );
  }
}
