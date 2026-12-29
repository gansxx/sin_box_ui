import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/config/app_build_info.dart';
import '../config/services/singbox_config_generator.dart';
import '../core/services/clash_api_client.dart';
import '../core/services/core_engine.dart';
import '../profile/models/proxy_node.dart';
import '../profile/services/uri_parser.dart';
import '../settings/models/app_settings.dart';
import '../update/services/self_update_service.dart';

const String _settingsKey = 'sin_box_ui_settings_v1';
const String _profilesKey = 'sin_box_ui_profiles_v1';
const String _activeProfileIdKey = 'sin_box_ui_active_profile_v1';

// Core Engine singleton
final coreEngineProvider = Provider<CoreEngine>((ref) {
  final engine = createPlatformCoreEngine();
  ref.onDispose(engine.dispose);
  return engine;
});

// Active bottom/rail navigation tab
final navIndexProvider = StateProvider<int>((ref) => 0);

// ---------------------------------------------------------------------------
// Settings Provider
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
}

final settingsProvider =
    StateNotifierProvider<SettingsNotifier, AppSettings>((ref) {
  return SettingsNotifier();
});

// ---------------------------------------------------------------------------
// Profiles Provider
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
      activeProfileId: clearActive ? null : (activeProfileId ?? this.activeProfileId),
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
            activeProfileId: activeId ?? (profiles.isNotEmpty ? profiles.first.id : null),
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

  Future<ProxyProfile> importInput(String rawInput, {String? customName}) async {
    final trimmed = rawInput.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Input is empty');
    }
    state = state.copyWith(busy: true);
    try {
      ProxyProfile profile;
      if ((trimmed.startsWith('http://') || trimmed.startsWith('https://')) &&
          !trimmed.contains('\n')) {
        profile = await ProxyUriParser.fetchSubscription(
          trimmed,
          customName: customName,
        );
      } else {
        final nodes = ProxyUriParser.parseInput(trimmed);
        final defaultName = customName?.trim().isNotEmpty == true
            ? customName!.trim()
            : (nodes.length == 1 ? nodes.first.tag : 'Imported (${nodes.length})');
        profile = ProxyProfile(
          id: 'prof_${DateTime.now().microsecondsSinceEpoch}',
          name: defaultName,
          nodes: nodes,
          selectedNodeId: nodes.first.id,
          updatedAt: DateTime.now(),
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
        selectedNodeId: fetched.nodes.any((n) => n.tag == target.selectedNode?.tag)
            ? fetched.nodes.firstWhere((n) => n.tag == target.selectedNode?.tag).id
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

  Future<void> updateNodeLatency(String profileId, String nodeId, int? latencyMs) async {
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
    this.errorMessage,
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
  final String? errorMessage;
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
    String? errorMessage,
    bool clearError = false,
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
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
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
  int _lastNativeTx = 0;
  int _lastNativeRx = 0;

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
      state = state.copyWith(
        status: next,
        connectedAt: now,
        elapsed: Duration.zero,
        clearError: true,
      );
      _startTimers();
    } else if (next == CoreConnectionState.disconnected) {
      _stopTimers();
      _lastNativeTx = 0;
      _lastNativeRx = 0;
      state = state.copyWith(
        status: next,
        clearConnectedAt: true,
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
    final downDelta = evt.rxBytes >= _lastNativeRx ? evt.rxBytes - _lastNativeRx : 0;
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
        // On Android VPN mode, prefer hev-socks5-tunnel stats if already flowing.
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
  }

  void _stopTimers() {
    _elapsedTimer?.cancel();
    _elapsedTimer = null;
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
    final profile = _ref.read(profilesProvider).activeProfile;
    if (profile == null || profile.nodes.isEmpty) {
      state = state.copyWith(
        status: CoreConnectionState.error,
        errorMessage: 'No active profile selected',
      );
      return;
    }

    final settings = _ref.read(settingsProvider);
    state = state.copyWith(
      status: CoreConnectionState.connecting,
      clearError: true,
      clearExitIp: true,
      clearLatency: true,
    );

    try {
      final configJson = SingBoxConfigGenerator.generateJson(
        profile: profile,
        settings: settings,
        isAndroid: Platform.isAndroid,
      );
      await _ref.read(coreEngineProvider).start(
            configJson: configJson,
            settings: settings,
          );
    } catch (e) {
      _ref.read(logsProvider.notifier).add('Connect failed: $e', level: 'error');
      state = state.copyWith(
        status: CoreConnectionState.error,
        errorMessage: e.toString(),
      );
    }
  }

  Future<void> disconnect() async {
    _stopTimers();
    await _ref.read(coreEngineProvider).stop();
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

  Future<void> switchNode(ProxyProfile profile, ProxyNode node) async {
    await _ref.read(profilesProvider.notifier).selectNode(profile.id, node.id);
    if (state.isConnected) {
      final settings = _ref.read(settingsProvider);
      try {
        await ClashApiClient(port: settings.clashApiPort)
            .selectProxy('proxy', node.tag);
        _ref.read(logsProvider.notifier).add('Switched active node -> ${node.tag}');
      } catch (_) {
        await connect();
      }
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
        delay = await ClashApiClient(port: settings.clashApiPort).testDelay(node.tag);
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
        _ref.read(logsProvider.notifier).add('IP check failed: ${result.error}', level: 'warn');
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
// Self-Update Provider (GitHub-backed)
// ---------------------------------------------------------------------------
class UpdateStateData {
  const UpdateStateData({
    this.checking = false,
    this.updating = false,
    this.result,
    this.statusMessage,
  });

  final bool checking;
  final bool updating;
  final UpdateCheckResult? result;
  final String? statusMessage;

  UpdateStateData copyWith({
    bool? checking,
    bool? updating,
    UpdateCheckResult? result,
    String? statusMessage,
    bool clearStatus = false,
  }) {
    return UpdateStateData(
      checking: checking ?? this.checking,
      updating: updating ?? this.updating,
      result: result ?? this.result,
      statusMessage: clearStatus ? null : (statusMessage ?? this.statusMessage),
    );
  }
}

class UpdateNotifier extends StateNotifier<UpdateStateData> {
  UpdateNotifier(this._ref) : super(const UpdateStateData());

  final Ref _ref;
  static const _service = SelfUpdateService();

  Future<void> check() async {
    state = state.copyWith(checking: true, clearStatus: true);
    final res = await _service.checkForUpdates();
    if (!mounted) return;
    state = state.copyWith(checking: false, result: res);
  }

  Future<void> applyAndRestart() async {
    final res = state.result;
    if (res == null || !res.isGitRepo) return;
    state = state.copyWith(updating: true, clearStatus: true);
    try {
      final msg = await _service.applyGitUpdate(res);
      await _ref.read(connectionProvider.notifier).disconnect();
      if (!mounted) return;
      state = state.copyWith(updating: false, statusMessage: msg);
      await _service.relaunchCurrentApp();
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(updating: false, statusMessage: e.toString());
    }
  }
}

final updateProvider =
    StateNotifierProvider<UpdateNotifier, UpdateStateData>((ref) {
  return UpdateNotifier(ref);
});
