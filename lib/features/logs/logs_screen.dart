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
import '../connections/services/domain_inspector_service.dart';
import '../connections/widgets/domain_detail_sheet.dart';
import '../core/services/clash_api_client.dart';
import '../core/services/core_engine.dart';
import '../diagnostics/diagnostics_dialog.dart';
import '../routing/models/route_rule.dart';
import '../state/app_providers.dart';
import 'services/log_file_service.dart';

class LogsScreen extends ConsumerStatefulWidget {
  const LogsScreen({super.key});

  @override
  ConsumerState<LogsScreen> createState() => _LogsScreenState();
}

enum _ConnectionFilter { all, proxy, direct, other }

enum _ConnectionSort { downloadDesc, uploadDesc, newest }

class _AggregatedDomainGroup {
  _AggregatedDomainGroup({
    required this.key,
    required this.sampleConnection,
    this.rootDomain,
  });

  final String key;
  final String? rootDomain;
  final ActiveConnection sampleConnection;
  int count = 0;
  int proxyCount = 0;
  int directCount = 0;
  int otherCount = 0;
  int upload = 0;
  int download = 0;
  DateTime? latestStart;
  final Set<String> hosts = {};
  final Set<String> processes = {};
}

class _LogsScreenState extends ConsumerState<LogsScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _searchCtrl = TextEditingController();
  final TextEditingController _connSearchCtrl = TextEditingController();
  final ScrollController _scrollCtrl = ScrollController();

  String _levelFilter = 'all';
  _ConnectionFilter _connFilter = _ConnectionFilter.all;
  _ConnectionSort _connSort = _ConnectionSort.downloadDesc;
  bool _connPaused = false;
  List<ActiveConnection>? _connPausedSnapshot;
  bool _connGrouped = false;
  bool _checkingIcpBatch = false;
  bool _autoIcpBusy = false;
  final Set<String> _autoIcpAttempted = {};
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
    if (_connPaused) return;
    final conn = ref.read(connectionProvider);
    if (!conn.isConnected) {
      if (mounted) setState(() => _connections = const []);
      return;
    }
    try {
      final settings = ref.read(settingsProvider);
      final snap =
          await ClashApiClient(port: settings.clashApiPort).getConnections();
      if (!mounted) return;
      setState(() => _connections = snap.connections);
      unawaited(_passiveCheckProxiedIcp(snap.connections));
    } catch (_) {}
  }

  Future<void> _passiveCheckProxiedIcp(List<ActiveConnection> conns) async {
    if (_autoIcpBusy || !mounted) return;
    final inspector = ref.read(domainInspectorProvider);
    final toCheck = <String>[];
    final seen = <String>{};
    for (final c in conns) {
      if (!c.isProxied || !c.isDomainHost) continue;
      final root = DomainInspectorService.extractRegistrableDomain(c.rawHost);
      if (root == null || !seen.add(root)) continue;
      if (_autoIcpAttempted.contains(root)) continue;
      if (inspector.peekCachedIcp(root) != null) {
        _autoIcpAttempted.add(root);
        continue;
      }
      toCheck.add(root);
      if (toCheck.length >= 8) break;
    }
    if (toCheck.isEmpty) return;

    _autoIcpBusy = true;
    _autoIcpAttempted.addAll(toCheck);
    try {
      final isConnected = ref.read(connectionProvider).isConnected;
      final mixedPort =
          isConnected ? ref.read(settingsProvider).mixedPort : null;
      for (var i = 0; i < toCheck.length; i += 3) {
        final batch = toCheck.skip(i).take(3).toList();
        await Future.wait(
          batch.map((d) => inspector.lookupIcp(d, mixedPort: mixedPort)),
        );
        if (mounted) setState(() {});
      }
    } finally {
      _autoIcpBusy = false;
    }
  }

  Future<void> _batchCheckProxiedIcp() async {
    if (_checkingIcpBatch) return;
    final inspector = ref.read(domainInspectorProvider);
    final isConnected = ref.read(connectionProvider).isConnected;
    final mixedPort = isConnected ? ref.read(settingsProvider).mixedPort : null;

    final domains = <String>[];
    final seen = <String>{};
    for (final c in _connections) {
      if (!c.isProxied || !c.isDomainHost) continue;
      final root = DomainInspectorService.extractRegistrableDomain(c.rawHost);
      if (root != null && seen.add(root)) {
        domains.add(root);
        if (domains.length >= 20) break;
      }
    }
    if (domains.isEmpty) {
      if (!mounted) return;
      final isZh = AppStrings.of(ref.read(settingsProvider).locale).isZh;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isZh
                ? '当前没有可检测的活跃代理域名'
                : 'No active proxied domains to check',
          ),
        ),
      );
      return;
    }

    setState(() => _checkingIcpBatch = true);
    var registeredCount = 0;
    try {
      for (var i = 0; i < domains.length; i += 4) {
        final batch = domains.skip(i).take(4).toList();
        final res = await Future.wait(
          batch.map((d) => inspector.lookupIcp(d, mixedPort: mixedPort)),
        );
        registeredCount += res.where((r) => r.hasIcp).length;
        if (mounted) setState(() {});
      }
      if (!mounted) return;
      final isZh = AppStrings.of(ref.read(settingsProvider).locale).isZh;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isZh
                ? '已检测 ${domains.length} 个代理域名，其中 $registeredCount 个有大陆 ICP 备案'
                : 'Checked ${domains.length} proxied domains; $registeredCount have Mainland ICP records',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _checkingIcpBatch = false);
    }
  }

  Future<void> _addDomainDirect(String rootDomain, AppStrings s) async {
    final res = await ref
        .read(settingsProvider.notifier)
        .addDirectDomainToActiveGroup(rootDomain);
    if (!mounted) return;
    final isConnected = ref.read(connectionProvider).isConnected;
    if (res.added && isConnected) {
      ref.read(configDirtyProvider.notifier).state = true;
    }
    final msg = res.added
        ? (s.isZh
            ? '已将 ${res.normalizedDomain} 加入「${res.groupName}」直连规则'
            : 'Added ${res.normalizedDomain} to direct rules in "${res.groupName}"')
        : (s.isZh
            ? '${res.normalizedDomain} 已在当前规则集直连规则中'
            : '${res.normalizedDomain} is already in direct rules');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        action: (res.added && isConnected)
            ? SnackBarAction(
                label: s.isZh ? '立即重载' : 'Reload',
                onPressed: () {
                  ref.read(connectionProvider.notifier).applyConfigChanges();
                },
              )
            : null,
      ),
    );
  }

  @override
  void dispose() {
    _stopConnPolling();
    _tabController.dispose();
    _searchCtrl.dispose();
    _connSearchCtrl.dispose();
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
          _buildConnectionsTab(s, cs),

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

  Widget _buildConnectionsTab(AppStrings s, ColorScheme cs) {
    final inspector = ref.read(domainInspectorProvider);
    final settingsNotifier = ref.read(settingsProvider.notifier);
    final isConnected =
        ref.watch(connectionProvider.select((c) => c.isConnected));
    final configDirty = ref.watch(configDirtyProvider);

    final activeConnections = (_connPaused && _connPausedSnapshot != null)
        ? _connPausedSnapshot!
        : _connections;

    final totalCount = activeConnections.length;
    final proxyCount = activeConnections
        .where((c) => c.category == ConnectionCategory.proxy)
        .length;
    final directCount = activeConnections
        .where((c) => c.category == ConnectionCategory.direct)
        .length;
    final otherCount = activeConnections
        .where((c) => c.category == ConnectionCategory.other)
        .length;

    final connQuery = _connSearchCtrl.text.trim().toLowerCase();
    final filtered = activeConnections.where((c) {
      if (_connFilter == _ConnectionFilter.proxy &&
          c.category != ConnectionCategory.proxy) {
        return false;
      }
      if (_connFilter == _ConnectionFilter.direct &&
          c.category != ConnectionCategory.direct) {
        return false;
      }
      if (_connFilter == _ConnectionFilter.other &&
          c.category != ConnectionCategory.other) {
        return false;
      }
      if (connQuery.isNotEmpty) {
        final hay =
            '${c.host} ${c.process} ${c.chains.join(' ')} ${c.rule} ${c.rulePayload}'
                .toLowerCase();
        if (!hay.contains(connQuery)) return false;
      }
      return true;
    }).toList();

    filtered.sort((a, b) {
      switch (_connSort) {
        case _ConnectionSort.downloadDesc:
          final byDown = b.download.compareTo(a.download);
          return byDown != 0 ? byDown : b.upload.compareTo(a.upload);
        case _ConnectionSort.uploadDesc:
          final byUp = b.upload.compareTo(a.upload);
          return byUp != 0 ? byUp : b.download.compareTo(a.download);
        case _ConnectionSort.newest:
          final at = a.start ?? DateTime.fromMillisecondsSinceEpoch(0);
          final bt = b.start ?? DateTime.fromMillisecondsSinceEpoch(0);
          return bt.compareTo(at);
      }
    });

    final grouped = _connGrouped ? _aggregateByDomain(filtered) : const <_AggregatedDomainGroup>[];

    return Column(
      children: [
        if (configDirty && isConnected)
          Container(
            margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppTheme.accentAmber.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppTheme.accentAmber.withValues(alpha: 0.45),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.bolt_rounded,
                  size: 18,
                  color: AppTheme.accentAmber,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    s.isZh
                        ? '路由规则已更新，重载连接后对新请求生效'
                        : 'Routing rules updated. Reload connection to apply.',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                  ),
                  onPressed: () =>
                      ref.read(connectionProvider.notifier).applyConfigChanges(),
                  child: Text(s.isZh ? '立即重载' : 'Reload'),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilterChip(
                label: Text(
                  '${s.isZh ? '全部' : 'All'} ($totalCount)',
                  style: const TextStyle(fontSize: 12),
                ),
                selected: _connFilter == _ConnectionFilter.all,
                onSelected: (_) =>
                    setState(() => _connFilter = _ConnectionFilter.all),
                visualDensity: VisualDensity.compact,
              ),
              FilterChip(
                avatar: const Icon(
                  Icons.public_rounded,
                  size: 15,
                  color: AppTheme.primaryIndigo,
                ),
                label: Text(
                  '${s.isZh ? '代理 Proxy' : 'Proxy'} ($proxyCount)',
                  style: const TextStyle(fontSize: 12),
                ),
                selected: _connFilter == _ConnectionFilter.proxy,
                selectedColor: AppTheme.primaryIndigo.withValues(alpha: 0.16),
                onSelected: (_) =>
                    setState(() => _connFilter = _ConnectionFilter.proxy),
                visualDensity: VisualDensity.compact,
              ),
              FilterChip(
                avatar: const Icon(
                  Icons.alt_route_rounded,
                  size: 15,
                  color: AppTheme.primaryEmerald,
                ),
                label: Text(
                  '${s.isZh ? '直连 Direct' : 'Direct'} ($directCount)',
                  style: const TextStyle(fontSize: 12),
                ),
                selected: _connFilter == _ConnectionFilter.direct,
                selectedColor: AppTheme.primaryEmerald.withValues(alpha: 0.16),
                onSelected: (_) =>
                    setState(() => _connFilter = _ConnectionFilter.direct),
                visualDensity: VisualDensity.compact,
              ),
              if (otherCount > 0)
                FilterChip(
                  label: Text(
                    '${s.isZh ? '其他' : 'Other'} ($otherCount)',
                    style: const TextStyle(fontSize: 12),
                  ),
                  selected: _connFilter == _ConnectionFilter.other,
                  onSelected: (_) =>
                      setState(() => _connFilter = _ConnectionFilter.other),
                  visualDensity: VisualDensity.compact,
                ),
              FilterChip(
                avatar: const Icon(Icons.layers_outlined, size: 15),
                label: Text(
                  s.isZh ? '按域名聚合' : 'Group by Domain',
                  style: const TextStyle(fontSize: 12),
                ),
                selected: _connGrouped,
                onSelected: (v) => setState(() => _connGrouped = v),
                visualDensity: VisualDensity.compact,
              ),
              Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<_ConnectionSort>(
                    value: _connSort,
                    isDense: true,
                    style: TextStyle(fontSize: 12, color: cs.onSurface),
                    items: [
                      DropdownMenuItem(
                        value: _ConnectionSort.downloadDesc,
                        child: Text(s.isZh ? '按下载流量' : 'Download'),
                      ),
                      DropdownMenuItem(
                        value: _ConnectionSort.uploadDesc,
                        child: Text(s.isZh ? '按上传流量' : 'Upload'),
                      ),
                      DropdownMenuItem(
                        value: _ConnectionSort.newest,
                        child: Text(s.isZh ? '按最新建立' : 'Newest'),
                      ),
                    ],
                    onChanged: (v) {
                      if (v != null) setState(() => _connSort = v);
                    },
                  ),
                ),
              ),
              SizedBox(
                width: 195,
                height: 36,
                child: TextField(
                  controller: _connSearchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: s.isZh
                        ? '筛选域名 / 进程 / 规则'
                        : 'Filter host / process / rule',
                    prefixIcon: const Icon(Icons.search_rounded, size: 17),
                    contentPadding: const EdgeInsets.symmetric(vertical: 0),
                  ),
                ),
              ),
              IconButton.filledTonal(
                tooltip: _connPaused
                    ? (s.isZh ? '恢复刷新' : 'Resume refresh')
                    : (s.isZh ? '暂停刷新' : 'Pause refresh'),
                onPressed: () {
                  setState(() {
                    if (_connPaused) {
                      _connPaused = false;
                      _connPausedSnapshot = null;
                      unawaited(_fetchConnections());
                    } else {
                      _connPaused = true;
                      _connPausedSnapshot = List<ActiveConnection>.from(_connections);
                    }
                  });
                },
                icon: Icon(
                  _connPaused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                  size: 18,
                ),
              ),
              IconButton.outlined(
                tooltip: s.isZh ? '断开全部连接' : 'Close all connections',
                onPressed: !isConnected || activeConnections.isEmpty
                    ? null
                    : () => _confirmCloseAllConnections(s),
                icon: const Icon(Icons.link_off_rounded, size: 18),
              ),
              FilledButton.tonalIcon(
                onPressed: _checkingIcpBatch || proxyCount == 0
                    ? null
                    : _batchCheckProxiedIcp,
                icon: _checkingIcpBatch
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.verified_user_outlined, size: 16),
                label: Text(
                  s.isZh ? '检测 ICP 备案' : 'Check ICP',
                  style: const TextStyle(fontSize: 12),
                ),
              ),
            ],
          ),
        ),
        if (_connPaused)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                s.isZh
                    ? '⏸ 已暂停自动刷新（当前展示冻结快照）'
                    : '⏸ Refresh paused (showing snapshot)',
                style: const TextStyle(
                  fontSize: 11.5,
                  color: AppTheme.accentAmber,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        Expanded(
          child: (_connGrouped ? grouped.isEmpty : filtered.isEmpty)
              ? Center(
                  child: Text(
                    activeConnections.isEmpty
                        ? s.noConnections
                        : (s.isZh
                            ? '当前分类或搜索条件下无匹配连接'
                            : 'No connections match the current filter'),
                    style: TextStyle(color: cs.onSurfaceVariant),
                  ),
                )
              : SelectionArea(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                    itemCount: _connGrouped ? grouped.length : filtered.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 8),
                    itemBuilder: (context, idx) => _connGrouped
                        ? _buildAggregatedDomainCard(
                            grouped[idx],
                            inspector,
                            settingsNotifier,
                            s,
                            cs,
                          )
                        : _buildConnectionCard(
                            filtered[idx],
                            inspector,
                            settingsNotifier,
                            s,
                            cs,
                          ),
                  ),
                ),
        ),
      ],
    );
  }

  List<_AggregatedDomainGroup> _aggregateByDomain(List<ActiveConnection> conns) {
    final map = <String, _AggregatedDomainGroup>{};
    for (final c in conns) {
      final root = c.isDomainHost
          ? DomainInspectorService.extractRegistrableDomain(c.rawHost)
          : null;
      final key = root ?? (c.rawHost.isNotEmpty ? c.rawHost : c.host);
      final grp = map.putIfAbsent(
        key,
        () => _AggregatedDomainGroup(
          key: key,
          rootDomain: root,
          sampleConnection: c,
        ),
      );
      grp.count++;
      if (c.category == ConnectionCategory.proxy) {
        grp.proxyCount++;
      } else if (c.category == ConnectionCategory.direct) {
        grp.directCount++;
      } else {
        grp.otherCount++;
      }
      grp.upload += c.upload;
      grp.download += c.download;
      if (c.rawHost.isNotEmpty) grp.hosts.add(c.rawHost);
      if (c.process.isNotEmpty) grp.processes.add(c.process);
      if (c.start != null &&
          (grp.latestStart == null || c.start!.isAfter(grp.latestStart!))) {
        grp.latestStart = c.start;
      }
    }
    final list = map.values.toList();
    list.sort((a, b) {
      switch (_connSort) {
        case _ConnectionSort.downloadDesc:
          final byDown = b.download.compareTo(a.download);
          return byDown != 0 ? byDown : b.upload.compareTo(a.upload);
        case _ConnectionSort.uploadDesc:
          final byUp = b.upload.compareTo(a.upload);
          return byUp != 0 ? byUp : b.download.compareTo(a.download);
        case _ConnectionSort.newest:
          final at = a.latestStart ?? DateTime.fromMillisecondsSinceEpoch(0);
          final bt = b.latestStart ?? DateTime.fromMillisecondsSinceEpoch(0);
          return bt.compareTo(at);
      }
    });
    return list;
  }

  Future<void> _confirmCloseAllConnections(AppStrings s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(s.isZh ? '断开全部活跃连接' : 'Close All Connections'),
        content: Text(
          s.isZh
              ? '将通过 Clash API 中断当前所有连接，应用会在需要时自动重连。'
              : 'All active connections will be closed via Clash API.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(s.isZh ? '取消' : 'Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(s.isZh ? '确认断开' : 'Close All'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    final port = ref.read(settingsProvider).clashApiPort;
    final closed = await ClashApiClient(port: port).closeAllConnections();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          closed
              ? (s.isZh ? '已断开全部活跃连接' : 'All connections closed')
              : (s.isZh ? '操作失败，请检查 Clash API' : 'Failed to close connections'),
        ),
      ),
    );
    unawaited(_fetchConnections());
  }

  Future<void> _closeSingleConnection(ActiveConnection c, AppStrings s) async {
    final port = ref.read(settingsProvider).clashApiPort;
    final ok = await ClashApiClient(port: port).closeConnection(c.id);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(seconds: 2),
        content: Text(
          ok
              ? (s.isZh ? '已关闭连接：${c.rawHost}' : 'Closed ${c.rawHost}')
              : (s.isZh ? '关闭连接失败' : 'Failed to close connection'),
        ),
      ),
    );
    if (ok && _connPaused && _connPausedSnapshot != null) {
      setState(() {
        _connPausedSnapshot =
            _connPausedSnapshot!.where((e) => e.id != c.id).toList();
      });
    } else {
      unawaited(_fetchConnections());
    }
  }

  Future<void> _addProcessRule(
    String processName,
    RouteRuleAction action,
    AppStrings s,
  ) async {
    final res = await ref
        .read(settingsProvider.notifier)
        .addProcessRuleToActiveGroup(processName, action);
    if (!mounted) return;
    final isConnected = ref.read(connectionProvider).isConnected;
    if (res.added && isConnected) {
      ref.read(configDirtyProvider.notifier).state = true;
    }
    final actionText = action == RouteRuleAction.direct
        ? (s.isZh ? '直连' : 'direct')
        : (s.isZh ? '代理' : 'proxy');
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.added
              ? (s.isZh
                  ? '已将进程「${res.processName}」加入「${res.groupName}」$actionText规则'
                  : 'Added process ${res.processName} to $actionText rules')
              : (s.isZh
                  ? '进程「${res.processName}」已存在$actionText规则中'
                  : 'Process rule already exists'),
        ),
        action: (res.added && isConnected)
            ? SnackBarAction(
                label: s.isZh ? '立即重载' : 'Reload',
                onPressed: () {
                  ref.read(connectionProvider.notifier).applyConfigChanges();
                },
              )
            : null,
      ),
    );
  }

  Widget _buildAggregatedDomainCard(
    _AggregatedDomainGroup grp,
    DomainInspectorService inspector,
    SettingsNotifier settingsNotifier,
    AppStrings s,
    ColorScheme cs,
  ) {
    final rootDomain = grp.rootDomain;
    final icp =
        rootDomain != null ? inspector.peekCachedIcp(rootDomain) : null;
    final hasIcpProxyMatch =
        rootDomain != null && icp != null && icp.hasIcp && grp.proxyCount > 0;
    final alreadyDirect = hasIcpProxyMatch &&
        settingsNotifier.isDomainCoveredByActiveDirectRules(rootDomain);
    final routeColor = grp.proxyCount > 0
        ? AppTheme.primaryIndigo
        : (grp.directCount > 0 ? AppTheme.primaryEmerald : AppTheme.accentRed);

    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: (hasIcpProxyMatch && !alreadyDirect)
              ? AppTheme.accentAmber.withValues(alpha: 0.5)
              : cs.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () =>
            showDomainDetailSheet(context, ref, connection: grp.sampleConnection),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: routeColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '${grp.count} ${s.isZh ? '条' : 'conns'}',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontFamily: AppTheme.monoFont,
                        fontWeight: FontWeight.w800,
                        color: routeColor,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      grp.key,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontFamily: AppTheme.monoFont,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '↑ ${formatBytes(grp.upload)}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontFamily: AppTheme.monoFont,
                        ),
                      ),
                      Text(
                        '↓ ${formatBytes(grp.download)}',
                        style: const TextStyle(
                          fontSize: 11,
                          fontFamily: AppTheme.monoFont,
                          color: AppTheme.primaryEmerald,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    [
                      if (grp.proxyCount > 0) 'Proxy: ${grp.proxyCount}',
                      if (grp.directCount > 0) 'Direct: ${grp.directCount}',
                      if (grp.otherCount > 0) 'Other: ${grp.otherCount}',
                      if (grp.processes.isNotEmpty)
                        grp.processes.take(3).join(', '),
                    ].join(' · '),
                    style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                  ),
                  if (hasIcpProxyMatch) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppTheme.accentAmber.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'ICP已备案${icp.licence != null ? ' · ${icp.licence}' : ''}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.accentAmber,
                        ),
                      ),
                    ),
                    if (!alreadyDirect)
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          minimumSize: const Size(0, 26),
                          backgroundColor: AppTheme.primaryEmerald.withValues(alpha: 0.16),
                          foregroundColor: AppTheme.primaryEmerald,
                        ),
                        onPressed: () => _addDomainDirect(rootDomain, s),
                        icon: const Icon(Icons.add_rounded, size: 14),
                        label: Text(
                          s.isZh ? '设为直连' : 'Set Direct',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700),
                        ),
                      ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildConnectionCard(
    ActiveConnection c,
    DomainInspectorService inspector,
    SettingsNotifier settingsNotifier,
    AppStrings s,
    ColorScheme cs,
  ) {
    final badgeColor = switch (c.category) {
      ConnectionCategory.proxy => AppTheme.primaryIndigo,
      ConnectionCategory.direct => AppTheme.primaryEmerald,
      ConnectionCategory.other => AppTheme.accentRed,
    };
    final badgeText = switch (c.category) {
      ConnectionCategory.proxy => 'PROXY',
      ConnectionCategory.direct => 'DIRECT',
      ConnectionCategory.other => c.isRejected ? 'REJECT' : 'OTHER',
    };

    final rootDomain = (c.isProxied && c.isDomainHost)
        ? DomainInspectorService.extractRegistrableDomain(c.rawHost)
        : null;
    final icp =
        rootDomain != null ? inspector.peekCachedIcp(rootDomain) : null;
    final hasIcpProxyMatch =
        rootDomain != null && icp != null && icp.hasIcp && c.isProxied;
    final alreadyDirect = hasIcpProxyMatch &&
        settingsNotifier.isDomainCoveredByActiveDirectRules(rootDomain);

    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: (hasIcpProxyMatch && !alreadyDirect)
              ? AppTheme.accentAmber.withValues(alpha: 0.5)
              : cs.outlineVariant.withValues(alpha: 0.35),
        ),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: () => showDomainDetailSheet(context, ref, connection: c),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 10, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: badgeColor.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      badgeText,
                      style: TextStyle(
                        fontSize: 10,
                        fontFamily: AppTheme.monoFont,
                        fontWeight: FontWeight.w800,
                        color: badgeColor,
                      ),
                    ),
                  ),
                  if (c.process.isNotEmpty) ...[
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        c.process,
                        style: TextStyle(
                          fontSize: 11,
                          fontFamily: AppTheme.monoFont,
                          fontWeight: FontWeight.w600,
                          color: cs.onSurface,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(width: 8),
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
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisSize: MainAxisSize.min,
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
                ],
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${c.network} · ${c.chains.join(' → ')}${c.rule.isNotEmpty ? ' · ${c.rule}' : ''}',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  if (hasIcpProxyMatch) ...[
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppTheme.accentAmber.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: AppTheme.accentAmber.withValues(alpha: 0.4),
                        ),
                      ),
                      child: Text(
                        'ICP已备案${icp.licence != null ? ' · ${icp.licence}' : ''}',
                        style: const TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: AppTheme.accentAmber,
                        ),
                      ),
                    ),
                    if (alreadyDirect)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color:
                              AppTheme.primaryEmerald.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          s.isZh ? '已加直连 ✓' : 'Direct Added ✓',
                          style: const TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.primaryEmerald,
                          ),
                        ),
                      )
                    else
                      FilledButton.tonalIcon(
                        style: FilledButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          minimumSize: const Size(0, 26),
                          backgroundColor:
                              AppTheme.primaryEmerald.withValues(alpha: 0.16),
                          foregroundColor: AppTheme.primaryEmerald,
                        ),
                        onPressed: () => _addDomainDirect(rootDomain, s),
                        icon: const Icon(Icons.add_rounded, size: 14),
                        label: Text(
                          s.isZh ? '设为直连' : 'Set Direct',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: const Size(0, 26),
                    ),
                    onPressed: () =>
                        showDomainDetailSheet(context, ref, connection: c),
                    icon: const Icon(Icons.travel_explore_rounded, size: 14),
                    label: Text(
                      s.isZh ? '域名详情' : 'Details',
                      style: const TextStyle(fontSize: 11),
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: s.isZh ? '更多操作' : 'More actions',
                    padding: EdgeInsets.zero,
                    iconSize: 18,
                    icon: Icon(
                      Icons.more_horiz_rounded,
                      size: 18,
                      color: cs.onSurfaceVariant,
                    ),
                    onSelected: (value) {
                      switch (value) {
                        case 'details':
                          showDomainDetailSheet(context, ref, connection: c);
                        case 'close':
                          unawaited(_closeSingleConnection(c, s));
                        case 'domain_direct':
                          final dom = DomainInspectorService.extractRegistrableDomain(c.rawHost) ?? c.rawHost;
                          if (dom.isNotEmpty) {
                            unawaited(_addDomainDirect(dom, s));
                          }
                        case 'proc_direct':
                          if (c.process.isNotEmpty) {
                            unawaited(_addProcessRule(c.process, RouteRuleAction.direct, s));
                          }
                        case 'proc_proxy':
                          if (c.process.isNotEmpty) {
                            unawaited(_addProcessRule(c.process, RouteRuleAction.proxy, s));
                          }
                      }
                    },
                    itemBuilder: (_) => [
                      PopupMenuItem(
                        value: 'details',
                        child: Text(s.isZh ? '查询域名详情' : 'Domain Details'),
                      ),
                      if (c.isDomainHost)
                        PopupMenuItem(
                          value: 'domain_direct',
                          child: Text(s.isZh ? '将该域名加入直连' : 'Add Domain to Direct'),
                        ),
                      if (c.process.isNotEmpty) ...[
                        PopupMenuItem(
                          value: 'proc_direct',
                          child: Text(s.isZh ? '进程「${c.process}」设为直连' : 'Process Direct'),
                        ),
                        PopupMenuItem(
                          value: 'proc_proxy',
                          child: Text(s.isZh ? '进程「${c.process}」设为代理' : 'Process Proxy'),
                        ),
                      ],
                      PopupMenuItem(
                        value: 'close',
                        child: Text(
                          s.isZh ? '关闭此连接' : 'Close Connection',
                          style: const TextStyle(color: AppTheme.accentRed),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
