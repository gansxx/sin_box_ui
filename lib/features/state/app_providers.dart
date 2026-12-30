import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/config/app_build_info.dart';
import '../analytics/models/posthog_models.dart';
import '../analytics/services/posthog_analytics_client.dart';
import '../config/services/singbox_config_generator.dart';
import '../core/services/clash_api_client.dart';
import '../core/services/core_engine.dart';
import '../core/services/windows_tun_helper.dart';
import '../ip_check/models/ip_check_models.dart';
import '../ip_check/services/ip_check_service.dart';
import '../profile/models/proxy_node.dart';
import '../profile/services/uri_parser.dart';
import '../routing/models/dns_config.dart';
import '../routing/models/route_rule.dart';
import '../settings/models/app_settings.dart';
import '../update/services/self_update_service.dart';

const String _settingsKey = 'sin_box_ui_settings_v1';
const String _profilesKey = 'sin_box_ui_profiles_v1';
const String _activeProfileIdKey = 'sin_box_ui_active_profile_v1';
const String _lastUpdateCheckKey = 'sin_box_ui_last_update_check_ms';

// PostHog Analytics client singleton (zero-secret: posts via Cloudflare S2S proxy)
final analyticsClientProvider = Provider<PostHogAnalyticsClient>((ref) {
  return PostHogAnalyticsClient();
});

// Core Engine singleton
final coreEngineProvider = Provider<CoreEngine>((ref) {
  final engine = createPlatformCoreEngine();
  ref.onDispose(engine.dispose);
  return engine;
});

// Windows Administrator elevation check (used by TUN mode UI)
final windowsAdminProvider = FutureProvider<bool>((ref) async {
  if (!Platform.isWindows) return false;
  return WindowsTunHelper.isRunningAsAdmin();
});

// Active navigation tab index (matches _MainShell._pages)
// 0: Home, 1: Groups, 2: Proxies, 3: Routing, 4: IP Check, 5: Logs, 6: Settings
final navIndexProvider = StateProvider<int>((ref) => 0);

// Tracks whether route rules or group failover changed while connected
final configDirtyProvider = StateProvider<bool>((ref) => false);

// ---------------------------------------------------------------------------
// Settings Provider (includes Route Rules)
// ---------------------------------------------------------------------------
class SettingsNotifier extends StateNotifier<AppSettings> {
  SettingsNotifier() : super(AppSettings.defaults()) {
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_settingsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          state = AppSettings.fromJson(Map<String, dynamic>.from(decoded));
        }
      }
    } catch (_) {}
  }

  Future<void> update(AppSettings next) async {
    state = next;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_settingsKey, jsonEncode(next.toJson()));
    } catch (_) {}
  }

  Future<void> addRouteRule(RouteRule rule) async {
    await update(state.copyWith(routeRules: [...state.routeRules, rule]));
  }

  Future<void> updateRouteRule(RouteRule rule) async {
    final next = state.routeRules
        .map((r) => r.id == rule.id ? rule : r)
        .toList();
    await update(state.copyWith(routeRules: next));
  }

  Future<void> toggleRouteRule(String ruleId, bool enabled) async {
    final next = state.routeRules
        .map((r) => r.id == ruleId ? r.copyWith(enabled: enabled) : r)
        .toList();
    await update(state.copyWith(routeRules: next));
  }

  Future<void> deleteRouteRule(String ruleId) async {
    final next = state.routeRules.where((r) => r.id != ruleId).toList();
    await update(state.copyWith(routeRules: next));
  }

  Future<void> reorderRouteRules(int oldIndex, int newIndex) async {
    final list = [...state.routeRules];
    if (oldIndex < 0 || oldIndex >= list.length) return;
    if (newIndex > oldIndex) newIndex -= 1;
    final item = list.removeAt(oldIndex);
    list.insert(newIndex.clamp(0, list.length), item);
    await update(state.copyWith(routeRules: list));
  }

  Future<void> addDnsServer(DnsServerConfig server) async {
    final next = [...state.effectiveDnsServers, server];
    await update(state.copyWith(dnsServers: next));
  }

  Future<void> updateDnsServer(String originalTag, DnsServerConfig server) async {
    final next = state.effectiveDnsServers
        .map((s) => s.tag == originalTag ? server : s)
        .toList();
    var nextRemote = state.remoteDns;
    var nextDirect = state.directDns;
    if (server.tag == 'dns_remote' && server.server.isNotEmpty) {
      nextRemote = server.server;
    } else if (server.tag == 'dns_direct' && server.server.isNotEmpty) {
      nextDirect = server.server;
    }
    var nextDnsFinal = state.dnsFinal == originalTag ? server.tag : state.dnsFinal;
    var nextResolver = state.defaultDomainResolver == originalTag
        ? server.tag
        : state.defaultDomainResolver;
    await update(state.copyWith(
      dnsServers: next,
      remoteDns: nextRemote,
      directDns: nextDirect,
      dnsFinal: nextDnsFinal,
      defaultDomainResolver: nextResolver,
    ));
  }

  Future<void> deleteDnsServer(String tag) async {
    final current = state.effectiveDnsServers;
    if (current.length <= 1) return;
    final next = current.where((s) => s.tag != tag).toList();
    final fallbackTag = next.first.tag;
    await update(state.copyWith(
      dnsServers: next,
      dnsFinal: state.dnsFinal == tag ? fallbackTag : state.dnsFinal,
      defaultDomainResolver: state.defaultDomainResolver == tag
          ? fallbackTag
          : state.defaultDomainResolver,
    ));
  }

  Future<void> syncLegacyDns(String tag, String serverAddress) async {
    final addr = serverAddress.trim();
    if (addr.isEmpty) return;
    final current = [...state.effectiveDnsServers];
    final idx = current.indexWhere((s) => s.tag == tag);
    if (idx >= 0) {
      current[idx] = current[idx].copyWith(server: addr);
    }
    await update(state.copyWith(
      dnsServers: current,
      remoteDns: tag == 'dns_remote' ? addr : state.remoteDns,
      directDns: tag == 'dns_direct' ? addr : state.directDns,
    ));
  }

  Future<void> addDnsRule(DnsRule rule) async {
    await update(state.copyWith(dnsRules: [...state.dnsRules, rule]));
  }

  Future<void> updateDnsRule(DnsRule rule) async {
    final next =
        state.dnsRules.map((r) => r.id == rule.id ? rule : r).toList();
    await update(state.copyWith(dnsRules: next));
  }

  Future<void> toggleDnsRule(String ruleId, bool enabled) async {
    final next = state.dnsRules
        .map((r) => r.id == ruleId ? r.copyWith(enabled: enabled) : r)
        .toList();
    await update(state.copyWith(dnsRules: next));
  }

  Future<void> deleteDnsRule(String ruleId) async {
    final next = state.dnsRules.where((r) => r.id != ruleId).toList();
    await update(state.copyWith(dnsRules: next));
  }

  Future<void> reorderDnsRules(int oldIndex, int newIndex) async {
    final list = [...state.dnsRules];
    if (oldIndex < 0 || oldIndex >= list.length) return;
    if (newIndex > oldIndex) newIndex -= 1;
    final item = list.removeAt(oldIndex);
    list.insert(newIndex.clamp(0, list.length), item);
    await update(state.copyWith(dnsRules: list));
  }

  Future<void> addRuleSet(RuleSetConfig rs) async {
    final next = [...state.ruleSets.where((e) => e.tag != rs.tag), rs];
    await update(state.copyWith(ruleSets: next));
  }

  Future<void> updateRuleSet(String originalTag, RuleSetConfig rs) async {
    final next = state.ruleSets
        .map((e) => e.tag == originalTag ? rs : e)
        .toList();
    await update(state.copyWith(ruleSets: next));
  }

  Future<void> deleteRuleSet(String tag) async {
    final next = state.ruleSets.where((e) => e.tag != tag).toList();
    await update(state.copyWith(ruleSets: next));
  }
}

final settingsProvider =
    StateNotifierProvider<SettingsNotifier, AppSettings>((ref) {
  return SettingsNotifier();
});

// ---------------------------------------------------------------------------
// Subscription Groups (Profiles) Provider
// ---------------------------------------------------------------------------
class ProfilesState {
  const ProfilesState({
    this.profiles = const [],
    this.activeProfileId,
    this.busy = false,
  });

  final List<ProxyProfile> profiles;
  final String? activeProfileId;
  final bool busy;

  ProxyProfile? get activeProfile {
    if (profiles.isEmpty) return null;
    if (activeProfileId != null) {
      for (final p in profiles) {
        if (p.id == activeProfileId) return p;
      }
    }
    return profiles.first;
  }

  ProfilesState copyWith({
    List<ProxyProfile>? profiles,
    String? activeProfileId,
    bool clearActive = false,
    bool? busy,
  }) {
    return ProfilesState(
      profiles: profiles ?? this.profiles,
      activeProfileId:
          clearActive ? null : (activeProfileId ?? this.activeProfileId),
      busy: busy ?? this.busy,
    );
  }
}

class ProfilesNotifier extends StateNotifier<ProfilesState> {
  ProfilesNotifier() : super(const ProfilesState()) {
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_profilesKey);
      final activeId = prefs.getString(_activeProfileIdKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          final profiles = decoded
              .whereType<Map>()
              .map((e) => ProxyProfile.fromJson(Map<String, dynamic>.from(e)))
              .toList();
          state = ProfilesState(
            profiles: profiles,
            activeProfileId:
                activeId ?? (profiles.isNotEmpty ? profiles.first.id : null),
          );
        }
      }
    } catch (_) {}
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _profilesKey,
        jsonEncode(state.profiles.map((e) => e.toJson()).toList()),
      );
      if (state.activeProfileId != null) {
        await prefs.setString(_activeProfileIdKey, state.activeProfileId!);
      } else {
        await prefs.remove(_activeProfileIdKey);
      }
    } catch (_) {}
  }

  Future<ProxyProfile> importInput(
    String rawInput, {
    String? customName,
    bool autoFailover = false,
  }) async {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Input is empty');
    }
    state = state.copyWith(busy: true);
    try {
      ProxyProfile profile;
      if ((trimmed.startsWith('http://') || trimmed.startsWith('https://')) &&
          !trimmed.contains('\n')) {
        profile = (await ProxyUriParser.fetchSubscription(
          trimmed,
          customName: customName,
        ))
            .copyWith(autoFailover: autoFailover);
      } else {
        final nodes = ProxyUriParser.parseInput(trimmed);
        final defaultName = customName?.trim().isNotEmpty == true
            ? customName!.trim()
            : (nodes.length == 1 ? nodes.first.tag : 'Group (${nodes.length})');
        profile = ProxyProfile(
          id: 'prof_${DateTime.now().microsecondsSinceEpoch}',
          name: defaultName,
          nodes: nodes,
          selectedNodeId: nodes.first.id,
          updatedAt: DateTime.now(),
          autoFailover: autoFailover,
        );
      }
      final updated = [...state.profiles, profile];
      state = ProfilesState(
        profiles: updated,
        activeProfileId: profile.id,
        busy: false,
      );
      await _persist();
      return profile;
    } catch (_) {
      state = state.copyWith(busy: false);
      rethrow;
    }
  }

  Future<void> addNodesToGroup(String profileId, String rawInput) async {
    final idx = state.profiles.indexWhere((p) => p.id == profileId);
    if (idx < 0) return;
    final parsed = ProxyUriParser.parseInput(rawInput);
    final target = state.profiles[idx];
    final existingTags = target.nodes.map((n) => n.tag).toSet();
    final deduped = <ProxyNode>[];
    for (final node in parsed) {
      var tag = node.tag;
      var suffix = 2;
      while (existingTags.contains(tag)) {
        tag = '${node.tag} ($suffix)';
        suffix++;
      }
      existingTags.add(tag);
      final ob = Map<String, dynamic>.from(node.outboundConfig)..['tag'] = tag;
      deduped.add(node.copyWith(tag: tag, outboundConfig: ob));
    }
    final list = [...state.profiles];
    list[idx] = target.copyWith(
      nodes: [...target.nodes, ...deduped],
      updatedAt: DateTime.now(),
    );
    state = state.copyWith(profiles: list);
    await _persist();
  }

  Future<void> removeNodeFromGroup(String profileId, String nodeId) async {
    final idx = state.profiles.indexWhere((p) => p.id == profileId);
    if (idx < 0) return;
    final target = state.profiles[idx];
    if (target.nodes.length <= 1) return;
    final remaining = target.nodes.where((n) => n.id != nodeId).toList();
    final nextSel = remaining.any((n) => n.id == target.selectedNodeId)
        ? target.selectedNodeId
        : remaining.first.id;
    final list = [...state.profiles];
    list[idx] = target.copyWith(
      nodes: remaining,
      selectedNodeId: nextSel,
      updatedAt: DateTime.now(),
    );
    state = state.copyWith(profiles: list);
    await _persist();
  }

  Future<void> toggleAutoFailover(String profileId, bool enabled) async {
    final idx = state.profiles.indexWhere((p) => p.id == profileId);
    if (idx < 0) return;
    final list = [...state.profiles];
    list[idx] = list[idx].copyWith(autoFailover: enabled);
    state = state.copyWith(profiles: list);
    await _persist();
  }

  Future<void> updateFailoverConfig(
    String profileId, {
    String? url,
    int? intervalSec,
    int? toleranceMs,
    bool? interruptExistingConnections,
  }) async {
    final idx = state.profiles.indexWhere((p) => p.id == profileId);
    if (idx < 0) return;
    final list = [...state.profiles];
    list[idx] = list[idx].copyWith(
      failoverUrl: url,
      failoverIntervalSec: intervalSec,
      failoverToleranceMs: toleranceMs,
      interruptExistingConnections: interruptExistingConnections,
    );
    state = state.copyWith(profiles: list);
    await _persist();
  }

  Future<void> refreshSubscription(String profileId) async {
    final idx = state.profiles.indexWhere((p) => p.id == profileId);
    if (idx < 0) return;
    final target = state.profiles[idx];
    if (!target.isSubscription) return;

    state = state.copyWith(busy: true);
    try {
      final fetched = await ProxyUriParser.fetchSubscription(
        target.subscriptionUrl!,
        customName: target.name,
      );
      final updatedProfile = target.copyWith(
        nodes: fetched.nodes,
        selectedNodeId:
            fetched.nodes.any((n) => n.tag == target.selectedNode?.tag)
                ? fetched.nodes
                    .firstWhere((n) => n.tag == target.selectedNode?.tag)
                    .id
                : fetched.nodes.first.id,
        updatedAt: DateTime.now(),
        uploadBytes: fetched.uploadBytes,
        downloadBytes: fetched.downloadBytes,
        totalBytes: fetched.totalBytes,
        expireTimestamp: fetched.expireTimestamp,
      );
      final list = [...state.profiles];
      list[idx] = updatedProfile;
      state = state.copyWith(profiles: list, busy: false);
      await _persist();
    } catch (_) {
      state = state.copyWith(busy: false);
      rethrow;
    }
  }

  Future<void> selectProfile(String profileId) async {
    if (!state.profiles.any((p) => p.id == profileId)) return;
    state = state.copyWith(activeProfileId: profileId);
    await _persist();
  }

  Future<void> selectNode(String profileId, String nodeId) async {
    final idx = state.profiles.indexWhere((p) => p.id == profileId);
    if (idx < 0) return;
    final list = [...state.profiles];
    list[idx] = list[idx].copyWith(selectedNodeId: nodeId);
    state = state.copyWith(profiles: list);
    await _persist();
  }

  Future<void> updateNodeLatency(
    String profileId,
    String nodeId,
    int? latencyMs,
  ) async {
    final idx = state.profiles.indexWhere((p) => p.id == profileId);
    if (idx < 0) return;
    final profile = state.profiles[idx];
    final nodes = profile.nodes.map((n) {
      if (n.id == nodeId) {
        return latencyMs == null
            ? n.copyWith(clearLatency: true)
            : n.copyWith(latencyMs: latencyMs);
      }
      return n;
    }).toList();
    final list = [...state.profiles];
    list[idx] = profile.copyWith(nodes: nodes);
    state = state.copyWith(profiles: list);
    await _persist();
  }

  Future<void> deleteProfile(String profileId) async {
    final list = state.profiles.where((p) => p.id != profileId).toList();
    final nextActive = state.activeProfileId == profileId
        ? (list.isNotEmpty ? list.first.id : null)
        : state.activeProfileId;
    state = ProfilesState(
      profiles: list,
      activeProfileId: nextActive,
    );
    await _persist();
  }
}

final profilesProvider =
    StateNotifierProvider<ProfilesNotifier, ProfilesState>((ref) {
  return ProfilesNotifier();
});

// ---------------------------------------------------------------------------
// Logs Provider
// ---------------------------------------------------------------------------
class LogsNotifier extends StateNotifier<List<CoreLogEntry>> {
  LogsNotifier(CoreEngine engine) : super(const []) {
    _sub = engine.logStream.listen((entry) {
      if (!mounted) return;
      final next = [...state, entry];
      state = next.length > _maxLogs ? next.sublist(next.length - _maxLogs) : next;
    });
  }

  static const int _maxLogs = 2000;
  StreamSubscription<CoreLogEntry>? _sub;

  void add(String message, {String level = 'info'}) {
    final next = [
      ...state,
      CoreLogEntry(timestamp: DateTime.now(), level: level, message: message),
    ];
    state = next.length > _maxLogs ? next.sublist(next.length - _maxLogs) : next;
  }

  void clear() => state = const [];

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }
}

final logsProvider = StateNotifierProvider<LogsNotifier, List<CoreLogEntry>>((ref) {
  return LogsNotifier(ref.watch(coreEngineProvider));
});

// ---------------------------------------------------------------------------
// Connection Provider
// ---------------------------------------------------------------------------
enum ConnectivityStatus {
  unknown,
  checking,
  reachable,
  unreachable,
}

class ConnectionStateData {
  const ConnectionStateData({
    this.status = CoreConnectionState.disconnected,
    this.connectedAt,
    this.elapsed = Duration.zero,
    this.upSpeed = 0,
    this.downSpeed = 0,
    this.totalUp = 0,
    this.totalDown = 0,
    this.latencyMs,
    this.exitIp,
    this.autoSelectedNodeTag,
    this.proxySelectedTag,
    this.errorMessage,
    this.connectivityStatus = ConnectivityStatus.unknown,
    this.connectivityMessage,
    this.lastCheckedAt,
    this.testingGroupId,
    this.testingIp = false,
    this.testingDelay = false,
    this.coreVersion = AppBuildInfo.singBoxVersion,
  });

  final CoreConnectionState status;
  final DateTime? connectedAt;
  final Duration elapsed;
  final int upSpeed;
  final int downSpeed;
  final int totalUp;
  final int totalDown;
  final int? latencyMs;
  final String? exitIp;
  final String? autoSelectedNodeTag;
  final String? proxySelectedTag;
  final String? errorMessage;
  final ConnectivityStatus connectivityStatus;
  final String? connectivityMessage;
  final DateTime? lastCheckedAt;
  final String? testingGroupId;
  final bool testingIp;
  final bool testingDelay;
  final String coreVersion;

  bool get isConnected => status == CoreConnectionState.connected;
  bool get isBusy =>
      status == CoreConnectionState.connecting ||
      status == CoreConnectionState.disconnecting;

  ConnectionStateData copyWith({
    CoreConnectionState? status,
    DateTime? connectedAt,
    bool clearConnectedAt = false,
    Duration? elapsed,
    int? upSpeed,
    int? downSpeed,
    int? totalUp,
    int? totalDown,
    int? latencyMs,
    bool clearLatency = false,
    String? exitIp,
    bool clearExitIp = false,
    String? autoSelectedNodeTag,
    bool clearAutoSelected = false,
    String? proxySelectedTag,
    bool clearProxySelected = false,
    String? errorMessage,
    bool clearError = false,
    ConnectivityStatus? connectivityStatus,
    String? connectivityMessage,
    bool clearConnectivityMessage = false,
    DateTime? lastCheckedAt,
    bool clearLastCheckedAt = false,
    String? testingGroupId,
    bool clearTestingGroupId = false,
    bool? testingIp,
    bool? testingDelay,
    String? coreVersion,
  }) {
    return ConnectionStateData(
      status: status ?? this.status,
      connectedAt: clearConnectedAt ? null : (connectedAt ?? this.connectedAt),
      elapsed: elapsed ?? this.elapsed,
      upSpeed: upSpeed ?? this.upSpeed,
      downSpeed: downSpeed ?? this.downSpeed,
      totalUp: totalUp ?? this.totalUp,
      totalDown: totalDown ?? this.totalDown,
      latencyMs: clearLatency ? null : (latencyMs ?? this.latencyMs),
      exitIp: clearExitIp ? null : (exitIp ?? this.exitIp),
      autoSelectedNodeTag: clearAutoSelected
          ? null
          : (autoSelectedNodeTag ?? this.autoSelectedNodeTag),
      proxySelectedTag: clearProxySelected
          ? null
          : (proxySelectedTag ?? this.proxySelectedTag),
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      connectivityStatus: connectivityStatus ?? this.connectivityStatus,
      connectivityMessage: clearConnectivityMessage
          ? null
          : (connectivityMessage ?? this.connectivityMessage),
      lastCheckedAt:
          clearLastCheckedAt ? null : (lastCheckedAt ?? this.lastCheckedAt),
      testingGroupId:
          clearTestingGroupId ? null : (testingGroupId ?? this.testingGroupId),
      testingIp: testingIp ?? this.testingIp,
      testingDelay: testingDelay ?? this.testingDelay,
      coreVersion: coreVersion ?? this.coreVersion,
    );
  }
}

class ConnectionNotifier extends StateNotifier<ConnectionStateData> {
  ConnectionNotifier(this._ref) : super(const ConnectionStateData()) {
    final engine = _ref.read(coreEngineProvider);
    _stateSub = engine.stateStream.listen(_handleEngineState);
    _nativeStatsSub = engine.nativeStatsStream.listen(_handleNativeStats);
    unawaited(_loadCoreVersion());
  }

  final Ref _ref;
  StreamSubscription<CoreConnectionState>? _stateSub;
  StreamSubscription<NativeStatsEvent>? _nativeStatsSub;
  StreamSubscription<TrafficSample>? _trafficSub;
  Timer? _elapsedTimer;
  Timer? _groupPollTimer;
  int _lastNativeTx = 0;
  int _lastNativeRx = 0;
  int _connectionEpoch = 0;

  Future<void> _loadCoreVersion() async {
    final ver = await _ref.read(coreEngineProvider).getCoreVersion();
    if (!mounted) return;
    if (ver != 'unknown') {
      state = state.copyWith(coreVersion: ver);
    }
  }

  void _handleEngineState(CoreConnectionState next) {
    if (!mounted) return;
    if (next == CoreConnectionState.connected) {
      final now = DateTime.now();
      _connectionEpoch++;
      final epoch = _connectionEpoch;
      state = state.copyWith(
        status: next,
        connectedAt: now,
        elapsed: Duration.zero,
        connectivityStatus: ConnectivityStatus.checking,
        clearConnectivityMessage: true,
        clearError: true,
      );
      _ref.read(configDirtyProvider.notifier).state = false;
      _startTimers();
      // Auto-detect active node latency, connectivity & group delays on connect.
      unawaited(_runPostConnectChecks(epoch: epoch, testAllGroupNodes: true));
    } else if (next == CoreConnectionState.disconnected) {
      _connectionEpoch++;
      _stopTimers();
      _lastNativeTx = 0;
      _lastNativeRx = 0;
      state = state.copyWith(
        status: next,
        clearConnectedAt: true,
        clearAutoSelected: true,
        clearProxySelected: true,
        connectivityStatus: ConnectivityStatus.unknown,
        clearConnectivityMessage: true,
        clearLastCheckedAt: true,
        clearTestingGroupId: true,
        elapsed: Duration.zero,
        upSpeed: 0,
        downSpeed: 0,
        totalUp: 0,
        totalDown: 0,
      );
    } else {
      state = state.copyWith(status: next);
    }
  }

  void _handleNativeStats(NativeStatsEvent evt) {
    if (!mounted || !state.isConnected) return;
    final upDelta = evt.txBytes >= _lastNativeTx ? evt.txBytes - _lastNativeTx : 0;
    final downDelta =
        evt.rxBytes >= _lastNativeRx ? evt.rxBytes - _lastNativeRx : 0;
    _lastNativeTx = evt.txBytes;
    _lastNativeRx = evt.rxBytes;
    state = state.copyWith(
      upSpeed: upDelta,
      downSpeed: downDelta,
      totalUp: evt.txBytes,
      totalDown: evt.rxBytes,
    );
  }

  void _startTimers() {
    _stopTimers();
    _elapsedTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      final started = state.connectedAt;
      if (!mounted || started == null) return;
      state = state.copyWith(elapsed: DateTime.now().difference(started));
    });

    final settings = _ref.read(settingsProvider);
    final api = ClashApiClient(port: settings.clashApiPort);
    _trafficSub = api.streamTraffic().listen(
      (sample) {
        if (!mounted || !state.isConnected) return;
        if (Platform.isAndroid && _lastNativeRx > 0) return;
        state = state.copyWith(
          upSpeed: sample.up,
          downSpeed: sample.down,
          totalUp: state.totalUp + sample.up,
          totalDown: state.totalDown + sample.down,
        );
      },
      onError: (_) {},
    );

    // Poll Clash API to track which node `auto` (urltest) selected.
    unawaited(_refreshAutoSelectedNode());
    _groupPollTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => unawaited(_refreshAutoSelectedNode()),
    );
  }

  Future<void> _refreshAutoSelectedNode() async {
    if (!mounted || !state.isConnected) return;
    final profile = _ref.read(profilesProvider).activeProfile;
    if (profile == null) return;
    final api = ClashApiClient(port: _ref.read(settingsProvider).clashApiPort);
    final proxyNow = await api.getSelectedProxyName('proxy');
    String? autoNow;
    if (profile.autoFailover) {
      autoNow = await api.getSelectedProxyName('auto');
    }
    if (!mounted) return;
    state = state.copyWith(
      proxySelectedTag: proxyNow,
      autoSelectedNodeTag: autoNow,
      clearAutoSelected: !profile.autoFailover,
    );
  }

  void _stopTimers() {
    _elapsedTimer?.cancel();
    _elapsedTimer = null;
    _groupPollTimer?.cancel();
    _groupPollTimer = null;
    _trafficSub?.cancel();
    _trafficSub = null;
  }

  Future<void> toggle() async {
    if (state.isConnected || state.status == CoreConnectionState.connecting) {
      await disconnect();
    } else {
      await connect();
    }
  }

  Future<void> connect() async {
    final profilesState = _ref.read(profilesProvider);
    final profile = profilesState.activeProfile;
    if (profile == null || profile.nodes.isEmpty) {
      state = state.copyWith(
        status: CoreConnectionState.error,
        errorMessage: 'No active subscription group selected',
      );
      return;
    }

    final settings = _ref.read(settingsProvider);
    state = state.copyWith(
      status: CoreConnectionState.connecting,
      clearError: true,
      clearExitIp: true,
      clearLatency: true,
      clearAutoSelected: true,
      clearProxySelected: true,
    );

    try {
      final configJson = SingBoxConfigGenerator.generateJson(
        profile: profile,
        allProfiles: profilesState.profiles,
        settings: settings,
        isAndroid: Platform.isAndroid,
      );
      await _ref.read(coreEngineProvider).start(
            configJson: configJson,
            settings: settings,
          );
      _ref.read(configDirtyProvider.notifier).state = false;
      if (settings.analyticsEnabled) {
        unawaited(_ref.read(analyticsClientProvider).capture(
          'vpn_connected',
          properties: {
            'service_mode': settings.serviceMode.name,
            'routing_mode': settings.routingMode.name,
            'auto_failover': profile.autoFailover,
            'node_count': profile.nodes.length,
          },
        ));
      }
    } catch (e) {
      _ref.read(logsProvider.notifier).add('Connect failed: $e', level: 'error');
      state = state.copyWith(
        status: CoreConnectionState.error,
        errorMessage: e.toString(),
      );
    }
  }

  Future<void> applyConfigChanges() async {
    if (state.isConnected) {
      await connect();
    } else {
      _ref.read(configDirtyProvider.notifier).state = false;
    }
  }

  Future<void> disconnect() async {
    _stopTimers();
    await _ref.read(coreEngineProvider).stop();
    if (_ref.read(settingsProvider).analyticsEnabled) {
      unawaited(_ref.read(analyticsClientProvider).capture('vpn_disconnected'));
    }
  }

  Future<void> switchRoutingMode(RoutingMode mode) async {
    final settingsNotifier = _ref.read(settingsProvider.notifier);
    final current = _ref.read(settingsProvider);
    await settingsNotifier.update(current.copyWith(routingMode: mode));
    if (state.isConnected) {
      try {
        await ClashApiClient(port: current.clashApiPort).setRoutingMode(mode.name);
      } catch (_) {
        await connect();
      }
    }
  }

  Future<void> switchServiceMode(ServiceMode mode) async {
    final settingsNotifier = _ref.read(settingsProvider.notifier);
    final current = _ref.read(settingsProvider);
    if (current.serviceMode == mode) return;
    await settingsNotifier.update(current.copyWith(serviceMode: mode));
    if (state.isConnected) {
      await connect();
    }
  }

  Future<void> _runPostConnectChecks({
    required int epoch,
    bool testAllGroupNodes = true,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (!mounted || !state.isConnected || epoch != _connectionEpoch) return;

    final profile = _ref.read(profilesProvider).activeProfile;
    final activeNode = profile?.selectedNode;
    if (profile == null || activeNode == null) return;

    final settings = _ref.read(settingsProvider);
    final api = ClashApiClient(port: settings.clashApiPort);
    final profilesNotifier = _ref.read(profilesProvider.notifier);

    state = state.copyWith(
      connectivityStatus: ConnectivityStatus.checking,
      clearConnectivityMessage: true,
      testingDelay: true,
      testingIp: true,
    );

    final activeTag =
        (profile.autoFailover && state.autoSelectedNodeTag != null)
            ? state.autoSelectedNodeTag!
            : activeNode.tag;

    int? clashDelay;
    ({
      bool reachable,
      String? ip,
      int? latencyMs,
      String? probeUrl,
      String? error,
    })? exitRes;

    await Future.wait([
      () async {
        clashDelay = await api.testDelay(activeTag, timeoutMs: 5000);
      }(),
      () async {
        exitRes = await ClashApiClient.verifyExitIp(
          settings.mixedPort,
          timeout: const Duration(seconds: 7),
        );
      }(),
    ]);

    if (!mounted || !state.isConnected || epoch != _connectionEpoch) return;

    final bestLatency = clashDelay ?? exitRes?.latencyMs;
    final isReachable = (exitRes?.reachable ?? false) || clashDelay != null;
    final now = DateTime.now();

    if (bestLatency != null) {
      await profilesNotifier.updateNodeLatency(
        profile.id,
        activeNode.id,
        bestLatency,
      );
    }

    final msg = isReachable
        ? 'OK${exitRes?.ip != null ? ' · ${exitRes!.ip}' : ''}${bestLatency != null ? ' · $bestLatency ms' : ''}'
        : (exitRes?.error ?? 'Proxy probe timed out');

    state = state.copyWith(
      latencyMs: bestLatency,
      clearLatency: bestLatency == null,
      exitIp: exitRes?.ip ?? state.exitIp,
      connectivityStatus: isReachable
          ? ConnectivityStatus.reachable
          : ConnectivityStatus.unreachable,
      connectivityMessage: msg,
      lastCheckedAt: now,
      testingDelay: false,
      testingIp: false,
    );

    _ref.read(logsProvider.notifier).add(
          isReachable
              ? 'Auto connectivity check: REACHABLE ($msg)'
              : 'Auto connectivity check: UNREACHABLE ($msg)',
          level: isReachable ? 'info' : 'warn',
        );

    if (testAllGroupNodes && profile.nodes.length > 1) {
      await _testGroupNodesInBatches(profile, api, epoch);
    }
  }

  Future<void> _testGroupNodesInBatches(
    ProxyProfile profile,
    ClashApiClient api,
    int epoch,
  ) async {
    if (!mounted || !state.isConnected || epoch != _connectionEpoch) return;
    final profilesNotifier = _ref.read(profilesProvider.notifier);
    state = state.copyWith(testingGroupId: profile.id);
    try {
      const batchSize = 5;
      final nodes = profile.nodes;
      for (var i = 0; i < nodes.length; i += batchSize) {
        if (!mounted || !state.isConnected || epoch != _connectionEpoch) return;
        final chunk = nodes.skip(i).take(batchSize).toList();
        await Future.wait(
          chunk.map((node) async {
            final d = await api.testDelay(node.tag, timeoutMs: 5000);
            if (!mounted || epoch != _connectionEpoch) return;
            await profilesNotifier.updateNodeLatency(profile.id, node.id, d);
            final activeId = _ref.read(profilesProvider).activeProfile?.selectedNodeId;
            if (node.id == activeId && mounted && d != null) {
              state = state.copyWith(latencyMs: d);
            }
          }),
        );
      }
      if (mounted && state.isConnected && epoch == _connectionEpoch) {
        await _refreshAutoSelectedNode();
      }
    } finally {
      if (mounted) state = state.copyWith(clearTestingGroupId: true);
    }
  }

  Future<void> switchNode(
    ProxyProfile profile,
    ProxyNode node, {
    bool activateGroup = false,
  }) async {
    final currentActiveId = _ref.read(profilesProvider).activeProfile?.id;
    final isSameGroup = profile.id == currentActiveId;
    await _ref.read(profilesProvider.notifier).selectNode(profile.id, node.id);

    if (!isSameGroup) {
      if (activateGroup) {
        await _ref.read(profilesProvider.notifier).selectProfile(profile.id);
        if (state.isConnected) {
          await connect();
        }
      }
      return;
    }

    if (state.isConnected) {
      final settings = _ref.read(settingsProvider);
      try {
        await ClashApiClient(port: settings.clashApiPort)
            .selectProxy('proxy', node.tag);
        _connectionEpoch++;
        final epoch = _connectionEpoch;
        state = state.copyWith(
          proxySelectedTag: node.tag,
          connectivityStatus: ConnectivityStatus.checking,
          clearConnectivityMessage: true,
        );
        _ref.read(logsProvider.notifier).add('Switched active node -> ${node.tag}');
        unawaited(_runPostConnectChecks(epoch: epoch, testAllGroupNodes: false));
      } catch (_) {
        await connect();
      }
    }
  }

  Future<void> testGroupNodes(ProxyProfile profile) async {
    if (!state.isConnected) return;
    final currentActiveId = _ref.read(profilesProvider).activeProfile?.id;
    if (profile.id != currentActiveId) return;
    final settings = _ref.read(settingsProvider);
    final api = ClashApiClient(port: settings.clashApiPort);
    final epoch = _connectionEpoch;
    state = state.copyWith(testingDelay: true);
    try {
      await _testGroupNodesInBatches(profile, api, epoch);
    } finally {
      if (mounted) state = state.copyWith(testingDelay: false);
    }
  }

  Future<void> switchBackToAuto() async {
    if (!state.isConnected) return;
    final settings = _ref.read(settingsProvider);
    try {
      await ClashApiClient(port: settings.clashApiPort).selectProxy('proxy', 'auto');
      await _refreshAutoSelectedNode();
      _ref.read(logsProvider.notifier).add('Switched back to auto (urltest)');
    } catch (_) {
      await connect();
    }
  }

  Future<int?> testActiveDelay() async {
    final profile = _ref.read(profilesProvider).activeProfile;
    final node = profile?.selectedNode;
    if (profile == null || node == null) return null;
    state = state.copyWith(testingDelay: true);
    try {
      final settings = _ref.read(settingsProvider);
      int? delay;
      if (state.isConnected) {
        final targetTag =
            (profile.autoFailover && state.autoSelectedNodeTag != null)
                ? state.autoSelectedNodeTag!
                : node.tag;
        delay = await ClashApiClient(port: settings.clashApiPort).testDelay(targetTag);
        delay ??= (await ClashApiClient.verifyExitIp(settings.mixedPort)).latencyMs;
      }
      if (mounted) {
        state = state.copyWith(latencyMs: delay, testingDelay: false);
      }
      await _ref
          .read(profilesProvider.notifier)
          .updateNodeLatency(profile.id, node.id, delay);
      return delay;
    } finally {
      if (mounted) state = state.copyWith(testingDelay: false);
    }
  }

  Future<void> testAllNodes() async {
    final profile = _ref.read(profilesProvider).activeProfile;
    if (profile == null || !state.isConnected) return;
    final settings = _ref.read(settingsProvider);
    final api = ClashApiClient(port: settings.clashApiPort);
    final profilesNotifier = _ref.read(profilesProvider.notifier);

    state = state.copyWith(testingDelay: true);
    try {
      await Future.wait(
        profile.nodes.map((node) async {
          final delay = await api.testDelay(node.tag);
          await profilesNotifier.updateNodeLatency(profile.id, node.id, delay);
          if (node.id == profile.selectedNodeId && mounted) {
            state = state.copyWith(latencyMs: delay);
          }
        }),
      );
      await _refreshAutoSelectedNode();
    } finally {
      if (mounted) state = state.copyWith(testingDelay: false);
    }
  }

  Future<void> verifyExitIp() async {
    if (!state.isConnected) return;
    final settings = _ref.read(settingsProvider);
    state = state.copyWith(testingIp: true);
    try {
      final result = await ClashApiClient.verifyExitIp(settings.mixedPort);
      if (!mounted) return;
      state = state.copyWith(
        exitIp: result.ip ?? state.exitIp,
        latencyMs: result.latencyMs ?? state.latencyMs,
        testingIp: false,
      );
      if (result.error != null) {
        _ref
            .read(logsProvider.notifier)
            .add('IP check failed: ${result.error}', level: 'warn');
      } else if (result.ip != null) {
        _ref.read(logsProvider.notifier).add(
              'Verified exit IP: ${result.ip} (${result.latencyMs ?? '-'} ms)',
            );
      }
    } finally {
      if (mounted) state = state.copyWith(testingIp: false);
    }
  }

  @override
  void dispose() {
    _stopTimers();
    _stateSub?.cancel();
    _nativeStatsSub?.cancel();
    super.dispose();
  }
}

final connectionProvider =
    StateNotifierProvider<ConnectionNotifier, ConnectionStateData>((ref) {
  return ConnectionNotifier(ref);
});

// ---------------------------------------------------------------------------
// IP Check Provider (Multi-Source Intelligence)
// ---------------------------------------------------------------------------
class IpCheckStateData {
  const IpCheckStateData({
    this.loading = false,
    this.mode = IpCheckMode.proxy,
    this.report,
    this.error,
  });

  final bool loading;
  final IpCheckMode mode;
  final IpCheckReport? report;
  final String? error;

  IpCheckStateData copyWith({
    bool? loading,
    IpCheckMode? mode,
    IpCheckReport? report,
    String? error,
    bool clearError = false,
  }) {
    return IpCheckStateData(
      loading: loading ?? this.loading,
      mode: mode ?? this.mode,
      report: report ?? this.report,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class IpCheckNotifier extends StateNotifier<IpCheckStateData> {
  IpCheckNotifier(this._ref) : super(const IpCheckStateData());

  final Ref _ref;
  static const _service = IpCheckService();

  void setMode(IpCheckMode mode) {
    state = state.copyWith(mode: mode, clearError: true);
  }

  Future<void> runCheck({String? customIp}) async {
    final mode = state.mode;
    final conn = _ref.read(connectionProvider);
    final settings = _ref.read(settingsProvider);
    final useProxy = mode == IpCheckMode.proxy && conn.isConnected;

    state = state.copyWith(loading: true, clearError: true);
    try {
      final report = await _service.runCheck(
        useProxy: useProxy,
        mixedPort: settings.mixedPort,
        customIp: mode == IpCheckMode.custom ? customIp : null,
      );
      if (!mounted) return;
      state = state.copyWith(loading: false, report: report);
      if (_ref.read(settingsProvider).analyticsEnabled) {
        unawaited(_ref.read(analyticsClientProvider).capture(
          'ip_check_completed',
          properties: {
            'via_proxy': useProxy,
            'sources_ok': report.successSourceCount,
            'sources_total': report.sources.length,
            'risk_score': report.compositeRiskScore,
            'ip_type': report.ipType.name,
          },
        ));
      }
      if (useProxy && report.ipv4 != null) {
        _ref.read(logsProvider.notifier).add(
              'IP Check: ${report.ipv4} · ${report.displayLocation} · risk=${report.compositeRiskScore}/100 (${report.successSourceCount}/${report.sources.length} sources)',
            );
      }
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(loading: false, error: e.toString());
    }
  }
}

final ipCheckProvider =
    StateNotifierProvider<IpCheckNotifier, IpCheckStateData>((ref) {
  return IpCheckNotifier(ref);
});

// ---------------------------------------------------------------------------
// Survey Provider (PostHog-style feedback -> demand queue)
// ---------------------------------------------------------------------------
class SurveyStateData {
  const SurveyStateData({
    this.loading = false,
    this.activeSurvey,
    this.dismissed = false,
  });

  final bool loading;
  final SurveyDefinition? activeSurvey;
  final bool dismissed;

  SurveyStateData copyWith({
    bool? loading,
    SurveyDefinition? activeSurvey,
    bool clearSurvey = false,
    bool? dismissed,
  }) {
    return SurveyStateData(
      loading: loading ?? this.loading,
      activeSurvey: clearSurvey ? null : (activeSurvey ?? this.activeSurvey),
      dismissed: dismissed ?? this.dismissed,
    );
  }
}

class SurveyNotifier extends StateNotifier<SurveyStateData> {
  SurveyNotifier(this._ref) : super(const SurveyStateData());

  final Ref _ref;

  Future<void> loadActiveSurveys() async {
    state = state.copyWith(loading: true);
    final client = _ref.read(analyticsClientProvider);
    final surveys = await client.getActiveSurveys();
    final dismissedIds = await client.getDismissedSurveyIds();
    if (!mounted) return;
    if (surveys.isNotEmpty) {
      final first = surveys.first;
      state = SurveyStateData(
        loading: false,
        activeSurvey: first,
        dismissed: dismissedIds.contains(first.id),
      );
    } else {
      state = const SurveyStateData(loading: false);
    }
  }

  Future<void> dismissActive() async {
    final active = state.activeSurvey;
    state = state.copyWith(dismissed: true);
    if (active != null) {
      await _ref.read(analyticsClientProvider).dismissSurvey(active.id);
    }
  }

  Future<SurveySubmissionResult> submit({
    required SurveyDefinition survey,
    required List<Map<String, dynamic>> responses,
    String? title,
    String? priority,
  }) async {
    final client = _ref.read(analyticsClientProvider);
    final res = await client.submitSurveyResponse(
      survey: survey,
      responses: responses,
      title: title,
      priority: priority,
    );
    if (res.ok) {
      if (_ref.read(settingsProvider).analyticsEnabled) {
        unawaited(client.capture(
          'survey_submitted',
          properties: {
            'survey_id': survey.id,
            'demand_id': res.demandId,
            'priority': priority,
          },
        ));
      }
      if (state.activeSurvey?.id == survey.id) {
        await client.dismissSurvey(survey.id);
        if (mounted) state = state.copyWith(dismissed: true);
      }
    }
    return res;
  }
}

final surveyProvider =
    StateNotifierProvider<SurveyNotifier, SurveyStateData>((ref) {
  return SurveyNotifier(ref);
});

// ---------------------------------------------------------------------------
// Self-Update Provider (GitHub-backed: Git FF-pull + Win zip + Android APK)
// ---------------------------------------------------------------------------
class UpdateStateData {
  const UpdateStateData({
    this.checking = false,
    this.updating = false,
    this.bannerDismissed = false,
    this.downloadProgress,
    this.result,
    this.statusMessage,
  });

  final bool checking;
  final bool updating;
  final bool bannerDismissed;
  final double? downloadProgress;
  final UpdateCheckResult? result;
  final String? statusMessage;

  UpdateStateData copyWith({
    bool? checking,
    bool? updating,
    bool? bannerDismissed,
    double? downloadProgress,
    bool clearProgress = false,
    UpdateCheckResult? result,
    String? statusMessage,
    bool clearStatus = false,
  }) {
    return UpdateStateData(
      checking: checking ?? this.checking,
      updating: updating ?? this.updating,
      bannerDismissed: bannerDismissed ?? this.bannerDismissed,
      downloadProgress:
          clearProgress ? null : (downloadProgress ?? this.downloadProgress),
      result: result ?? this.result,
      statusMessage: clearStatus ? null : (statusMessage ?? this.statusMessage),
    );
  }
}

class UpdateNotifier extends StateNotifier<UpdateStateData> {
  UpdateNotifier(this._ref) : super(const UpdateStateData());

  final Ref _ref;
  static const _service = SelfUpdateService();
  static const _cooldownMs = 12 * 60 * 60 * 1000; // 12 hours

  Future<void> checkOnStartup() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final last = prefs.getInt(_lastUpdateCheckKey) ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - last < _cooldownMs) return;
      await check(silent: true);
    } catch (_) {}
  }

  void dismissBanner() {
    state = state.copyWith(bannerDismissed: true);
  }

  Future<void> check({bool silent = false, bool preferReleases = false}) async {
    if (!silent) {
      state = state.copyWith(checking: true, clearStatus: true, bannerDismissed: false);
    } else {
      state = state.copyWith(checking: true);
    }
    final res = await _service.checkForUpdates(preferReleases: preferReleases);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(
        _lastUpdateCheckKey,
        DateTime.now().millisecondsSinceEpoch,
      );
    } catch (_) {}
    if (!mounted) return;
    state = state.copyWith(checking: false, result: res);
    if (_ref.read(settingsProvider).analyticsEnabled && !silent) {
      unawaited(_ref.read(analyticsClientProvider).capture(
        'update_checked',
        properties: {
          'has_update': res.hasUpdate,
          'is_git_repo': res.isGitRepo,
          'prefer_releases': preferReleases,
          'remote_version': res.remoteVersion,
        },
      ));
    }
  }

  Future<void> checkReleases() => check(preferReleases: true);

  Future<void> launchStandaloneUpdater({bool force = false}) async {
    state = state.copyWith(updating: true, clearStatus: true, clearProgress: true);
    try {
      await _service.launchExternalWindowsUpdater(
        asset: state.result?.selectedAsset,
        force: force,
        exitApp: true,
        onBeforeExit: () async {
          await _ref.read(connectionProvider.notifier).disconnect();
        },
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        updating: false,
        clearProgress: true,
        statusMessage: e.toString(),
      );
    }
  }

  Future<void> openReleaseInBrowser(String url) async {
    try {
      await _service.openReleasePageInBrowser(url);
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(statusMessage: e.toString());
    }
  }

  Future<void> applyAndRestart() async {
    final res = state.result;
    if (res == null) return;
    state = state.copyWith(updating: true, clearStatus: true, clearProgress: true);
    try {
      if (res.isGitRepo) {
        final msg = await _service.applyGitUpdate(res);
        await _ref.read(connectionProvider.notifier).disconnect();
        if (!mounted) return;
        state = state.copyWith(updating: false, statusMessage: msg);
        await _service.relaunchCurrentApp();
        return;
      }

      final asset = res.selectedAsset;
      if (asset == null) {
        throw StateError('No installable release asset found for this platform.');
      }

      if (Platform.isAndroid) {
        await _service.downloadAndInstallAndroidRelease(
          asset,
          onProgress: (p) {
            if (mounted) state = state.copyWith(downloadProgress: p);
          },
        );
        if (mounted) {
          state = state.copyWith(
            updating: false,
            clearProgress: true,
            statusMessage: 'Installer launched.',
          );
        }
      } else if (Platform.isWindows) {
        await _service.downloadAndApplyWindowsRelease(
          asset,
          onBeforeExit: () async {
            await _ref.read(connectionProvider.notifier).disconnect();
          },
          onProgress: (p) {
            if (mounted) state = state.copyWith(downloadProgress: p);
          },
        );
      }
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        updating: false,
        clearProgress: true,
        statusMessage: e.toString(),
      );
    }
  }
}

final updateProvider =
    StateNotifierProvider<UpdateNotifier, UpdateStateData>((ref) {
  return UpdateNotifier(ref);
});
