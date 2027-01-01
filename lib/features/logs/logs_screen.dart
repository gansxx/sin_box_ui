import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/l10n/app_strings.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/formatters.dart';
import '../config/services/singbox_config_generator.dart';
import '../core/services/clash_api_client.dart';
import '../core/services/core_engine.dart';
import '../diagnostics/diagnostics_dialog.dart';
import '../state/app_providers.dart';
import 'services/log_file_service.dart';

class LogsScreen extends ConsumerStatefulWidget {
  const LogsScreen({super.key});

  @override
  ConsumerState<LogsScreen> createState() => _LogsScreenState();
}

class _LogsScreenState extends ConsumerState<LogsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();

  String _levelFilter = 'all';
  bool _paused = false;
  List<CoreLogEntry>? _pausedSnapshot;
  Timer? _connPollTimer;
  List<ActiveConnection> _connections = const [];

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 3, vsync: this);
    _tabController.addListener(() {
      if (_tabController.index == 1) {
        _startConnPolling();
      } else {
        _stopConnPolling();
      }
    });
  }

  void _startConnPolling() {
    _stopConnPolling();
    unawaited(_fetchConnections());
    _connPollTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => unawaited(_fetchConnections()),
    );
  }

  void _stopConnPolling() {
    _connPollTimer?.cancel();
    _connPollTimer = null;
  }

  Future<void> _fetchConnections() async {
    final conn = ref.read(connectionProvider);
    if (!conn.isConnected) {
      if (mounted) setState(() => _connections = const []);
      return;
    }
    try {
      final settings = ref.read(settingsProvider);
      final snap =
          await ClashApiClient(port: settings.clashApiPort).getConnections();
      if (mounted) setState(() => _connections = snap.connections);
    } catch (_) {}
  }

  @override
  void dispose() {
    _stopConnPolling();
    _tabController.dispose();
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Color _levelColor(String level) {
    return switch (level) {
      'error' => AppTheme.accentRed,
      'warn' => AppTheme.accentAmber,
      'debug' => Colors.blueGrey,
      _ => AppTheme.primaryEmerald,
    };
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);
    final s = AppStrings.of(settings.locale);
    final logs = ref.watch(logsProvider);
    final displayLogs = (_paused && _pausedSnapshot != null)
        ? _pausedSnapshot!
        : logs;
    final profilesState = ref.watch(profilesProvider);
    final profile = profilesState.activeProfile;
    final cs = Theme.of(context).colorScheme;
    final fmt = DateFormat('HH:mm:ss');

    final query = _searchCtrl.text.trim().toLowerCase();
    final filteredLogs = displayLogs.where((entry) {
      if (_levelFilter != 'all' && entry.level != _levelFilter) return false;
      if (query.isNotEmpty && !entry.message.toLowerCase().contains(query)) {
        return false;
      }
      return true;
    }).toList();

    final configText = profile != null
        ? SingBoxConfigGenerator.generateJson(
            profile: profile,
            allProfiles: profilesState.profiles,
            settings: settings,
            isAndroid: Platform.isAndroid,
          )
        : '// ${s.noProfileSelected}';

    return Scaffold(
      appBar: AppBar(
        title: Text(s.logsTitle),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton.tonalIcon(
              onPressed: () => showDiagnosticsDialog(context, ref),
              icon: const Icon(Icons.troubleshoot_rounded, size: 16),
              label: Text(s.isZh ? '诊断工具' : 'Diagnostics'),
            ),
          ),
        ],
        bottom: TabBar(
          controller: _tabController,
          tabs: [
            Tab(text: s.tabLogs),
            Tab(text: s.tabConnections),
            Tab(text: s.tabConfig),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [
          // 1. Live Logs
          Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 220,
                      height: 38,
                      child: TextField(
                        controller: _searchCtrl,
                        onChanged: (_) => setState(() {}),
                        decoration: InputDecoration(
                          hintText: s.searchHint,
                          prefixIcon: const Icon(Icons.search_rounded, size: 18),
                          contentPadding: const EdgeInsets.symmetric(vertical: 0),
                        ),
                      ),
                    ),
                    for (final lvl in ['all', 'info', 'warn', 'error', 'debug'])
                      FilterChip(
                        label: Text(lvl.toUpperCase(), style: const TextStyle(fontSize: 11)),
                        selected: _levelFilter == lvl,
                        onSelected: (_) => setState(() => _levelFilter = lvl),
                        visualDensity: VisualDensity.compact,
                      ),
                    IconButton(
                      tooltip: _paused ? s.resume : s.pause,
                      icon: Icon(_paused ? Icons.play_arrow_rounded : Icons.pause_rounded),
                      onPressed: () => setState(() {
                        if (_paused) {
                          _paused = false;
                          _pausedSnapshot = null;
                        } else {
                          _paused = true;
                          _pausedSnapshot = List<CoreLogEntry>.from(logs);
                        }
                      }),
                    ),
                    IconButton(
                      tooltip: s.refreshLogs,
                      icon: const Icon(Icons.refresh_rounded, size: 19),
                      onPressed: () async {
                        setState(() {
                          _paused = false;
                          _pausedSnapshot = null;
                        });
                        await ref.read(logsProvider.notifier).refresh();
                        if (!context.mounted) return;
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (_scrollCtrl.hasClients) {
                            _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
                          }
                        });
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            duration: const Duration(seconds: 1),
                            content: Text(s.logsRefreshed),
                          ),
                        );
                      },
                    ),
                    IconButton(
                      tooltip: s.exportLogs,
                      icon: const Icon(Icons.save_alt_rounded, size: 18),
                      onPressed: () async {
                        if (filteredLogs.isEmpty) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(s.noLogsToSave)),
                          );
                          return;
                        }
                        try {
                          final savedFile =
                              await LogFileService.exportEntries(filteredLogs);
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text('${s.logsSavedTo}: ${savedFile.path}'),
                              action: SnackBarAction(
                                label: s.copyPath,
                                onPressed: () {
                                  Clipboard.setData(
                                    ClipboardData(text: savedFile.path),
                                  );
                                },
                              ),
                            ),
                          );
                        } catch (e) {
                          if (!context.mounted) return;
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Save failed: $e')),
                          );
                        }
                      },
                    ),
                    FilterChip(
                      label: Text(
                        s.autoSaveChip,
                        style: const TextStyle(fontSize: 11),
                      ),
                      selected: settings.saveLogsToFile,
                      onSelected: (selected) {
                        ref.read(settingsProvider.notifier).update(
                              settings.copyWith(saveLogsToFile: selected),
                            );
                      },
                      visualDensity: VisualDensity.compact,
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '${filteredLogs.length}/${settings.maxLogEntries}',
                        style: TextStyle(
                          fontFamily: AppTheme.monoFont,
                          fontSize: 11,
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: s.copy,
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      onPressed: () {
                        final text = filteredLogs
                            .map((e) => '[${fmt.format(e.timestamp)}] [${e.level}] ${e.message}')
                            .join('\n');
                        Clipboard.setData(ClipboardData(text: text));
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text(s.copied)));
                      },
                    ),
                    IconButton(
                      tooltip: s.clear,
                      icon: const Icon(Icons.delete_sweep_rounded),
                      onPressed: () => ref.read(logsProvider.notifier).clear(),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: Container(
                  margin: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: cs.surface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: cs.outlineVariant.withValues(alpha: 0.45),
                    ),
                  ),
                  child: SelectionArea(
                    child: ListView.builder(
                      controller: _scrollCtrl,
                      itemCount: filteredLogs.length,
                      itemBuilder: (context, idx) {
                        final e = filteredLogs[idx];
                        final lineText =
                            '[${fmt.format(e.timestamp)}] [${e.level}] ${e.message}';
                        return Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(
                                child: Text.rich(
                                  TextSpan(
                                    style: TextStyle(
                                      fontFamily: AppTheme.monoFont,
                                      fontSize: 12,
                                      color: cs.onSurface,
                                    ),
                                    children: [
                                      TextSpan(
                                        text: '${fmt.format(e.timestamp)} ',
                                        style: TextStyle(
                                          color: cs.onSurfaceVariant,
                                        ),
                                      ),
                                      TextSpan(
                                        text: '[${e.level.toUpperCase()}] ',
                                        style: TextStyle(
                                          color: _levelColor(e.level),
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      TextSpan(text: e.message),
                                    ],
                                  ),
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 24,
                                  minHeight: 20,
                                ),
                                tooltip: s.isZh ? '复制该行' : 'Copy line',
                                icon: Icon(
                                  Icons.copy_rounded,
                                  size: 13,
                                  color: cs.onSurfaceVariant
                                      .withValues(alpha: 0.7),
                                ),
                                onPressed: () {
                                  Clipboard.setData(
                                    ClipboardData(text: lineText),
                                  );
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      duration: const Duration(seconds: 1),
                                      content: Text(s.copied),
                                    ),
                                  );
                                },
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ],
          ),

          // 2. Active Connections
          _connections.isEmpty
              ? Center(
                  child: Text(
                    s.noConnections,
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                )
              : SelectionArea(
                  child: ListView.separated(
                    padding: const EdgeInsets.all(16),
                    itemCount: _connections.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, idx) {
                      final c = _connections[idx];
                      return Card(
                        child: ListTile(
                          title: Row(
                            children: [
                              if (c.process.isNotEmpty) ...[
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: (c.isProxied
                                            ? AppTheme.primaryIndigo
                                            : AppTheme.primaryEmerald)
                                        .withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(5),
                                  ),
                                  child: Text(
                                    c.process,
                                    style: TextStyle(
                                      fontSize: 11,
                                      fontFamily: AppTheme.monoFont,
                                      fontWeight: FontWeight.w700,
                                      color: c.isProxied
                                          ? AppTheme.primaryIndigo
                                          : AppTheme.primaryEmerald,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                              ],
                              Expanded(
                                child: Text(
                                  c.host,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontFamily: AppTheme.monoFont,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          subtitle: Text(
                            '${c.network} · ${c.chains.join(' → ')}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12),
                          ),
                          trailing: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                '↑ ${formatBytes(c.upload)}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontFamily: AppTheme.monoFont,
                                ),
                              ),
                              Text(
                                '↓ ${formatBytes(c.download)}',
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontFamily: AppTheme.monoFont,
                                  color: AppTheme.primaryEmerald,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),

          // 3. Config JSON Preview
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonalIcon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: configText));
                      ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(content: Text(s.copied)));
                    },
                    icon: const Icon(Icons.copy_rounded, size: 16),
                    label: Text(s.copy),
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: cs.surface,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: cs.outlineVariant.withValues(alpha: 0.45),
                      ),
                    ),
                    child: SingleChildScrollView(
                      child: SelectableText(
                        configText,
                        style: const TextStyle(
                          fontFamily: AppTheme.monoFont,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
