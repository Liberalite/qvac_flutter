import 'package:flutter/material.dart';
import 'package:qvac/qvac.dart';

import '../models_controller.dart';
import '../runtime_controller.dart';
import 'common.dart';

/// A ready-made status screen for a [QvacRuntimeController]: whether the
/// worker is active or paused (with Pause and Resume), the device as the
/// worker sees it, what it can do, and each loaded model.
class QvacRuntimeView extends StatefulWidget {
  const QvacRuntimeView({super.key, required this.controller, this.refreshOnOpen = true});

  final QvacRuntimeController controller;

  /// Reads the worker as soon as the view is shown.
  final bool refreshOnOpen;

  @override
  State<QvacRuntimeView> createState() => _QvacRuntimeViewState();
}

class _QvacRuntimeViewState extends State<QvacRuntimeView> {
  @override
  void initState() {
    super.initState();
    if (widget.refreshOnOpen) widget.controller.refresh();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      final theme = Theme.of(context);
      final r = c.resources;
      final paused = c.state == LifecycleState.suspended || c.state == LifecycleState.suspending;
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilledButton.tonalIcon(
                onPressed: c.busy ? null : c.refresh,
                icon: const Icon(Icons.refresh),
                label: const Text('Refresh'),
              ),
              if (c.state != null)
                Chip(
                  avatar: Icon(paused ? Icons.pause_circle_outline : Icons.play_circle_outline, size: 18),
                  label: Text(switch (c.state!) {
                    LifecycleState.active => 'Active',
                    LifecycleState.suspending => 'Pausing',
                    LifecycleState.suspended => 'Paused',
                    LifecycleState.resuming => 'Resuming',
                  }),
                ),
              if (c.state != null)
                OutlinedButton(
                  onPressed: c.busy ? null : (paused ? c.resume : c.suspend),
                  child: Text(paused ? 'Resume' : 'Pause'),
                ),
              if (c.busy) const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2)),
            ],
          ),
          QvacErrorText(c.error),
          if (r != null) ...[
            const SizedBox(height: 16),
            Text('This device', style: theme.textTheme.titleMedium),
            _Fact('Processor', _cpu(r)),
            _Fact('Memory', _memory(r)),
            if (r.sample case final s? when s.cpu.isSupported)
              // The contract's sample is a share from 0 to 1.
              _Fact('Processor in use', '${(s.cpu.value! * 100).toStringAsFixed(0)}%'),
            for (final g in r.gpus.value ?? const <GpuInfo>[])
              _Fact(
                'Graphics',
                [
                  g.name.value ?? 'unnamed',
                  if (g.memoryTotalBytes.value case final m?) formatBytes(m),
                  if (g.unifiedMemory.value == true) 'shared memory',
                  for (final MapEntry(:key, :value) in g.drivers.entries)
                    if (value.value == true) key,
                ].join(', '),
              ),
            if (!r.gpus.isSupported) _Fact('Graphics', '${r.gpus}'),
          ],
          if (c.capabilities.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('What the worker can do', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(spacing: 8, runSpacing: 8, children: [for (final cap in c.capabilities) Chip(label: Text(cap.id))]),
          ],
          const SizedBox(height: 16),
          Text('Loaded models', style: theme.textTheme.titleMedium),
          if (c.models.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('None yet. Load one on another screen, then refresh.', style: theme.textTheme.bodySmall),
            ),
          for (final MapEntry(key: id, value: m) in c.models.entries)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.memory),
              title: Text(m.displayName ?? m.name ?? c.connection.loadedModels[id] ?? id),
              subtitle: Text(
                [
                  if (m.modelType.isNotEmpty) m.modelType,
                  if (m.handlers.isNotEmpty) 'answers ${m.handlers.join(', ')}',
                  if (m.loadedAt case final t?) 'loaded ${TimeOfDay.fromDateTime(t).format(context)}',
                ].join(' · '),
              ),
            ),
        ],
      );
    },
  );

  static String _cpu(SystemResources r) {
    final cpu = r.cpu.value;
    if (cpu == null) return '${r.cpu}';
    return [
      cpu.name.value ?? 'unnamed',
      if (cpu.logicalCores.value case final n?) '$n cores',
      if (cpu.performanceCores.value case final p?) '$p performance',
    ].join(', ');
  }

  static String _memory(SystemResources r) {
    final total = r.memoryTotalBytes.value;
    final used = r.sample?.memoryUsedBytes.value;
    if (total == null) return '${r.memoryTotalBytes}';
    return used == null ? formatBytes(total) : '${formatBytes(used)} of ${formatBytes(total)} in use';
  }
}

class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 8),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(width: 140, child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
        Expanded(child: SelectableText(value)),
      ],
    ),
  );
}

/// A ready-made model download screen for a [QvacModelsController]: search
/// the QVAC registry, open a model to see whether it is downloaded and
/// whether it fits, then download or load it with progress.
class QvacModelCatalogView extends StatefulWidget {
  const QvacModelCatalogView({super.key, required this.controller, this.onLoaded, this.initialQuery = ''});

  final QvacModelsController controller;

  /// Called with each model loaded here and its id in the worker.
  final void Function(QvacModel model, String modelId)? onLoaded;
  final String initialQuery;

  @override
  State<QvacModelCatalogView> createState() => _QvacModelCatalogViewState();
}

class _QvacModelCatalogViewState extends State<QvacModelCatalogView> {
  late final search = TextEditingController(text: widget.initialQuery);
  String? open;

  @override
  void initState() {
    super.initState();
    if (widget.initialQuery.isNotEmpty) widget.controller.query = widget.initialQuery;
  }

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.controller,
    builder: (context, _) {
      final c = widget.controller;
      final models = c.catalog;
      return Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: TextField(
              controller: search,
              decoration: InputDecoration(
                prefixIcon: const Icon(Icons.search),
                hintText: 'Search ${models.length} models: name, engine or quantization',
                isDense: true,
              ),
              onChanged: (q) => c.query = q,
            ),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: models.length,
              itemBuilder: (context, i) {
                final m = models[i];
                final s = c.status(m);
                final expanded = open == m.name;
                return Column(
                  children: [
                    ListTile(
                      title: Text(m.name),
                      subtitle: Text('${formatBytes(m.expectedSize)} · ${m.engine}'),
                      trailing: s.busy
                          ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                          : Icon(
                              s.loaded
                                  ? Icons.memory
                                  : s.cached
                                  ? Icons.download_done
                                  : expanded
                                  ? Icons.expand_less
                                  : Icons.expand_more,
                            ),
                      onTap: () {
                        setState(() => open = expanded ? null : m.name);
                        if (!expanded && s.info == null) c.inspect(m);
                      },
                    ),
                    if (expanded) _details(context, c, s),
                  ],
                );
              },
            ),
          ),
        ],
      );
    },
  );

  Widget _details(BuildContext context, QvacModelsController c, QvacModelStatus s) {
    final theme = Theme.of(context);
    final info = s.info;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (info != null)
            Text(
              [
                if (info.isLoaded || s.modelId != null)
                  'Loaded'
                else if (info.isCached)
                  'Downloaded'
                else
                  'Not downloaded',
                if (info.actualSize case final size?) formatBytes(size),
              ].join(' · '),
              style: theme.textTheme.bodyMedium,
            ),
          if (s.fit != null) Text(s.fit!.reason, style: theme.textTheme.bodySmall),
          if (s.progress case final p?) ...[
            const SizedBox(height: 8),
            LinearProgressIndicator(value: p / 100),
            Text('${p.toStringAsFixed(0)}% of ${formatBytes(s.model.expectedSize)}', style: theme.textTheme.bodySmall),
          ],
          QvacErrorText(s.error),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              if (!s.cached)
                OutlinedButton.icon(
                  onPressed: s.busy || !s.fits ? null : () => c.download(s.model),
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('Download'),
                ),
              if (!s.loaded)
                FilledButton.icon(
                  onPressed: s.busy || !s.fits
                      ? null
                      : () async {
                          final id = await c.load(s.model);
                          if (id != null) widget.onLoaded?.call(s.model, id);
                        },
                  icon: const Icon(Icons.play_arrow),
                  label: Text(s.cached ? 'Load' : 'Download and load'),
                )
              else if (s.modelId != null)
                OutlinedButton(onPressed: s.busy ? null : () => c.unload(s.model), child: const Text('Unload')),
            ],
          ),
        ],
      ),
    );
  }
}
