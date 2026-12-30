import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sin_box_ui/features/config/services/singbox_config_generator.dart';
import 'package:sin_box_ui/features/profile/models/proxy_node.dart';
import 'package:sin_box_ui/features/profile/services/uri_parser.dart';
import 'package:sin_box_ui/features/routing/models/dns_config.dart';
import 'package:sin_box_ui/features/routing/models/route_rule.dart';
import 'package:sin_box_ui/features/settings/models/app_settings.dart';

void main() {
  ProxyNode buildDummyNode(String tag, {int port = 443}) {
    return ProxyUriParser.parseSingle(
      'vless://00000000-0000-0000-0000-000000000000@example.com:$port'
      '?security=reality&sni=www.example.org&fp=chrome&pbk=DUMMY&sid=1234&flow=xtls-rprx-vision#$tag',
    );
  }

  ProxyProfile buildDummyProfile({bool autoFailover = false}) {
    final n1 = buildDummyNode('NodeA', port: 443);
    final n2 = buildDummyNode('NodeB', port: 8443);
    return ProxyProfile(
      id: 'p1',
      name: 'Dummy',
      nodes: [n1, n2],
      selectedNodeId: n1.id,
      updatedAt: DateTime(2026, 1, 1),
      autoFailover: autoFailover,
      failoverIntervalSec: 45,
      failoverToleranceMs: 80,
      interruptExistingConnections: true,
    );
  }

  test('defaults autoFailover to false and keeps manual selector default', () {
    final profile = buildDummyProfile();
    expect(profile.autoFailover, isFalse);

    final config = SingBoxConfigGenerator.generate(
      profile: profile,
      settings: const AppSettings(serviceMode: ServiceMode.systemProxy),
      isAndroid: false,
    );

    final outbounds = (config['outbounds'] as List).cast<Map<String, dynamic>>();
    expect(outbounds.any((o) => o['type'] == 'block'), isFalse);
    expect(outbounds.any((o) => o['type'] == 'dns'), isFalse);
    expect(outbounds.any((o) => o['type'] == 'urltest'), isFalse);

    final proxySelector = outbounds.firstWhere((o) => o['tag'] == 'proxy');
    expect(proxySelector['default'], 'NodeA');

    final dnsServers = ((config['dns'] as Map)['servers'] as List)
        .cast<Map<String, dynamic>>();
    for (final s in dnsServers) {
      expect(s.containsKey('address'), isFalse);
      expect(s.containsKey('type'), isTrue);
    }

    final route = config['route'] as Map<String, dynamic>;
    expect(route['default_domain_resolver'], 'dns_direct');
    expect(route['auto_detect_interface'], isTrue);
  });

  test('generates urltest outbound when autoFailover is manually enabled', () {
    final profile = buildDummyProfile(autoFailover: true);
    final config = SingBoxConfigGenerator.generate(
      profile: profile,
      settings: const AppSettings(serviceMode: ServiceMode.systemProxy),
      isAndroid: false,
    );

    final outbounds = (config['outbounds'] as List).cast<Map<String, dynamic>>();
    final proxySelector = outbounds.firstWhere((o) => o['tag'] == 'proxy');
    expect(proxySelector['default'], 'auto');
    expect((proxySelector['outbounds'] as List), contains('auto'));

    final urltest = outbounds.firstWhere((o) => o['tag'] == 'auto');
    expect(urltest['type'], 'urltest');
    expect(urltest['interval'], '45s');
    expect(urltest['tolerance'], 80);
    expect(urltest['interrupt_exist_connections'], isTrue);
    expect(urltest['outbounds'], equals(['NodeA', 'NodeB']));
  });

  test('emits custom route rules, remote rule_set, and cross-group routing', () {
    final mainGroup = buildDummyProfile();
    final backupNode = buildDummyNode('BackupNode', port: 9443);
    final backupGroup = ProxyProfile(
      id: 'p_backup',
      name: 'BackupGroup',
      nodes: [backupNode],
      selectedNodeId: backupNode.id,
      updatedAt: DateTime(2026, 1, 1),
      autoFailover: true,
    );

    final settings = AppSettings(
      serviceMode: ServiceMode.systemProxy,
      routeRules: const [
        RouteRule(
          id: 'r1',
          name: 'LAN',
          matchType: RouteMatchType.ipIsPrivate,
          action: RouteRuleAction.direct,
        ),
        RouteRule(
          id: 'r2',
          name: 'Ads',
          matchType: RouteMatchType.domainKeyword,
          values: ['doubleclick'],
          action: RouteRuleAction.reject,
        ),
        RouteRule(
          id: 'r3',
          name: 'Ports',
          matchType: RouteMatchType.port,
          values: ['443', '8443'],
          action: RouteRuleAction.proxy,
        ),
        RouteRule(
          id: 'r4',
          name: 'WinProc',
          matchType: RouteMatchType.processName,
          values: ['chrome.exe'],
          action: RouteRuleAction.direct,
        ),
        RouteRule(
          id: 'r5',
          name: 'ToBackup',
          matchType: RouteMatchType.domainSuffix,
          values: ['backup.example'],
          action: RouteRuleAction.group,
          targetGroupId: 'p_backup',
        ),
        RouteRule(
          id: 'r6',
          name: 'GeoCN',
          matchType: RouteMatchType.ruleSet,
          ruleSetUrl: 'https://example.com/geosite-cn.srs',
          action: RouteRuleAction.direct,
        ),
      ],
    );

    final winCfg = SingBoxConfigGenerator.generate(
      profile: mainGroup,
      allProfiles: [mainGroup, backupGroup],
      settings: settings,
      isAndroid: false,
    );
    final winRoute = winCfg['route'] as Map<String, dynamic>;
    final winRules = (winRoute['rules'] as List).cast<Map<String, dynamic>>();
    expect(winRules.any((r) => r['ip_is_private'] == true), isTrue);
    expect(winRules.any((r) => r['action'] == 'reject'), isTrue);
    expect(winRules.any((r) => (r['port'] as List?)?.contains(443) == true), isTrue);
    expect(winRules.any((r) => (r['process_name'] as List?)?.contains('chrome.exe') == true), isTrue);
    expect((winRoute['rule_set'] as List).length, 1);

    final groupOut = (winCfg['outbounds'] as List)
        .cast<Map<String, dynamic>>()
        .firstWhere((o) => o['tag'].toString().startsWith('group-'));
    expect(groupOut['type'], 'urltest');

    // Android skips process_name rules and omits auto_detect_interface
    final androidCfg = SingBoxConfigGenerator.generate(
      profile: mainGroup,
      allProfiles: [mainGroup, backupGroup],
      settings: settings,
      isAndroid: true,
    );
    final androidRoute = androidCfg['route'] as Map<String, dynamic>;
    final androidRules =
        (androidRoute['rules'] as List).cast<Map<String, dynamic>>();
    expect(androidRoute.containsKey('auto_detect_interface'), isFalse);
    expect(androidRules.any((r) => r.containsKey('process_name')), isFalse);
  });

  test('adds TUN inbound on Windows VPN mode with custom stack and routing options', () {
    final winTun = SingBoxConfigGenerator.generate(
      profile: buildDummyProfile(),
      settings: const AppSettings(
        serviceMode: ServiceMode.vpn,
        tunStack: TunStack.gvisor,
        tunInterfaceName: 'my tun@01',
        tunAutoRoute: false,
        strictRoute: false,
        mtu: 1500,
        enableIpv6: true,
      ),
      isAndroid: false,
    );
    final winInbounds = (winTun['inbounds'] as List).cast<Map<String, dynamic>>();
    final tun = winInbounds.firstWhere((i) => i['type'] == 'tun');
    expect(tun['stack'], 'gvisor');
    expect(tun['interface_name'], 'mytun01');
    expect(tun['auto_route'], isFalse);
    expect(tun['strict_route'], isFalse);
    expect(tun['mtu'], 1500);
    expect(tun['endpoint_independent_nat'], isTrue);
    expect((tun['address'] as List), contains('fdfe:dcba:9876::1/126'));

    // Settings JSON round-trip preserves TUN fields
    const original = AppSettings(
      serviceMode: ServiceMode.vpn,
      tunStack: TunStack.system,
      tunInterfaceName: 'custom-tun',
      tunAutoRoute: false,
      strictRoute: true,
    );
    final restored = AppSettings.fromJson(original.toJson());
    expect(restored.tunStack, TunStack.system);
    expect(restored.tunInterfaceName, 'custom-tun');
    expect(restored.tunAutoRoute, isFalse);
    expect(restored.strictRoute, isTrue);

    final androidVpn = SingBoxConfigGenerator.generate(
      profile: buildDummyProfile(),
      settings: const AppSettings(serviceMode: ServiceMode.vpn),
      isAndroid: true,
    );
    final androidInbounds =
        (androidVpn['inbounds'] as List).cast<Map<String, dynamic>>();
    expect(androidInbounds.any((i) => i['type'] == 'tun'), isFalse);
  });

  test('emits native sing-box 1.14 separate DNS, Route rules, shared rule_set with zero deprecations', () async {
    final validDummyNode = ProxyUriParser.parseSingle(
      'vless://00000000-0000-0000-0000-000000000000@example.com:443'
      '?security=reality&sni=www.example.org&fp=chrome'
      '&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=1234&flow=xtls-rprx-vision#TestNode',
    );
    final profile = ProxyProfile(
      id: 'p_native',
      name: 'NativeTest',
      nodes: [validDummyNode],
      selectedNodeId: validDummyNode.id,
      updatedAt: DateTime(2026, 1, 1),
    );
    final settings = AppSettings(
      serviceMode: ServiceMode.systemProxy,
      dnsStrategy: DnsStrategy.preferIpv4,
      dnsFinal: 'dns_remote',
      defaultDomainResolver: 'dns_direct',
      routeFinal: 'proxy',
      dnsServers: const [
        DnsServerConfig(
          tag: 'dns_remote',
          type: DnsServerType.https,
          server: '1.1.1.1',
          path: '/dns-query',
          detour: 'proxy',
        ),
        DnsServerConfig(
          tag: 'dns_dot',
          type: DnsServerType.tls,
          server: 'dns.google',
          serverPort: 853,
          detour: 'proxy',
          domainResolver: 'dns_direct',
        ),
        DnsServerConfig(
          tag: 'dns_direct',
          type: DnsServerType.udp,
          server: '223.5.5.5',
        ),
        DnsServerConfig(
          tag: 'dns_local',
          type: DnsServerType.local,
        ),
      ],
      ruleSets: const [
        RuleSetConfig(
          tag: 'geosite-cn',
          url: 'https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs',
        ),
      ],
      dnsRules: const [
        DnsRule(
          id: 'd1',
          name: 'CN RuleSet DNS',
          matchType: DnsRuleMatchType.ruleSet,
          ruleSetTags: ['geosite-cn'],
          action: DnsRuleAction.route,
          serverTag: 'dns_direct',
        ),
        DnsRule(
          id: 'd2',
          name: 'Suppress HTTPS',
          matchType: DnsRuleMatchType.queryType,
          values: ['HTTPS', 'SVCB'],
          action: DnsRuleAction.predefined,
          rcode: 'NOERROR',
        ),
        DnsRule(
          id: 'd3',
          name: 'Reject Ad Regex',
          matchType: DnsRuleMatchType.domainRegex,
          values: [r'^ad\..*'],
          action: DnsRuleAction.reject,
        ),
      ],
      routeRules: const [
        RouteRule(
          id: 'rt1',
          name: 'LAN',
          matchType: RouteMatchType.ipIsPrivate,
          action: RouteRuleAction.direct,
        ),
        RouteRule(
          id: 'rt2',
          name: 'CN RuleSet Direct',
          matchType: RouteMatchType.ruleSet,
          ruleSetTags: ['geosite-cn'],
          action: RouteRuleAction.direct,
        ),
        RouteRule(
          id: 'rt3',
          name: 'Block QUIC Drop',
          matchType: RouteMatchType.protocol,
          values: ['quic'],
          action: RouteRuleAction.reject,
          rejectMethod: 'drop',
        ),
        RouteRule(
          id: 'rt4',
          name: 'Resolve Example',
          matchType: RouteMatchType.domainSuffix,
          values: ['example.com'],
          action: RouteRuleAction.resolve,
          resolveStrategy: 'prefer_ipv4',
        ),
      ],
    );

    final cfg = SingBoxConfigGenerator.generate(
      profile: profile,
      settings: settings,
      isAndroid: false,
    );

    final dns = cfg['dns'] as Map<String, dynamic>;
    expect(dns.containsKey('independent_cache'), isFalse);
    expect(dns['strategy'], 'prefer_ipv4');
    final dnsRules = (dns['rules'] as List).cast<Map<String, dynamic>>();
    expect(dnsRules.length, 3);
    for (final dr in dnsRules) {
      expect(dr.containsKey('strategy'), isFalse);
    }

    final route = cfg['route'] as Map<String, dynamic>;
    expect((route['rule_set'] as List).length, 1);
    expect(route['default_domain_resolver'], 'dns_direct');

    // Validate against real bundled sing-box.exe 1.14.12 when available
    final bin = File('assets/bin/windows/sing-box.exe');
    if (Platform.isWindows && await bin.exists()) {
      final tmp = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}sb_cfg_test_${DateTime.now().microsecondsSinceEpoch}.json',
      );
      await tmp.writeAsString(jsonEncode(cfg));
      try {
        final res = await Process.run(bin.path, ['check', '-c', tmp.path]);
        final combined = '${res.stderr}\n${res.stdout}'.trim();
        expect(res.exitCode, 0, reason: 'sing-box check failed: $combined');
        expect(combined.toUpperCase(), isNot(contains('WARN')));
        expect(combined.toUpperCase(), isNot(contains('FATAL')));
      } finally {
        if (await tmp.exists()) await tmp.delete();
      }
    }
  });
}
