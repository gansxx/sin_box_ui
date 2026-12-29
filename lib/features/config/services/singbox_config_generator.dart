import 'dart:convert';

import '../../profile/models/proxy_node.dart';
import '../../settings/models/app_settings.dart';

class SingBoxConfigGenerator {
  const SingBoxConfigGenerator._();

  /// Generates a sing-box 1.14.x compatible configuration map.
  ///
  /// Uses modern typed DNS servers (`type: udp` / `type: https`),
  /// `route.default_domain_resolver`, and rule actions (`sniff`, `hijack-dns`,
  /// `reject`) with no deprecated legacy `block`/`dns` outbounds.
  static Map<String, dynamic> generate({
    required ProxyProfile profile,
    required AppSettings settings,
    required bool isAndroid,
  }) {
    if (profile.nodes.isEmpty) {
      throw StateError('Profile has no proxy nodes');
    }

    final activeNode = profile.selectedNode ?? profile.nodes.first;
    final nodeOutbounds = <Map<String, dynamic>>[];
    final nodeTags = <String>[];
    final seenTags = <String>{};

    for (final node in profile.nodes) {
      var tag = node.tag.trim().isEmpty ? 'node' : node.tag.trim();
      if (tag == 'proxy' || tag == 'direct') {
        tag = '$tag-node';
      }
      var unique = tag;
      var suffix = 2;
      while (seenTags.contains(unique)) {
        unique = '$tag ($suffix)';
        suffix++;
      }
      seenTags.add(unique);

      final outbound = Map<String, dynamic>.from(node.outboundConfig)
        ..['tag'] = unique;
      nodeOutbounds.add(outbound);
      nodeTags.add(unique);
    }

    final activeIndex = profile.nodes.indexWhere((n) => n.id == activeNode.id);
    final defaultTag = activeIndex >= 0 ? nodeTags[activeIndex] : nodeTags.first;

    final dnsRemote = <String, dynamic>{
      'type': 'https',
      'tag': 'dns_remote',
      'server': settings.remoteDns.trim().isEmpty ? '1.1.1.1' : settings.remoteDns.trim(),
      if (settings.routingMode != RoutingMode.direct) 'detour': 'proxy',
    };

    final dnsDirect = <String, dynamic>{
      'type': 'udp',
      'tag': 'dns_direct',
      'server': settings.directDns.trim().isEmpty ? '223.5.5.5' : settings.directDns.trim(),
    };

    final inbounds = <Map<String, dynamic>>[
      {
        'type': 'mixed',
        'tag': 'mixed-in',
        'listen': '127.0.0.1',
        'listen_port': settings.mixedPort,
      },
    ];

    // On Windows, add a native TUN inbound when VPN/TUN mode is requested.
    // On Android, TUN traffic is bridged by VpnService + hev-socks5-tunnel to mixed-in.
    if (!isAndroid && settings.serviceMode == ServiceMode.vpn) {
      inbounds.add({
        'type': 'tun',
        'tag': 'tun-in',
        'interface_name': 'singbox-tun',
        'address': [
          '172.19.0.1/30',
          if (settings.enableIpv6) 'fdfe:dcba:9876::1/126',
        ],
        'mtu': settings.mtu,
        'auto_route': true,
        'strict_route': settings.strictRoute,
        'stack': 'system',
      });
    }

    final rules = <Map<String, dynamic>>[
      {'action': 'sniff'},
      {'protocol': 'dns', 'action': 'hijack-dns'},
      {'clash_mode': 'direct', 'outbound': 'direct'},
      {'clash_mode': 'global', 'outbound': 'proxy'},
    ];

    if (settings.bypassLan) {
      rules.add({'ip_is_private': true, 'outbound': 'direct'});
    }

    final directDomains = settings.customDirectDomains
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (directDomains.isNotEmpty) {
      rules.add({'domain_suffix': directDomains, 'outbound': 'direct'});
    }

    final blockDomains = settings.customBlockDomains
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (blockDomains.isNotEmpty) {
      rules.add({'domain_suffix': blockDomains, 'action': 'reject'});
    }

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
      'outbounds': [
        {
          'type': 'selector',
          'tag': 'proxy',
          'outbounds': [...nodeTags, 'direct'],
          'default': defaultTag,
        },
        ...nodeOutbounds,
        {
          'type': 'direct',
          'tag': 'direct',
        },
      ],
      'route': {
        'default_domain_resolver': 'dns_direct',
        if (!isAndroid) 'auto_detect_interface': true,
        'rules': rules,
        'final': settings.routingMode == RoutingMode.direct ? 'direct' : 'proxy',
      },
      'experimental': {
        'clash_api': {
          'external_controller': '127.0.0.1:${settings.clashApiPort}',
          'default_mode': settings.routingMode.name,
        },
      },
    };
  }

  static String generateJson({
    required ProxyProfile profile,
    required AppSettings settings,
    required bool isAndroid,
    bool pretty = true,
  }) {
    final map = generate(
      profile: profile,
      settings: settings,
      isAndroid: isAndroid,
    );
    return pretty
        ? const JsonEncoder.withIndent('  ').convert(map)
        : jsonEncode(map);
  }
}
