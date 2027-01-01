import 'dart:convert';

import '../../profile/models/proxy_node.dart';
import '../../routing/models/dns_config.dart';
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

  static bool _isIpLiteral(String host) {
    final h = host.trim();
    if (h.isEmpty) return true;
    final ipv4 = RegExp(r'^\d{1,3}(\.\d{1,3}){3}$');
    if (ipv4.hasMatch(h)) return true;
    if (h.contains(':')) return true;
    return false;
  }

  /// Generates a sing-box 1.14.x compatible configuration map.
  ///
  /// Uses modern typed DNS servers (`type: https`/`udp`/`tcp`/`tls`/`quic`/`h3`/`local`),
  /// separate `dns.rules` and `route.rules`, shared `route.rule_set`,
  /// `route.default_domain_resolver`, and rule actions (`sniff`, `hijack-dns`,
  /// `reject`, `predefined`, `resolve`) with zero deprecated fields
  /// (no `independent_cache`, no per-rule `dns.rules[].strategy`).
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

    final activeRouteRules = settings.effectiveRouteRules;
    final activeRouteFinal = settings.effectiveRouteFinal;

    // 3. Emit any additional subscription groups referenced by enabled RouteRules
    final referencedGroupIds = activeRouteRules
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

      final groupOutboundTag =
          allocateTag('group-${_sanitizeTagPart(extraGroup.name)}');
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

    // 4. Shared Rule-Sets (deduplicated merge of settings.ruleSets + auto-resolved preset tags)
    final ruleSets = <Map<String, dynamic>>[];
    final ruleSetTags = <String>{};
    void addRemoteRuleSet(RuleSetConfig rs) {
      final tag = rs.tag.trim();
      final url = rs.url.trim();
      if (tag.isEmpty || url.isEmpty || ruleSetTags.contains(tag)) return;
      ruleSetTags.add(tag);
      ruleSets.add({
        'tag': tag,
        'type': 'remote',
        'format': rs.format == 'source' ? 'source' : 'binary',
        'url': url,
        if (settings.routingMode != RoutingMode.direct &&
            rs.downloadDetour == 'proxy')
          'download_detour': 'proxy',
        'update_interval':
            rs.updateInterval.trim().isEmpty ? '1d' : rs.updateInterval.trim(),
      });
    }

    for (final rs in settings.ruleSets) {
      addRemoteRuleSet(rs);
    }

    // Safety net: ensure any preset rule-set tag referenced by active rules is defined.
    final presetCatalog = RuleSetPresets.catalog(isZh: false);
    final referencedPresetTags = <String>{
      for (final r in activeRouteRules)
        if (r.enabled && r.matchType == RouteMatchType.ruleSet) ...r.ruleSetTags,
      for (final dr in settings.dnsRules)
        if (dr.enabled && dr.matchType == DnsRuleMatchType.ruleSet)
          ...dr.ruleSetTags,
    };
    for (final tag in referencedPresetTags) {
      if (ruleSetTags.contains(tag)) continue;
      final match = presetCatalog.where((c) => c.tag == tag.trim()).firstOrNull;
      if (match != null) {
        addRemoteRuleSet(match);
      }
    }

    // 5. DNS servers (sing-box 1.14 typed servers)
    final rawDnsServers = settings.effectiveDnsServers;
    final dnsServerTags = rawDnsServers
        .map((e) => e.tag.trim())
        .where((e) => e.isNotEmpty)
        .toSet();

    final dnsServers = <Map<String, dynamic>>[];
    final emittedDnsTags = <String>{};
    for (final srv in rawDnsServers) {
      final tag = srv.tag.trim();
      if (tag.isEmpty || emittedDnsTags.contains(tag)) continue;
      emittedDnsTags.add(tag);

      final map = <String, dynamic>{
        'type': srv.type.name,
        'tag': tag,
      };

      if (srv.type != DnsServerType.local) {
        final serverHost = srv.server.trim().isNotEmpty
            ? srv.server.trim()
            : (tag == 'dns_direct' ? '223.5.5.5' : '1.1.1.1');
        map['server'] = serverHost;
        if (srv.serverPort != null &&
            srv.serverPort! > 0 &&
            srv.serverPort! <= 65535) {
          map['server_port'] = srv.serverPort;
        }
        if ((srv.type == DnsServerType.https || srv.type == DnsServerType.h3) &&
            srv.path != null &&
            srv.path!.trim().isNotEmpty) {
          map['path'] = srv.path!.trim();
        }
        if (srv.detour != null &&
            srv.detour!.isNotEmpty &&
            srv.detour != 'direct' &&
            settings.routingMode != RoutingMode.direct) {
          if (seenTags.contains(srv.detour) || srv.detour == 'proxy') {
            map['detour'] = srv.detour;
          }
        }
        if (!_isIpLiteral(serverHost)) {
          final resolver = srv.domainResolver?.trim();
          if (resolver != null &&
              resolver.isNotEmpty &&
              resolver != tag &&
              dnsServerTags.contains(resolver)) {
            map['domain_resolver'] = resolver;
          } else if (tag != 'dns_direct' &&
              dnsServerTags.contains('dns_direct')) {
            map['domain_resolver'] = 'dns_direct';
          } else if (dnsServerTags.contains('dns_local')) {
            map['domain_resolver'] = 'dns_local';
          }
        }
      }
      dnsServers.add(map);
    }

    if (dnsServers.isEmpty) {
      dnsServers.add({
        'type': 'udp',
        'tag': 'dns_direct',
        'server': '223.5.5.5',
      });
      emittedDnsTags.add('dns_direct');
    }

    // 6. Routing rules (emitted before DNS rules so legacy ruleSetUrl entries are registered)
    final isWindowsTun = !isAndroid && settings.serviceMode == ServiceMode.vpn;
    final tailscaleCidrs = <String>[
      '100.64.0.0/10',
      if (settings.enableIpv6) 'fd7a:115c:a1e0::/48',
    ];
    final tunGatewayCidrs = <String>[
      '172.19.0.2/32',
      if (settings.enableIpv6) 'fdfe:dcba:9876::2/128',
    ];
    final rules = <Map<String, dynamic>>[
      {'action': 'sniff'},
      if (isWindowsTun)
        {'ip_cidr': tailscaleCidrs, 'outbound': 'direct'},
      {'protocol': 'dns', 'action': 'hijack-dns'},
      if (isWindowsTun)
        {
          'ip_cidr': tunGatewayCidrs,
          'action': 'reject',
          'method': 'drop',
        },
      {'clash_mode': 'direct', 'outbound': 'direct'},
      {'clash_mode': 'global', 'outbound': 'proxy'},
    ];
    var hasPrivateIpRule = false;

    for (final rule in activeRouteRules) {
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
        case RouteMatchType.domainRegex:
          final vals = _cleanValues(rule.values);
          if (vals.isEmpty) continue;
          clause['domain_regex'] = vals;
        case RouteMatchType.ipCidr:
          final vals = _cleanValues(rule.values);
          if (vals.isEmpty) continue;
          clause['ip_cidr'] = vals;
        case RouteMatchType.sourceIpCidr:
          final vals = _cleanValues(rule.values);
          if (vals.isEmpty) continue;
          clause['source_ip_cidr'] = vals;
        case RouteMatchType.port:
          final ports = rule.values
              .map((e) => int.tryParse(e.trim()))
              .whereType<int>()
              .where((p) => p > 0 && p <= 65535)
              .toList();
          if (ports.isEmpty) continue;
          clause['port'] = ports;
        case RouteMatchType.portRange:
          final vals = _cleanValues(rule.values);
          if (vals.isEmpty) continue;
          clause['port_range'] = vals;
        case RouteMatchType.network:
          final vals =
              _cleanValues(rule.values).map((e) => e.toLowerCase()).toList();
          if (vals.isEmpty) continue;
          clause['network'] = vals;
        case RouteMatchType.protocol:
          final vals =
              _cleanValues(rule.values).map((e) => e.toLowerCase()).toList();
          if (vals.isEmpty) continue;
          clause['protocol'] = vals;
        case RouteMatchType.processName:
          if (isAndroid) continue;
          final vals = _cleanValues(rule.values);
          if (vals.isEmpty) continue;
          clause['process_name'] = vals;
        case RouteMatchType.processPath:
          if (isAndroid) continue;
          final vals = _cleanValues(rule.values);
          if (vals.isEmpty) continue;
          clause['process_path'] = vals;
        case RouteMatchType.clashMode:
          final vals = _cleanValues(rule.values);
          if (vals.isEmpty) continue;
          clause['clash_mode'] = vals.first;
        case RouteMatchType.ruleSet:
          final refs = _cleanValues(rule.ruleSetTags)
              .where(ruleSetTags.contains)
              .toList();
          if (refs.isNotEmpty) {
            clause['rule_set'] = refs;
          } else {
            final url = rule.ruleSetUrl?.trim() ?? '';
            if (url.isEmpty) continue;
            var rsTag =
                'rs_${_sanitizeTagPart(rule.name.isNotEmpty ? rule.name : rule.id)}';
            var rsSuffix = 2;
            while (ruleSetTags.contains(rsTag)) {
              rsTag = 'rs_${_sanitizeTagPart(rule.id)}_$rsSuffix';
              rsSuffix++;
            }
            ruleSetTags.add(rsTag);
            ruleSets.add({
              'tag': rsTag,
              'type': 'remote',
              'format': 'binary',
              'url': url,
              'update_interval': '1d',
            });
            clause['rule_set'] = [rsTag];
          }
      }

      if (rule.invert) {
        clause['invert'] = true;
      }

      switch (rule.action) {
        case RouteRuleAction.reject:
          clause['action'] = 'reject';
          if (rule.rejectMethod == 'drop') {
            clause['method'] = 'drop';
          }
        case RouteRuleAction.direct:
          clause['outbound'] = 'direct';
        case RouteRuleAction.proxy:
          clause['outbound'] = 'proxy';
        case RouteRuleAction.group:
          clause['outbound'] = groupTagMap[rule.targetGroupId] ?? 'proxy';
        case RouteRuleAction.hijackDns:
          clause['action'] = 'hijack-dns';
        case RouteRuleAction.sniff:
          clause['action'] = 'sniff';
        case RouteRuleAction.resolve:
          clause['action'] = 'resolve';
          if (rule.resolveStrategy != null &&
              rule.resolveStrategy!.trim().isNotEmpty) {
            clause['strategy'] = rule.resolveStrategy!.trim();
          }
      }

      rules.add(clause);
    }

    if (!hasPrivateIpRule && activeRouteRules.isEmpty && settings.bypassLan) {
      rules.add({'ip_is_private': true, 'outbound': 'direct'});
    }

    // 7. DNS rules (separate from route.rules; NO per-rule `strategy` in sing-box 1.14)
    final dnsRules = <Map<String, dynamic>>[];
    for (final rule in settings.dnsRules) {
      if (!rule.enabled) continue;
      final clause = <String, dynamic>{};
      switch (rule.matchType) {
        case DnsRuleMatchType.domainSuffix:
          final vals = _cleanValues(rule.values);
          if (vals.isEmpty) continue;
          clause['domain_suffix'] = vals;
        case DnsRuleMatchType.domain:
          final vals = _cleanValues(rule.values);
          if (vals.isEmpty) continue;
          clause['domain'] = vals;
        case DnsRuleMatchType.domainKeyword:
          final vals = _cleanValues(rule.values);
          if (vals.isEmpty) continue;
          clause['domain_keyword'] = vals;
        case DnsRuleMatchType.domainRegex:
          final vals = _cleanValues(rule.values);
          if (vals.isEmpty) continue;
          clause['domain_regex'] = vals;
        case DnsRuleMatchType.ruleSet:
          final refs = _cleanValues(rule.ruleSetTags)
              .where(ruleSetTags.contains)
              .toList();
          if (refs.isEmpty) continue;
          clause['rule_set'] = refs;
        case DnsRuleMatchType.queryType:
          final vals =
              _cleanValues(rule.values).map((e) => e.toUpperCase()).toList();
          if (vals.isEmpty) continue;
          clause['query_type'] = vals;
        case DnsRuleMatchType.clashMode:
          final vals = _cleanValues(rule.values);
          if (vals.isEmpty) continue;
          clause['clash_mode'] = vals.first;
        case DnsRuleMatchType.ipIsPrivate:
          clause['ip_is_private'] = true;
      }

      if (rule.invert) clause['invert'] = true;
      if (rule.disableCache) clause['disable_cache'] = true;

      switch (rule.action) {
        case DnsRuleAction.route:
          final target = rule.serverTag?.trim();
          if (target == null ||
              target.isEmpty ||
              !emittedDnsTags.contains(target)) {
            continue;
          }
          clause['server'] = target;
        case DnsRuleAction.reject:
          clause['action'] = 'reject';
        case DnsRuleAction.predefined:
          clause['action'] = 'predefined';
          clause['rcode'] =
              (rule.rcode?.trim().isNotEmpty == true) ? rule.rcode!.trim() : 'NOERROR';
      }

      dnsRules.add(clause);
    }

    // 8. Inbounds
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
        'dns_mode': 'native',
        if (settings.tunAutoRoute) 'route_exclude_address': tailscaleCidrs,
        'stack': settings.tunStack.name,
        'endpoint_independent_nat': true,
      });
    }

    // Resolve final targets safely
    final effectiveDnsFinal = settings.routingMode == RoutingMode.direct
        ? (emittedDnsTags.contains('dns_direct')
            ? 'dns_direct'
            : emittedDnsTags.first)
        : (emittedDnsTags.contains(settings.dnsFinal)
            ? settings.dnsFinal
            : emittedDnsTags.first);

    final effectiveDefaultResolver =
        emittedDnsTags.contains(settings.defaultDomainResolver)
            ? settings.defaultDomainResolver
            : (emittedDnsTags.contains('dns_direct')
                ? 'dns_direct'
                : emittedDnsTags.first);

    final effectiveRouteFinal = settings.routingMode == RoutingMode.direct
        ? 'direct'
        : (activeRouteFinal == 'direct' ||
                activeRouteFinal == 'proxy' ||
                seenTags.contains(activeRouteFinal)
            ? activeRouteFinal
            : 'proxy');

    final dns = <String, dynamic>{
      'servers': dnsServers,
      if (dnsRules.isNotEmpty) 'rules': dnsRules,
      'final': effectiveDnsFinal,
      'strategy': settings.dnsStrategy.singBoxValue,
      if (settings.dnsDisableCache) 'disable_cache': true,
      if (settings.dnsReverseMapping) 'reverse_mapping': true,
    };

    final route = <String, dynamic>{
      'default_domain_resolver': effectiveDefaultResolver,
      if (!isAndroid && settings.autoDetectInterface)
        'auto_detect_interface': true,
      if (!isAndroid && settings.serviceMode == ServiceMode.vpn)
        'find_process': true,
      if (ruleSets.isNotEmpty) 'rule_set': ruleSets,
      'rules': rules,
      'final': effectiveRouteFinal,
    };

    return {
      'log': {
        'level': settings.logLevel,
        'timestamp': true,
      },
      'dns': dns,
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
