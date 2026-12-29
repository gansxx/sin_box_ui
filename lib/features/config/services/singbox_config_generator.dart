import 'dart:convert';

import '../../profile/models/proxy_node.dart';
import '../../routing/models/route_rule.dart';
import '../../settings/models/app_settings.dart';

class SingBoxConfigGenerator {
  const SingBoxConfigGenerator._();

  static String _sanitizeTagPart(String raw) {
    final cleaned = raw.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '_');
    final collapsed = cleaned.replaceAll(RegExp(r'_+'), '_');
    final trimmed = collapsed.replaceAll(RegExp(r'^_+|_+$'), '');
    if (trimmed.isEmpty) return 'group';
    return trimmed.length > 24 ? trimmed.substring(0, 24) : trimmed;
  }

  /// Generates a sing-box 1.14.x compatible configuration map.
  ///
  /// Uses modern typed DNS servers (`type: udp` / `type: https`),
  /// `route.default_domain_resolver`, and rule actions (`sniff`, `hijack-dns`,
  /// `reject`) with no deprecated legacy `block`/`dns` outbounds.
  ///
  /// Subscription group auto-failover (`urltest`) is strictly opt-in:
  /// it is only wired as the default route when `profile.autoFailover == true`.
  static Map<String, dynamic> generate({
    required ProxyProfile profile,
    List<ProxyProfile> allProfiles = const [],
    required AppSettings settings,
    required bool isAndroid,
  }) {
    if (profile.nodes.isEmpty) {
      throw StateError('Profile has no proxy nodes');
    }

    final activeNode = profile.selectedNode ?? profile.nodes.first;
    final outbounds = <Map<String, dynamic>>[];
    final nodeOutbounds = <Map<String, dynamic>>[];
    final seenTags = <String>{'proxy', 'direct', 'auto'};

    String allocateTag(String raw) {
      var base = raw.trim().isEmpty ? 'node' : raw.trim();
      if (base == 'proxy' || base == 'direct' || base == 'auto') {
        base = '$base-node';
      }
      var unique = base;
      var suffix = 2;
      while (seenTags.contains(unique)) {
        unique = '$base ($suffix)';
        suffix++;
      }
      seenTags.add(unique);
      return unique;
    }

    // 1. Emit active group's nodes
    final activeNodeTags = <String>[];
    for (final node in profile.nodes) {
      final unique = allocateTag(node.tag);
      final outbound = Map<String, dynamic>.from(node.outboundConfig)
        ..['tag'] = unique;
      nodeOutbounds.add(outbound);
      activeNodeTags.add(unique);
    }

    final activeIndex = profile.nodes.indexWhere((n) => n.id == activeNode.id);
    final defaultNodeTag =
        activeIndex >= 0 ? activeNodeTags[activeIndex] : activeNodeTags.first;

    // Group ID -> outbound tag mapping (active group always maps to 'proxy')
    final groupTagMap = <String, String>{profile.id: 'proxy'};

    // 2. Build active group selector (plus optional opt-in urltest failover)
    if (profile.autoFailover) {
      final intervalSec = profile.failoverIntervalSec.clamp(10, 3600);
      final toleranceMs = profile.failoverToleranceMs.clamp(0, 5000);
      final url = profile.failoverUrl.trim().isNotEmpty
          ? profile.failoverUrl.trim()
          : ProxyProfile.defaultFailoverUrl;

      outbounds.add({
        'type': 'selector',
        'tag': 'proxy',
        'outbounds': ['auto', ...activeNodeTags, 'direct'],
        'default': 'auto',
      });
      outbounds.add({
        'type': 'urltest',
        'tag': 'auto',
        'outbounds': activeNodeTags,
        'url': url,
        'interval': '${intervalSec}s',
        'tolerance': toleranceMs,
        'idle_timeout': '30m',
        'interrupt_exist_connections': profile.interruptExistingConnections,
      });
    } else {
      outbounds.add({
        'type': 'selector',
        'tag': 'proxy',
        'outbounds': [...activeNodeTags, 'direct'],
        'default': defaultNodeTag,
      });
    }

    // 3. Emit any additional subscription groups referenced by enabled RouteRules
    final referencedGroupIds = settings.routeRules
        .where((r) =>
            r.enabled &&
            r.action == RouteRuleAction.group &&
            r.targetGroupId != null &&
            r.targetGroupId!.isNotEmpty &&
            r.targetGroupId != profile.id)
        .map((r) => r.targetGroupId!)
        .toSet();

    for (final groupId in referencedGroupIds) {
      ProxyProfile? extraGroup;
      for (final p in allProfiles) {
        if (p.id == groupId && p.nodes.isNotEmpty) {
          extraGroup = p;
          break;
        }
      }
      if (extraGroup == null) continue;

      final groupTags = <String>[];
      for (final node in extraGroup.nodes) {
        final unique = allocateTag(node.tag);
        final outbound = Map<String, dynamic>.from(node.outboundConfig)
          ..['tag'] = unique;
        nodeOutbounds.add(outbound);
        groupTags.add(unique);
      }

      final groupOutboundTag = allocateTag('group-${_sanitizeTagPart(extraGroup.name)}');
      groupTagMap[extraGroup.id] = groupOutboundTag;

      if (extraGroup.autoFailover) {
        final intervalSec = extraGroup.failoverIntervalSec.clamp(10, 3600);
        final toleranceMs = extraGroup.failoverToleranceMs.clamp(0, 5000);
        final url = extraGroup.failoverUrl.trim().isNotEmpty
            ? extraGroup.failoverUrl.trim()
            : ProxyProfile.defaultFailoverUrl;
        outbounds.add({
          'type': 'urltest',
          'tag': groupOutboundTag,
          'outbounds': groupTags,
          'url': url,
          'interval': '${intervalSec}s',
          'tolerance': toleranceMs,
          'idle_timeout': '30m',
          'interrupt_exist_connections': extraGroup.interruptExistingConnections,
        });
      } else {
        final selIdx = extraGroup.nodes
            .indexWhere((n) => n.id == extraGroup!.selectedNodeId);
        final defTag = selIdx >= 0 ? groupTags[selIdx] : groupTags.first;
        outbounds.add({
          'type': 'selector',
          'tag': groupOutboundTag,
          'outbounds': [...groupTags, 'direct'],
          'default': defTag,
        });
      }
    }

    outbounds.addAll(nodeOutbounds);
    outbounds.add({
      'type': 'direct',
      'tag': 'direct',
    });

    // 4. DNS configuration (sing-box 1.14 typed servers)
    final dnsRemote = <String, dynamic>{
      'type': 'https',
      'tag': 'dns_remote',
      'server':
          settings.remoteDns.trim().isEmpty ? '1.1.1.1' : settings.remoteDns.trim(),
      if (settings.routingMode != RoutingMode.direct) 'detour': 'proxy',
    };

    final dnsDirect = <String, dynamic>{
      'type': 'udp',
      'tag': 'dns_direct',
      'server':
          settings.directDns.trim().isEmpty ? '223.5.5.5' : settings.directDns.trim(),
    };

    // 5. Inbounds
    final inbounds = <Map<String, dynamic>>[
      {
        'type': 'mixed',
        'tag': 'mixed-in',
        'listen': '127.0.0.1',
        'listen_port': settings.mixedPort,
      },
    ];

    if (!isAndroid && settings.serviceMode == ServiceMode.vpn) {
      final rawIfName = settings.tunInterfaceName.trim();
      final sanitizedIfName = rawIfName.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '');
      final interfaceName =
          sanitizedIfName.isNotEmpty ? sanitizedIfName : 'singbox-tun';
      inbounds.add({
        'type': 'tun',
        'tag': 'tun-in',
        'interface_name': interfaceName,
        'address': [
          '172.19.0.1/30',
          if (settings.enableIpv6) 'fdfe:dcba:9876::1/126',
        ],
        'mtu': settings.mtu,
        'auto_route': settings.tunAutoRoute,
        'strict_route': settings.strictRoute,
        'stack': settings.tunStack.name,
        'endpoint_independent_nat': true,
      });
    }

    // 6. Routing rules & remote rule-sets
    final rules = <Map<String, dynamic>>[
      {'action': 'sniff'},
      {'protocol': 'dns', 'action': 'hijack-dns'},
      {'clash_mode': 'direct', 'outbound': 'direct'},
      {'clash_mode': 'global', 'outbound': 'proxy'},
    ];
    final ruleSets = <Map<String, dynamic>>[];
    final seenRuleSetTags = <String>{};
    var hasPrivateIpRule = false;

    for (final rule in settings.routeRules) {
      if (!rule.enabled) continue;

      final clause = <String, dynamic>{};
      switch (rule.matchType) {
        case RouteMatchType.ipIsPrivate:
          hasPrivateIpRule = true;
          clause['ip_is_private'] = true;
        case RouteMatchType.domainSuffix:
          final vals = _cleanValues(rule.values);
          if (vals.isEmpty) continue;
          clause['domain_suffix'] = vals;
        case RouteMatchType.domain:
          final vals = _cleanValues(rule.values);
          if (vals.isEmpty) continue;
          clause['domain'] = vals;
        case RouteMatchType.domainKeyword:
          final vals = _cleanValues(rule.values);
          if (vals.isEmpty) continue;
          clause['domain_keyword'] = vals;
        case RouteMatchType.ipCidr:
          final vals = _cleanValues(rule.values);
          if (vals.isEmpty) continue;
          clause['ip_cidr'] = vals;
        case RouteMatchType.port:
          final ports = rule.values
              .map((e) => int.tryParse(e.trim()))
              .whereType<int>()
              .where((p) => p > 0 && p <= 65535)
              .toList();
          if (ports.isEmpty) continue;
          clause['port'] = ports;
        case RouteMatchType.protocol:
          final vals = _cleanValues(rule.values).map((e) => e.toLowerCase()).toList();
          if (vals.isEmpty) continue;
          clause['protocol'] = vals;
        case RouteMatchType.processName:
          if (isAndroid) continue;
          final vals = _cleanValues(rule.values);
          if (vals.isEmpty) continue;
          clause['process_name'] = vals;
        case RouteMatchType.ruleSet:
          final url = rule.ruleSetUrl?.trim() ?? '';
          if (url.isEmpty) continue;
          var rsTag = 'rs_${_sanitizeTagPart(rule.name.isNotEmpty ? rule.name : rule.id)}';
          var rsSuffix = 2;
          while (seenRuleSetTags.contains(rsTag)) {
            rsTag = 'rs_${_sanitizeTagPart(rule.id)}_$rsSuffix';
            rsSuffix++;
          }
          seenRuleSetTags.add(rsTag);
          ruleSets.add({
            'tag': rsTag,
            'type': 'remote',
            'format': 'binary',
            'url': url,
            'update_interval': '1d',
          });
          clause['rule_set'] = [rsTag];
      }

      switch (rule.action) {
        case RouteRuleAction.reject:
          clause['action'] = 'reject';
        case RouteRuleAction.direct:
          clause['outbound'] = 'direct';
        case RouteRuleAction.proxy:
          clause['outbound'] = 'proxy';
        case RouteRuleAction.group:
          clause['outbound'] = groupTagMap[rule.targetGroupId] ?? 'proxy';
      }

      rules.add(clause);
    }

    // Legacy fallback if routeRules has no explicit private IP rule
    if (!hasPrivateIpRule && settings.routeRules.isEmpty && settings.bypassLan) {
      rules.add({'ip_is_private': true, 'outbound': 'direct'});
    }

    final route = <String, dynamic>{
      'default_domain_resolver': 'dns_direct',
      if (!isAndroid) 'auto_detect_interface': true,
      if (ruleSets.isNotEmpty) 'rule_set': ruleSets,
      'rules': rules,
      'final': settings.routingMode == RoutingMode.direct ? 'direct' : 'proxy',
    };

    return {
      'log': {
        'level': settings.logLevel,
        'timestamp': true,
      },
      'dns': {
        'servers': [
          dnsRemote,
          dnsDirect,
        ],
        'final': settings.routingMode == RoutingMode.direct
            ? 'dns_direct'
            : 'dns_remote',
        'strategy': settings.enableIpv6 ? 'prefer_ipv4' : 'ipv4_only',
      },
      'inbounds': inbounds,
      'outbounds': outbounds,
      'route': route,
      'experimental': {
        'clash_api': {
          'external_controller': '127.0.0.1:${settings.clashApiPort}',
          'default_mode': settings.routingMode.name,
        },
      },
    };
  }

  static List<String> _cleanValues(List<String> values) =>
      values.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();

  static String generateJson({
    required ProxyProfile profile,
    List<ProxyProfile> allProfiles = const [],
    required AppSettings settings,
    required bool isAndroid,
    bool pretty = true,
  }) {
    final map = generate(
      profile: profile,
      allProfiles: allProfiles,
      settings: settings,
      isAndroid: isAndroid,
    );
    return pretty
        ? const JsonEncoder.withIndent('  ').convert(map)
        : jsonEncode(map);
  }
}
