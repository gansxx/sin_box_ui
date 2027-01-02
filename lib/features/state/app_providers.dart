import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/config/app_build_info.dart';
import '../analytics/models/posthog_models.dart';
import '../analytics/services/posthog_analytics_client.dart';
import '../config/services/singbox_config_generator.dart';
import '../connections/services/domain_inspector_service.dart';
import '../core/services/clash_api_client.dart';
import '../core/services/core_engine.dart';
import '../core/services/windows_tun_helper.dart';
import '../ip_check/models/ip_check_models.dart';
import '../ip_check/services/ip_check_service.dart';
import '../logs/services/log_file_service.dart';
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
// Routes through the local mixed proxy when connected so cross-machine users in
// regions where workers.dev is blocked can still load and submit Surveys cleanly.
final analyticsClientProvider = Provider<PostHogAnalyticsClient>((ref) {
  return PostHogAnalyticsClient(
    localProxyPortResolver: () {
      try {
        final conn = ref.read(connectionProvider);
        if (!conn.isConnected) return null;
        return ref.read(settingsProvider).mixedPort;
      } catch (_) {
        return null;
      }
    },
  );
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

// Domain intelligence inspector (WHOIS/RDAP, DoH CDN analysis, Mainland ICP)
final domainInspectorProvider = Provider<DomainInspectorService>((ref) {
  return DomainInspectorService();
});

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

  Future<void> _mutateActiveRouteGroup(
    List<RouteRule> Function(List<RouteRule> current) transform,
  ) async {
    if (state.routeRuleGroups.isEmpty) {
      final nextRules = transform(state.routeRules);
      await update(state.copyWith(routeRules: nextRules));
      return;
    }
    final activeId =
        state.activeRouteGroup?.id ?? state.routeRuleGroups.first.id;
    RouteRuleGroup? updatedActive;
    final nextGroups = state.routeRuleGroups.map((g) {
      if (g.id != activeId) return g;
      final nextRules = transform(g.rules);
      updatedActive = g.copyWith(rules: nextRules);
      return updatedActive!;
    }).toList();
    await update(state.copyWith(
      routeRuleGroups: nextGroups,
      activeRouteGroupId: activeId,
      routeRules: updatedActive?.rules ?? state.routeRules,
      routeFinal: updatedActive?.routeFinal ?? state.routeFinal,
    ));
  }

  Future<void> selectRouteGroup(String groupId) async {
    final target =
        state.routeRuleGroups.where((g) => g.id == groupId).firstOrNull;
    if (target == null) return;
    await update(state.copyWith(
      activeRouteGroupId: target.id,
      routeRules: target.rules,
      routeFinal: target.routeFinal,
    ));
  }

  Future<void> addRouteGroup(RouteRuleGroup group, {bool select = true}) async {
    final nextGroups = [...state.routeRuleGroups, group];
    await update(state.copyWith(
      routeRuleGroups: nextGroups,
      activeRouteGroupId: select ? group.id : state.activeRouteGroupId,
      routeRules: select ? group.rules : state.routeRules,
      routeFinal: select ? group.routeFinal : state.routeFinal,
    ));
  }

  Future<void> updateRouteGroupMeta(
    String groupId, {
    required String name,
    String? description,
    String? routeFinal,
  }) async {
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) return;
    RouteRuleGroup? updatedTarget;
    final nextGroups = state.routeRuleGroups.map((g) {
      if (g.id != groupId) return g;
      updatedTarget = g.copyWith(
        name: trimmedName,
        description: description?.trim().isEmpty == true
            ? null
            : (description?.trim() ?? g.description),
        clearDescription: description != null && description.trim().isEmpty,
        routeFinal: routeFinal ?? g.routeFinal,
      );
      return updatedTarget!;
    }).toList();
    if (updatedTarget == null) return;
    final isActive = (state.activeRouteGroup?.id ?? '') == groupId;
    await update(state.copyWith(
      routeRuleGroups: nextGroups,
      routeFinal: isActive ? updatedTarget!.routeFinal : state.routeFinal,
    ));
  }

  Future<void> duplicateRouteGroup(String groupId) async {
    final source =
        state.routeRuleGroups.where((g) => g.id == groupId).firstOrNull;
    if (source == null) return;
    final now = DateTime.now().microsecondsSinceEpoch;
    final copy = RouteRuleGroup(
      id: 'rgrp_$now',
      name: '${source.name} (副本)',
      routeFinal: source.routeFinal,
      description: source.description,
      isBuiltin: false,
      rules: source.rules
          .asMap()
          .entries
          .map((e) => e.value.copyWith(id: 'rule_${now}_${e.key}'))
          .toList(),
    );
    await addRouteGroup(copy, select: true);
  }

  Future<void> deleteRouteGroup(String groupId) async {
    if (state.routeRuleGroups.length <= 1) return;
    final nextGroups =
        state.routeRuleGroups.where((g) => g.id != groupId).toList();
    if (nextGroups.length == state.routeRuleGroups.length) return;
    final nextActive = state.activeRouteGroupId == groupId
        ? nextGroups.first
        : (nextGroups
                .where((g) => g.id == state.activeRouteGroupId)
                .firstOrNull ??
            nextGroups.first);
    await update(state.copyWith(
      routeRuleGroups: nextGroups,
      activeRouteGroupId: nextActive.id,
      routeRules: nextActive.rules,
      routeFinal: nextActive.routeFinal,
    ));
  }

  Future<void> resetBypassCnGroup() async {
    final defBypass = RouteRulePresets.defaultBypassCnGroup();
    final existingIdx = state.routeRuleGroups
        .indexWhere((g) => g.id == RouteRulePresets.bypassCnGroupId);
    final nextGroups = [...state.routeRuleGroups];
    if (existingIdx >= 0) {
      nextGroups[existingIdx] = defBypass;
    } else {
      nextGroups.insert(0, defBypass);
    }
    final nextRuleSets = [...state.ruleSets];
    final tags = nextRuleSets.map((e) => e.tag).toSet();
    for (final rs in RuleSetPresets.defaultRuleSets()) {
      if (!tags.contains(rs.tag)) {
        nextRuleSets.add(rs);
        tags.add(rs.tag);
      }
    }
    await update(state.copyWith(
      routeRuleGroups: nextGroups,
      activeRouteGroupId: defBypass.id,
      routeRules: defBypass.rules,
      routeFinal: defBypass.routeFinal,
      ruleSets: nextRuleSets,
    ));
  }

  static const String icpDirectRuleId = 'custom_icp_direct_domains';

  static String normalizeRuleDomain(String raw) {
    var d = raw.trim().toLowerCase();
    while (d.startsWith('.')) {
      d = d.substring(1);
    }
    while (d.endsWith('.')) {
      d = d.substring(0, d.length - 1);
    }
    return d;
  }

  static bool domainMatchesSuffix(String target, String suffix) {
    return target == suffix || target.endsWith('.$suffix');
  }

  bool isDomainCoveredByActiveDirectRules(String domain) {
    final target = normalizeRuleDomain(domain);
    if (target.isEmpty) return false;
    for (final rule in state.effectiveRouteRules) {
      if (!rule.enabled || rule.invert || rule.action != RouteRuleAction.direct) {
        continue;
      }
      if (rule.matchType == RouteMatchType.domain) {
        if (rule.values.any((v) => normalizeRuleDomain(v) == target)) {
          return true;
        }
      } else if (rule.matchType == RouteMatchType.domainSuffix) {
        if (rule.values.any((v) {
          final norm = normalizeRuleDomain(v);
          return norm.isNotEmpty && domainMatchesSuffix(target, norm);
        })) {
          return true;
        }
      }
    }
    return false;
  }

  Future<
      ({
        bool added,
        bool alreadyCovered,
        String groupName,
        String ruleName,
        String normalizedDomain,
      })> addDirectDomainToActiveGroup(String domain) async {
    final normalized = normalizeRuleDomain(domain);
    final groupName = state.activeRouteGroup?.name ?? '当前规则集';
    const ruleName = 'ICP 备案直连域名';
    if (normalized.isEmpty || !normalized.contains('.')) {
      return (
        added: false,
        alreadyCovered: false,
        groupName: groupName,
        ruleName: ruleName,
        normalizedDomain: '',
      );
    }
    if (isDomainCoveredByActiveDirectRules(normalized)) {
      return (
        added: false,
        alreadyCovered: true,
        groupName: groupName,
        ruleName: ruleName,
        normalizedDomain: normalized,
      );
    }

    await _mutateActiveRouteGroup((current) {
      final list = [...current];
      final existingIdx = list.indexWhere(
        (r) =>
            r.id == icpDirectRuleId &&
            r.action == RouteRuleAction.direct &&
            r.matchType == RouteMatchType.domainSuffix,
      );
      if (existingIdx >= 0) {
        final existing = list[existingIdx];
        final values = [...existing.values];
        if (!values.any((v) => normalizeRuleDomain(v) == normalized)) {
          values.add(normalized);
        }
        list[existingIdx] = existing.copyWith(enabled: true, values: values);
      } else {
        final newRule = RouteRule(
          id: icpDirectRuleId,
          name: ruleName,
          enabled: true,
          matchType: RouteMatchType.domainSuffix,
          values: [normalized],
          action: RouteRuleAction.direct,
          remark: '由活跃连接 / 诊断 ICP 备案检测快捷加入',
        );
        final privateIdx = list.indexWhere(
          (r) => r.matchType == RouteMatchType.ipIsPrivate,
        );
        final insertIdx = privateIdx >= 0 ? privateIdx + 1 : 0;
        list.insert(insertIdx, newRule);
      }
      return list;
    });

    return (
      added: true,
      alreadyCovered: false,
      groupName: state.activeRouteGroup?.name ?? groupName,
      ruleName: ruleName,
      normalizedDomain: normalized,
    );
  }

  Future<({int addedCount, int skippedCount, String groupName})>
      addDirectDomainsToActiveGroup(Iterable<String> domains) async {
    final groupName = state.activeRouteGroup?.name ?? '当前规则集';
    const ruleName = 'ICP 备案直连域名';
    final toAdd = <String>[];
    var skipped = 0;
    final seen = <String>{};

    for (final raw in domains) {
      final norm = normalizeRuleDomain(raw);
      if (norm.isEmpty || !norm.contains('.') || !seen.add(norm)) {
        continue;
      }
      if (isDomainCoveredByActiveDirectRules(norm)) {
        skipped++;
      } else {
        toAdd.add(norm);
      }
    }

    if (toAdd.isEmpty) {
      return (addedCount: 0, skippedCount: skipped, groupName: groupName);
    }

    await _mutateActiveRouteGroup((current) {
      final list = [...current];
      final existingIdx = list.indexWhere(
        (r) =>
            r.id == icpDirectRuleId &&
            r.action == RouteRuleAction.direct &&
            r.matchType == RouteMatchType.domainSuffix,
      );
      if (existingIdx >= 0) {
        final existing = list[existingIdx];
        final values = [...existing.values];
        final existingNorm = values.map(normalizeRuleDomain).toSet();
        for (final d in toAdd) {
          if (existingNorm.add(d)) {
            values.add(d);
          }
        }
        list[existingIdx] = existing.copyWith(enabled: true, values: values);
      } else {
        final newRule = RouteRule(
          id: icpDirectRuleId,
          name: ruleName,
          enabled: true,
          matchType: RouteMatchType.domainSuffix,
          values: toAdd,
          action: RouteRuleAction.direct,
          remark: '由活跃连接 / 诊断 ICP 备案检测快捷加入',
        );
        final privateIdx = list.indexWhere(
          (r) => r.matchType == RouteMatchType.ipIsPrivate,
        );
        final insertIdx = privateIdx >= 0 ? privateIdx + 1 : 0;
        list.insert(insertIdx, newRule);
      }
      return list;
    });

    return (
      addedCount: toAdd.length,
      skippedCount: skipped,
      groupName: state.activeRouteGroup?.name ?? groupName,
    );
  }

  static const String customProcessDirectRuleId = 'custom_process_direct_rules';
  static const String customProcessProxyRuleId = 'custom_process_proxy_rules';

  Future<
      ({
        bool added,
        bool alreadyExists,
        String groupName,
        String processName,
      })> addProcessRuleToActiveGroup(
    String processName,
    RouteRuleAction action,
  ) async {
    final trimmed = processName.trim();
    final groupName = state.activeRouteGroup?.name ?? '当前规则集';
    if (trimmed.isEmpty ||
        (action != RouteRuleAction.direct &&
            action != RouteRuleAction.proxy)) {
      return (
        added: false,
        alreadyExists: false,
        groupName: groupName,
        processName: trimmed,
      );
    }
    final ruleId = action == RouteRuleAction.direct
        ? customProcessDirectRuleId
        : customProcessProxyRuleId;
    final ruleName =
        action == RouteRuleAction.direct ? '自定义进程直连' : '自定义进程代理';
    final lowerTarget = trimmed.toLowerCase();

    var alreadyExists = false;
    for (final r in state.effectiveRouteRules) {
      if (r.enabled &&
          !r.invert &&
          r.matchType == RouteMatchType.processName &&
          r.action == action &&
          r.values.any((v) => v.trim().toLowerCase() == lowerTarget)) {
        alreadyExists = true;
        break;
      }
    }
    if (alreadyExists) {
      return (
        added: false,
        alreadyExists: true,
        groupName: groupName,
        processName: trimmed,
      );
    }

    await _mutateActiveRouteGroup((current) {
      final list = [...current];
      final existingIdx = list.indexWhere(
        (r) =>
            r.id == ruleId &&
            r.matchType == RouteMatchType.processName &&
            r.action == action,
      );
      if (existingIdx >= 0) {
        final existing = list[existingIdx];
        final values = [...existing.values];
        if (!values.any((v) => v.trim().toLowerCase() == lowerTarget)) {
          values.add(trimmed);
        }
        list[existingIdx] = existing.copyWith(enabled: true, values: values);
      } else {
        final newRule = RouteRule(
          id: ruleId,
          name: ruleName,
          enabled: true,
          matchType: RouteMatchType.processName,
          values: [trimmed],
          action: action,
          remark: '由活跃连接快捷添加（TUN 模式生效）',
        );
        final privateIdx = list.indexWhere(
          (r) => r.matchType == RouteMatchType.ipIsPrivate,
        );
        final insertIdx = privateIdx >= 0 ? privateIdx + 1 : 0;
        list.insert(insertIdx, newRule);
      }
      return list;
    });

    return (
      added: true,
      alreadyExists: false,
      groupName: state.activeRouteGroup?.name ?? groupName,
      processName: trimmed,
    );
  }

  Future<void> addRouteRule(RouteRule rule) async {
    await _mutateActiveRouteGroup((list) => [...list, rule]);
  }

  Future<void> updateRouteRule(RouteRule rule) async {
    await _mutateActiveRouteGroup(
      (list) => list.map((r) => r.id == rule.id ? rule : r).toList(),
    );
  }

  Future<void> toggleRouteRule(String ruleId, bool enabled) async {
    await _mutateActiveRouteGroup(
      (list) => list
          .map((r) => r.id == ruleId ? r.copyWith(enabled: enabled) : r)
          .toList(),
    );
  }

  Future<void> deleteRouteRule(String ruleId) async {
    await _mutateActiveRouteGroup(
      (list) => list.where((r) => r.id != ruleId).toList(),
    );
  }

  Future<void> reorderRouteRules(int oldIndex, int newIndex) async {
    await _mutateActiveRouteGroup((current) {
      final list = [...current];
      if (oldIndex < 0 || oldIndex >= list.length) return list;
      if (newIndex > oldIndex) newIndex -= 1;
      final item = list.removeAt(oldIndex);
      list.insert(newIndex.clamp(0, list.length), item);
      return list;
    });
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
  ProfilesNotifier({Ref? ref})
      : _ref = ref,
        super(const ProfilesState()) {
    unawaited(_load());
  }

  final Ref? _ref;

  ({int? port, bool preferProxy}) _proxyHint() {
    final ref = _ref;
    if (ref == null) return (port: null, preferProxy: false);
    try {
      final conn = ref.read(connectionProvider);
      final settings = ref.read(settingsProvider);
      return (port: settings.mixedPort, preferProxy: conn.isConnected);
    } catch (_) {
      return (port: null, preferProxy: false);
    }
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
        final hint = _proxyHint();
        profile = (await ProxyUriParser.fetchSubscription(
          trimmed,
          customName: customName,
          localProxyPort: hint.port,
          preferProxy: hint.preferProxy,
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
      final hint = _proxyHint();
      final fetched = await ProxyUriParser.fetchSubscription(
        target.subscriptionUrl!,
        customName: target.name,
        localProxyPort: hint.port,
        preferProxy: hint.preferProxy,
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

  Future<void> updateProfileMeta(
    String profileId, {
    required String name,
    String? subscriptionUrl,
  }) async {
    final idx = state.profiles.indexWhere((p) => p.id == profileId);
    if (idx < 0) return;
    final trimmedName = name.trim();
    if (trimmedName.isEmpty) return;
    final target = state.profiles[idx];
    final trimmedUrl = subscriptionUrl?.trim();
    final updated = ProxyProfile(
      id: target.id,
      name: trimmedName,
      nodes: target.nodes,
      selectedNodeId: target.selectedNodeId,
      updatedAt: DateTime.now(),
      subscriptionUrl: subscriptionUrl == null
          ? target.subscriptionUrl
          : (trimmedUrl!.isEmpty ? null : trimmedUrl),
      uploadBytes: target.uploadBytes,
      downloadBytes: target.downloadBytes,
      totalBytes: target.totalBytes,
      expireTimestamp: target.expireTimestamp,
      autoFailover: target.autoFailover,
      failoverUrl: target.failoverUrl,
      failoverIntervalSec: target.failoverIntervalSec,
      failoverToleranceMs: target.failoverToleranceMs,
      interruptExistingConnections: target.interruptExistingConnections,
    );
    final list = [...state.profiles];
    list[idx] = updated;
    state = state.copyWith(profiles: list);
    await _persist();
  }

  Future<void> updateNodeInGroup(
    String profileId,
    ProxyNode updatedNode,
  ) async {
    final idx = state.profiles.indexWhere((p) => p.id == profileId);
    if (idx < 0) return;
    final target = state.profiles[idx];
    final otherTags = target.nodes
        .where((n) => n.id != updatedNode.id)
        .map((n) => n.tag)
        .toSet();
    var uniqueTag = updatedNode.tag.trim().isEmpty
        ? '${updatedNode.server}:${updatedNode.serverPort}'
        : updatedNode.tag.trim();
    if (uniqueTag == 'proxy' || uniqueTag == 'direct' || uniqueTag == 'auto') {
      uniqueTag = '$uniqueTag-node';
    }
    var base = uniqueTag;
    var suffix = 2;
    while (otherTags.contains(uniqueTag)) {
      uniqueTag = '$base ($suffix)';
      suffix++;
    }
    final ob = Map<String, dynamic>.from(updatedNode.outboundConfig)
      ..['tag'] = uniqueTag;
    final sanitizedNode = updatedNode.copyWith(tag: uniqueTag, outboundConfig: ob);
    final nextNodes = target.nodes
        .map((n) => n.id == updatedNode.id ? sanitizedNode : n)
        .toList();
    final list = [...state.profiles];
    list[idx] = target.copyWith(
      nodes: nextNodes,
      updatedAt: DateTime.now(),
    );
    state = state.copyWith(profiles: list);
    await _persist();
  }

  Future<void> addSingleNodeToGroup(String profileId, ProxyNode node) async {
    final idx = state.profiles.indexWhere((p) => p.id == profileId);
    if (idx < 0) return;
    final target = state.profiles[idx];
    final existingTags = target.nodes.map((n) => n.tag).toSet();
    var tag = node.tag.trim().isEmpty
        ? '${node.server}:${node.serverPort}'
        : node.tag.trim();
    if (tag == 'proxy' || tag == 'direct' || tag == 'auto') {
      tag = '$tag-node';
    }
    final base = tag;
    var suffix = 2;
    while (existingTags.contains(tag)) {
      tag = '$base ($suffix)';
      suffix++;
    }
    final ob = Map<String, dynamic>.from(node.outboundConfig)..['tag'] = tag;
    final prepared = node.copyWith(tag: tag, outboundConfig: ob);
    final list = [...state.profiles];
    list[idx] = target.copyWith(
      nodes: [...target.nodes, prepared],
      updatedAt: DateTime.now(),
    );
    state = state.copyWith(profiles: list);
    await _persist();
  }

  Future<void> duplicateNodeInGroup(String profileId, String nodeId) async {
    final idx = state.profiles.indexWhere((p) => p.id == profileId);
    if (idx < 0) return;
    final target = state.profiles[idx];
    final orig = target.nodes.where((n) => n.id == nodeId).firstOrNull;
    if (orig == null) return;
    final copy = orig.copyWith(
      id: 'node_${DateTime.now().microsecondsSinceEpoch}',
      tag: '${orig.tag} (副本)',
      outboundConfig: Map<String, dynamic>.from(orig.outboundConfig),
      clearLatency: true,
    );
    await addSingleNodeToGroup(profileId, copy);
  }

  Future<void> moveNodeToGroup(
    String fromProfileId,
    String nodeId,
    String toProfileId,
  ) async {
    if (fromProfileId == toProfileId) return;
    final fromIdx = state.profiles.indexWhere((p) => p.id == fromProfileId);
    final toIdx = state.profiles.indexWhere((p) => p.id == toProfileId);
    if (fromIdx < 0 || toIdx < 0) return;
    final fromGroup = state.profiles[fromIdx];
    final toGroup = state.profiles[toIdx];
    if (fromGroup.nodes.length <= 1) return;
    final node = fromGroup.nodes.where((n) => n.id == nodeId).firstOrNull;
    if (node == null) return;

    final remaining = fromGroup.nodes.where((n) => n.id != nodeId).toList();
    final nextFromSel = remaining.any((n) => n.id == fromGroup.selectedNodeId)
        ? fromGroup.selectedNodeId
        : remaining.first.id;

    final existingTags = toGroup.nodes.map((n) => n.tag).toSet();
    var tag = node.tag;
    var suffix = 2;
    while (existingTags.contains(tag)) {
      tag = '${node.tag} ($suffix)';
      suffix++;
    }
    final movedOb = Map<String, dynamic>.from(node.outboundConfig)..['tag'] = tag;
    final movedNode = node.copyWith(tag: tag, outboundConfig: movedOb);

    final list = [...state.profiles];
    list[fromIdx] = fromGroup.copyWith(
      nodes: remaining,
      selectedNodeId: nextFromSel,
      updatedAt: DateTime.now(),
    );
    list[toIdx] = toGroup.copyWith(
      nodes: [...toGroup.nodes, movedNode],
      updatedAt: DateTime.now(),
    );
    state = state.copyWith(profiles: list);
    await _persist();
  }

  Future<void> sortGroupNodes(
    String profileId, {
    required bool byLatency,
  }) async {
    final idx = state.profiles.indexWhere((p) => p.id == profileId);
    if (idx < 0) return;
    final target = state.profiles[idx];
    final sorted = [...target.nodes];
    if (byLatency) {
      sorted.sort((a, b) => (a.latencyMs ?? 999999).compareTo(b.latencyMs ?? 999999));
    } else {
      sorted.sort((a, b) => a.tag.toLowerCase().compareTo(b.tag.toLowerCase()));
    }
    final list = [...state.profiles];
    list[idx] = target.copyWith(nodes: sorted);
    state = state.copyWith(profiles: list);
    await _persist();
  }

  Future<int> refreshAllSubscriptions() async {
    var updatedCount = 0;
    final subs = state.profiles.where((p) => p.isSubscription).toList();
    for (final sub in subs) {
      try {
        await refreshSubscription(sub.id);
        updatedCount++;
      } catch (_) {}
    }
    return updatedCount;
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
  return ProfilesNotifier(ref: ref);
});

// ---------------------------------------------------------------------------
// Logs Provider (memory-bounded ring buffer with coalesced UI updates)
// ---------------------------------------------------------------------------
class LogsNotifier extends StateNotifier<List<CoreLogEntry>> {
  LogsNotifier(
    CoreEngine engine, {
    int initialMaxEntries = 500,
    Future<List<CoreLogEntry>> Function(int maxLines)? loadFromDisk,
  })  : _maxEntries = initialMaxEntries.clamp(100, 2000),
        _loadFromDisk = loadFromDisk,
        super(const []) {
    _sub = engine.logStream.listen(_enqueue);
  }

  static const Duration _flushInterval = Duration(milliseconds: 150);

  final ListQueue<CoreLogEntry> _ring = ListQueue<CoreLogEntry>();
  final Future<List<CoreLogEntry>> Function(int maxLines)? _loadFromDisk;
  int _maxEntries;
  Timer? _flushTimer;
  StreamSubscription<CoreLogEntry>? _sub;

  int get maxEntries => _maxEntries;

  void _trim() {
    while (_ring.length > _maxEntries) {
      _ring.removeFirst();
    }
  }

  void _emit() {
    if (!mounted) return;
    state = _ring.isEmpty
        ? const []
        : List<CoreLogEntry>.unmodifiable(_ring);
  }

  void _enqueue(CoreLogEntry entry) {
    if (!mounted) return;
    _ring.addLast(entry);
    _trim();
    _flushTimer ??= Timer(_flushInterval, () {
      _flushTimer = null;
      _emit();
    });
  }

  void setMaxEntries(int limit) {
    final clamped = limit.clamp(100, 2000);
    if (_maxEntries == clamped && _ring.length <= clamped) return;
    _maxEntries = clamped;
    _trim();
    _flushTimer?.cancel();
    _flushTimer = null;
    _emit();
  }

  void add(String message, {String level = 'info'}) {
    final clean = CoreLogEntry.sanitize(message).trim();
    if (clean.isEmpty || !mounted) return;
    _ring.addLast(
      CoreLogEntry(timestamp: DateTime.now(), level: level, message: clean),
    );
    _trim();
    _flushTimer?.cancel();
    _flushTimer = null;
    _emit();
  }

  void clear() {
    _flushTimer?.cancel();
    _flushTimer = null;
    _ring.clear();
    if (mounted) {
      state = const [];
    }
  }

  Future<int> refresh({bool reloadFromDiskIfEmpty = true}) async {
    _flushTimer?.cancel();
    _flushTimer = null;
    _trim();
    if (reloadFromDiskIfEmpty && _ring.isEmpty && _loadFromDisk != null) {
      try {
        final loaded = await _loadFromDisk(_maxEntries);
        if (!mounted) return 0;
        for (final entry in loaded) {
          _ring.addLast(entry);
        }
        _trim();
      } catch (_) {}
    }
    _emit();
    return _ring.length;
  }

  @override
  void dispose() {
    _flushTimer?.cancel();
    _flushTimer = null;
    _sub?.cancel();
    _ring.clear();
    super.dispose();
  }
}

final logsProvider = StateNotifierProvider<LogsNotifier, List<CoreLogEntry>>((ref) {
  final engine = ref.watch(coreEngineProvider);
  final initialSettings = ref.read(settingsProvider);
  if (engine is WindowsCoreEngine) {
    engine.setSaveLogsToFile(initialSettings.saveLogsToFile);
  }
  final notifier = LogsNotifier(
    engine,
    initialMaxEntries: initialSettings.maxLogEntries,
    loadFromDisk: (maxLines) =>
        LogFileService.readRecentEntries(maxLines: maxLines),
  );
  ref.listen<int>(
    settingsProvider.select((s) => s.maxLogEntries),
    (_, next) => notifier.setMaxEntries(next),
  );
  ref.listen<bool>(
    settingsProvider.select((s) => s.saveLogsToFile),
    (_, next) {
      if (engine is WindowsCoreEngine) {
        engine.setSaveLogsToFile(next);
      }
    },
  );
  return notifier;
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

class ConnectProbeResult {
  const ConnectProbeResult({
    required this.reachable,
    this.latencyMs,
    this.exitIp,
    this.error,
  });

  final bool reachable;
  final int? latencyMs;
  final String? exitIp;
  final String? error;
}

typedef ConnectProbeFn = Future<ConnectProbeResult> Function(
  AppSettings settings,
  String activeNodeTag,
);

Future<ConnectProbeResult> _defaultConnectProbe(
  AppSettings settings,
  String activeNodeTag,
) async {
  final api = ClashApiClient(port: settings.clashApiPort);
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
      clashDelay = await api.testDelay(activeNodeTag, timeoutMs: 5000);
    }(),
    () async {
      exitRes = await ClashApiClient.verifyExitIp(
        settings.mixedPort,
        timeout: const Duration(seconds: 6),
      );
    }(),
  ]);

  final bestLatency = clashDelay ?? exitRes?.latencyMs;
  final isReachable = (exitRes?.reachable ?? false) || clashDelay != null;
  return ConnectProbeResult(
    reachable: isReachable,
    latencyMs: bestLatency,
    exitIp: exitRes?.ip,
    error: isReachable ? null : (exitRes?.error ?? 'Proxy latency probe timed out'),
  );
}

final connectProbeProvider = Provider<ConnectProbeFn>(
  (ref) => _defaultConnectProbe,
);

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
    this.diagnosticPromptNonce = 0,
    this.diagnosticPromptReason,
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
  final int diagnosticPromptNonce;
  final String? diagnosticPromptReason;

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
    int? diagnosticPromptNonce,
    String? diagnosticPromptReason,
    bool clearDiagnosticPromptReason = false,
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
      diagnosticPromptNonce:
          diagnosticPromptNonce ?? this.diagnosticPromptNonce,
      diagnosticPromptReason: clearDiagnosticPromptReason
          ? null
          : (diagnosticPromptReason ?? this.diagnosticPromptReason),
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
  Timer? _tunProcessLogTimer;
  final Set<String> _seenTunConnIds = {};
  int _lastNativeTx = 0;
  int _lastNativeRx = 0;
  int _connectionEpoch = 0;
  bool _suppressDisconnectReset = false;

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
      // Keep status in `connecting` until auto latency test succeeds.
      _connectionEpoch++;
      final epoch = _connectionEpoch;
      state = state.copyWith(
        status: CoreConnectionState.connecting,
        connectivityStatus: ConnectivityStatus.checking,
        clearConnectivityMessage: true,
        clearError: true,
        testingDelay: true,
        testingIp: true,
      );
      _ref.read(configDirtyProvider.notifier).state = false;
      unawaited(
        _runPostConnectChecks(
          epoch: epoch,
          testAllGroupNodes: true,
          isInitialConnect: true,
        ),
      );
    } else if (next == CoreConnectionState.disconnected) {
      _connectionEpoch++;
      _stopTimers();
      _lastNativeTx = 0;
      _lastNativeRx = 0;
      if (_suppressDisconnectReset) {
        _suppressDisconnectReset = false;
        return;
      }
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
        testingDelay: false,
        testingIp: false,
      );
    } else if (next == CoreConnectionState.disconnecting &&
        _suppressDisconnectReset) {
      // Keep error state visible when tearing down after a failed latency probe.
      return;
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

    // In Windows TUN mode, poll Clash API /connections to log proxied program names.
    if (!Platform.isAndroid && settings.serviceMode == ServiceMode.vpn) {
      unawaited(_pollTunProxiedProcesses());
      _tunProcessLogTimer = Timer.periodic(
        const Duration(seconds: 2),
        (_) => unawaited(_pollTunProxiedProcesses()),
      );
    }
  }

  Future<void> _pollTunProxiedProcesses() async {
    if (!mounted || !state.isConnected) return;
    final settings = _ref.read(settingsProvider);
    if (Platform.isAndroid || settings.serviceMode != ServiceMode.vpn) return;
    try {
      final snap =
          await ClashApiClient(port: settings.clashApiPort).getConnections();
      if (!mounted || !state.isConnected) return;
      final logs = _ref.read(logsProvider.notifier);
      for (final c in snap.connections) {
        if (!c.isProxied || c.id.isEmpty) continue;
        if (_seenTunConnIds.contains(c.id)) continue;
        if (_seenTunConnIds.length >= 600) {
          _seenTunConnIds.remove(_seenTunConnIds.first);
        }
        _seenTunConnIds.add(c.id);
        final procName = c.process.isNotEmpty ? c.process : 'unknown';
        logs.add(
          '[TUN 代理] 程序: $procName | 目标: ${c.host} (${c.network}) | 通道: ${c.chains.join(' → ')}',
          level: 'info',
        );
      }
    } catch (_) {}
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
    _tunProcessLogTimer?.cancel();
    _tunProcessLogTimer = null;
    _seenTunConnIds.clear();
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
        testingDelay: false,
        testingIp: false,
        diagnosticPromptNonce: state.diagnosticPromptNonce + 1,
        diagnosticPromptReason: e.toString(),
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
    bool isInitialConnect = false,
  }) async {
    await Future<void>.delayed(const Duration(milliseconds: 250));
    if (!mounted || epoch != _connectionEpoch) return;
    if (isInitialConnect
        ? state.status != CoreConnectionState.connecting
        : !state.isConnected) {
      return;
    }

    final profile = _ref.read(profilesProvider).activeProfile;
    final activeNode = profile?.selectedNode;
    if (profile == null || activeNode == null) {
      if (isInitialConnect) {
        state = state.copyWith(
          status: CoreConnectionState.error,
          errorMessage: 'No active subscription group selected',
          testingDelay: false,
          testingIp: false,
        );
      }
      return;
    }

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

    final probe = await _ref.read(connectProbeProvider)(settings, activeTag);

    if (!mounted || epoch != _connectionEpoch) return;

    final now = DateTime.now();
    if (probe.reachable) {
      if (probe.latencyMs != null) {
        await profilesNotifier.updateNodeLatency(
          profile.id,
          activeNode.id,
          probe.latencyMs,
        );
      }

      final msg =
          'OK${probe.exitIp != null ? ' · ${probe.exitIp}' : ''}${probe.latencyMs != null ? ' · ${probe.latencyMs} ms' : ''}';

      state = state.copyWith(
        status: CoreConnectionState.connected,
        connectedAt: isInitialConnect ? now : state.connectedAt,
        elapsed: isInitialConnect ? Duration.zero : state.elapsed,
        latencyMs: probe.latencyMs,
        clearLatency: probe.latencyMs == null,
        exitIp: probe.exitIp ?? state.exitIp,
        connectivityStatus: ConnectivityStatus.reachable,
        connectivityMessage: msg,
        lastCheckedAt: now,
        testingDelay: false,
        testingIp: false,
        clearError: true,
      );

      if (isInitialConnect) {
        _startTimers();
      }

      _ref.read(logsProvider.notifier).add(
            'Auto connectivity check: REACHABLE ($msg)',
            level: 'info',
          );

      // Refresh remote Survey definition if not yet loaded (e.g. blocked before proxy).
      if (_ref.read(surveyProvider).activeSurvey == null) {
        unawaited(_ref.read(surveyProvider.notifier).loadActiveSurveys());
      }

      if (testAllGroupNodes && profile.nodes.length > 1) {
        await _testGroupNodesInBatches(profile, api, epoch);
      }
      return;
    }

    // Timeout / unreachable on auto latency check
    await profilesNotifier.updateNodeLatency(profile.id, activeNode.id, null);
    final detail = probe.error?.trim().isNotEmpty == true
        ? probe.error!.trim()
        : '节点无响应或网络超时';
    final failMsg = '连接延迟测试超时（连接失败）：$detail';
    final promptReason = '连接节点「${activeNode.tag}」时自动延迟测试超时，连接已中止。';

    _ref.read(logsProvider.notifier).add(
          'Auto latency check FAILED on connect: $failMsg',
          level: 'error',
        );

    if (isInitialConnect) {
      _suppressDisconnectReset = true;
      _stopTimers();
      try {
        await _ref.read(coreEngineProvider).stop();
      } catch (_) {}
      _suppressDisconnectReset = false;
      if (!mounted) return;
      state = state.copyWith(
        status: CoreConnectionState.error,
        clearConnectedAt: true,
        clearLatency: true,
        clearAutoSelected: true,
        clearProxySelected: true,
        connectivityStatus: ConnectivityStatus.unreachable,
        connectivityMessage: failMsg,
        errorMessage: failMsg,
        lastCheckedAt: now,
        testingDelay: false,
        testingIp: false,
        diagnosticPromptNonce: state.diagnosticPromptNonce + 1,
        diagnosticPromptReason: promptReason,
      );
    } else {
      state = state.copyWith(
        clearLatency: true,
        connectivityStatus: ConnectivityStatus.unreachable,
        connectivityMessage: failMsg,
        lastCheckedAt: now,
        testingDelay: false,
        testingIp: false,
        diagnosticPromptNonce: state.diagnosticPromptNonce + 1,
        diagnosticPromptReason: '切换至节点「${activeNode.tag}」后延迟测试超时。',
      );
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
    this.downloadDetail,
    this.result,
    this.statusMessage,
  });

  final bool checking;
  final bool updating;
  final bool bannerDismissed;
  final double? downloadProgress;
  final String? downloadDetail;
  final UpdateCheckResult? result;
  final String? statusMessage;

  UpdateStateData copyWith({
    bool? checking,
    bool? updating,
    bool? bannerDismissed,
    double? downloadProgress,
    bool clearProgress = false,
    String? downloadDetail,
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
      downloadDetail:
          clearProgress ? null : (downloadDetail ?? this.downloadDetail),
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
    final settings = _ref.read(settingsProvider);
    final isConnected = _ref.read(connectionProvider).isConnected;
    final res = await _service.checkForUpdates(
      preferReleases: preferReleases,
      localProxyPort: settings.mixedPort,
      preferProxy: isConnected,
    );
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
      final settings = _ref.read(settingsProvider);
      final isConnected = _ref.read(connectionProvider).isConnected;
      await _service.launchExternalWindowsUpdater(
        asset: state.result?.selectedAsset,
        remoteVersion: state.result?.remoteVersion,
        proxyUrl: isConnected ? 'http://127.0.0.1:${settings.mixedPort}' : null,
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
        final settings = _ref.read(settingsProvider);
        final isConnected = _ref.read(connectionProvider).isConnected;
        await _service.downloadAndApplyWindowsRelease(
          asset,
          localProxyPort: settings.mixedPort,
          preferProxy: isConnected,
          remoteVersion: res.remoteVersion,
          onBeforeExit: () async {
            await _ref.read(connectionProvider.notifier).disconnect();
          },
          onProgress: (p) {
            if (mounted) state = state.copyWith(downloadProgress: p);
          },
          onProgressDetail: (p, detail) {
            if (mounted) {
              state = state.copyWith(
                downloadProgress: p,
                downloadDetail: detail,
              );
            }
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
