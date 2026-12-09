import 'package:flutter/material.dart';
import 'package:qvac_flutter/qvac_flutter.dart';

import 'features.dart';

void main() => runApp(const QvacExampleApp());

class QvacExampleApp extends StatelessWidget {
  const QvacExampleApp({super.key});

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xFF009393));
    return MaterialApp(
      title: 'qvac_flutter',
      theme: ThemeData(colorScheme: scheme, useMaterial3: true),
      darkTheme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF009393), brightness: Brightness.dark),
      ),
      home: const HomePage(),
    );
  }
}

/// One tab per feature. Chat keeps its own on-device/server switch; the
/// voice and search tabs share one connection made by `connectQvac`.
class HomePage extends StatefulWidget {
  const HomePage({super.key, this.connection});

  /// Injected by tests; the app connects when asked.
  final QvacConnection? connection;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  late final holder = ConnectionHolder(widget.connection);
  var tab = 0;

  @override
  void dispose() {
    holder.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final page = switch (tab) {
      0 => const ChatPage(),
      1 => ConnectionGate(
        holder: holder,
        build: (c) => VoiceInPage(connection: c),
      ),
      2 => ConnectionGate(
        holder: holder,
        build: (c) => VoiceOutPage(connection: c),
      ),
      3 => ConnectionGate(
        holder: holder,
        build: (c) => SearchPage(connection: c),
      ),
      _ => const DevicePage(),
    };
    return Scaffold(
      body: SafeArea(child: page),
      bottomNavigationBar: NavigationBar(
        selectedIndex: tab,
        onDestinationSelected: (i) => setState(() => tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.chat_bubble_outline), label: 'Chat'),
          NavigationDestination(icon: Icon(Icons.mic_none), label: 'Voice in'),
          NavigationDestination(icon: Icon(Icons.volume_up_outlined), label: 'Voice out'),
          NavigationDestination(icon: Icon(Icons.manage_search), label: 'Search'),
          NavigationDestination(icon: Icon(Icons.developer_board), label: 'Device'),
        ],
      ),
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
  late Mode mode = onDeviceSupported ? Mode.onDevice : Mode.server;
  final source = TextEditingController();
  final server = TextEditingController(text: 'http://127.0.0.1:11435/v1/');
  final input = TextEditingController();

  /// Demo launch: `--dart-define=QVAC_MODEL=/path/model.gguf` loads that model
  /// at start, and `--dart-define=QVAC_PROMPT=...` then sends a first message.
  static const _demoModel = String.fromEnvironment('QVAC_MODEL');
  static const _demoPrompt = String.fromEnvironment('QVAC_PROMPT');

  @override
  void initState() {
    super.initState();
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
        // On device when QvacSupport allows it; the server URL is the fallback
        // if this device cannot run QVAC or the worker does not start.
        () async => mode == Mode.onDevice
            ? startOnDevice(fallbackServer: Uri.tryParse(server.text.trim()))
            : ServerChatBackend(Uri.parse(server.text.trim())),
      );
      if (chat.backend == null) return;
    }
    await chat.loadModel(model);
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
          title: const Text('qvac_flutter'),
          actions: [
            if (chat.turns.isNotEmpty)
              IconButton(tooltip: 'Clear chat', onPressed: chat.clear, icon: const Icon(Icons.delete_sweep_outlined)),
          ],
        ),
        body: Column(
          children: [
            _setup(theme),
            if (chat.error != null)
              MaterialBanner(
                content: Text(chat.error!, maxLines: 4, overflow: TextOverflow.ellipsis),
                backgroundColor: theme.colorScheme.errorContainer,
                actions: [TextButton(onPressed: () => setState(() => chat.error = null), child: const Text('Dismiss'))],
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
                enabled: onDeviceSupported,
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
          FilledButton.icon(
            onPressed: chat.busy ? null : _connectAndLoad,
            icon: chat.busy
                ? const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.play_arrow),
            label: Text(chat.busy ? 'Loading' : 'Load'),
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
