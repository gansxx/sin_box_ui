import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sin_box_ui/features/config/services/singbox_config_generator.dart';
import 'package:sin_box_ui/features/core/services/clash_api_client.dart';
import 'package:sin_box_ui/features/core/services/core_engine.dart';
import 'package:sin_box_ui/features/diagnostics/diagnostics_service.dart';
import 'package:sin_box_ui/features/profile/models/proxy_node.dart';
import 'package:sin_box_ui/features/profile/services/uri_parser.dart';
import 'package:sin_box_ui/features/routing/models/route_rule.dart';
import 'package:sin_box_ui/features/settings/models/app_settings.dart';
import 'package:sin_box_ui/features/state/app_providers.dart';

class _MockEngine implements CoreEngine {
  final _state = StreamController<CoreConnectionState>.broadcast();
  final _logs = StreamController<CoreLogEntry>.broadcast();
  final _stats = StreamController<NativeStatsEvent>.broadcast();

  int startCalls = 0;
  int stopCalls = 0;

  @override
  Stream<CoreConnectionState> get stateStream => _state.stream;

  @override
  Stream<CoreLogEntry> get logStream => _logs.stream;

  @override
  Stream<NativeStatsEvent> get nativeStatsStream => _stats.stream;

  @override
  Future<String?> checkConfig(String configJson) async => null;

  @override
  Future<String> getCoreVersion() async => 'sing-box version 1.14.12';

  @override
  Future<void> start({
    required String configJson,
    required AppSettings settings,
  }) async {
    startCalls++;
    _state.add(CoreConnectionState.connected);
  }

  @override
  Future<void> stop() async {
    stopCalls++;
    _state.add(CoreConnectionState.disconnected);
  }

  @override
  void dispose() {
    _state.close();
    _logs.close();
    _stats.close();
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  ProxyNode makeNode(String tag, {int port = 443}) {
    return ProxyUriParser.parseSingle(
      'vless://00000000-0000-0000-0000-000000000000@example.com:$port'
      '?security=reality&sni=www.example.org&fp=chrome'
      '&pbk=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA&sid=1234&flow=xtls-rprx-vision#$tag',
    );
  }

  group('Route Rule Groups & Default Bypass CN', () {
    test('defaults to Bypass CN group with LAN + CN domains + geosite/geoip rule_sets', () async {
      final defaults = AppSettings.defaults();
      expect(defaults.routeRuleGroups.length, greaterThanOrEqualTo(3));
      expect(defaults.activeRouteGroupId, RouteRulePresets.bypassCnGroupId);
      final active = defaults.activeRouteGroup!;
      expect(active.name, contains('绕过大陆'));
      expect(active.routeFinal, 'proxy');
      expect(defaults.ruleSets.map((e) => e.tag), containsAll(['geosite-cn', 'geoip-cn']));

      final node = makeNode('HK-1');
      final profile = ProxyProfile(
        id: 'p1',
        name: 'TestGroup',
        nodes: [node],
        selectedNodeId: node.id,
        updatedAt: DateTime(2026, 1, 1),
      );
      final cfg = SingBoxConfigGenerator.generate(
        profile: profile,
        settings: defaults,
        isAndroid: false,
      );

      final logCfg = cfg['log'] as Map<String, dynamic>;
      expect(logCfg.containsKey('disable_color'), isFalse);

      final routeCfg = cfg['route'] as Map<String, dynamic>;
      final ruleSetTags = (routeCfg['rule_set'] as List)
          .cast<Map<String, dynamic>>()
          .map((e) => e['tag'])
          .toList();
      expect(ruleSetTags, containsAll(['geosite-cn', 'geoip-cn']));
      expect(routeCfg['final'], 'proxy');

      // Verify against real bundled sing-box.exe when available
      final bin = File('assets/bin/windows/sing-box.exe');
      if (Platform.isWindows && await bin.exists()) {
        final tmp = File(
          '${Directory.systemTemp.path}${Platform.pathSeparator}sb_bypass_cn_${DateTime.now().microsecondsSinceEpoch}.json',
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

    test('switching active route group changes generated sing-box config', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      await container
          .read(settingsProvider.notifier)
          .selectRouteGroup(RouteRulePresets.whitelistOverseasGroupId);
      final settings = container.read(settingsProvider);
      expect(settings.activeRouteGroupId, RouteRulePresets.whitelistOverseasGroupId);
      expect(settings.effectiveRouteFinal, 'direct');

      final node = makeNode('US-1');
      final profile = ProxyProfile(
        id: 'p1',
        name: 'TestGroup',
        nodes: [node],
        selectedNodeId: node.id,
        updatedAt: DateTime(2026, 1, 1),
      );
      final cfg = SingBoxConfigGenerator.generate(
        profile: profile,
        settings: settings,
        isAndroid: false,
      );
      final routeCfg = cfg['route'] as Map<String, dynamic>;
      expect(routeCfg['final'], 'direct');
    });

    test('legacy settings without routeRuleGroups migrate cleanly to Bypass CN default', () {
      final legacy = AppSettings.fromJson({
        'serviceMode': 'systemProxy',
        'routeRules': [
          {
            'id': RouteRulePresets.bypassLanId,
            'name': 'Bypass LAN / Private IPs',
            'enabled': true,
            'matchType': 'ipIsPrivate',
            'values': [],
            'action': 'direct',
          },
        ],
      });
      expect(legacy.activeRouteGroupId, RouteRulePresets.bypassCnGroupId);
      expect(legacy.routeRuleGroups.length, greaterThanOrEqualTo(3));
      expect(legacy.ruleSets.map((e) => e.tag), containsAll(['geosite-cn', 'geoip-cn']));
    });
  });

  group('ProfilesNotifier Single-Node CRUD & Tree Management', () {
    test('edit, duplicate, move node across groups, and rename group', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(profilesProvider.notifier);

      final uriA =
          'vless://00000000-0000-0000-0000-000000000000@a.example.com:443?security=tls#Alpha\n'
          'vless://00000000-0000-0000-0000-000000000000@b.example.com:443?security=tls#Beta';
      final uriB =
          'vless://00000000-0000-0000-0000-000000000000@c.example.com:443?security=tls#Gamma';

      final g1 = await notifier.importInput(uriA, customName: 'Group1');
      final g2 = await notifier.importInput(uriB, customName: 'Group2');

      // Update group meta
      await notifier.updateProfileMeta(g1.id, name: 'Main-Group');
      expect(
        container.read(profilesProvider).profiles.firstWhere((p) => p.id == g1.id).name,
        'Main-Group',
      );

      // Edit single node inside group
      final firstNode = g1.nodes.first;
      final edited = firstNode.copyWith(
        tag: 'Alpha-Renamed',
        server: 'new.example.com',
        serverPort: 8443,
        outboundConfig: {
          ...firstNode.outboundConfig,
          'tag': 'Alpha-Renamed',
          'server': 'new.example.com',
          'server_port': 8443,
        },
      );
      await notifier.updateNodeInGroup(g1.id, edited);
      final afterEdit = container
          .read(profilesProvider)
          .profiles
          .firstWhere((p) => p.id == g1.id)
          .nodes
          .firstWhere((n) => n.id == firstNode.id);
      expect(afterEdit.tag, 'Alpha-Renamed');
      expect(afterEdit.server, 'new.example.com');
      expect(afterEdit.serverPort, 8443);

      // Duplicate node
      await notifier.duplicateNodeInGroup(g1.id, firstNode.id);
      expect(
        container
            .read(profilesProvider)
            .profiles
            .firstWhere((p) => p.id == g1.id)
            .nodes
            .length,
        3,
      );

      // Move node to Group2
      await notifier.moveNodeToGroup(g1.id, firstNode.id, g2.id);
      final state = container.read(profilesProvider);
      expect(state.profiles.firstWhere((p) => p.id == g1.id).nodes.length, 2);
      expect(state.profiles.firstWhere((p) => p.id == g2.id).nodes.length, 2);
    });
  });

  group('Auto Latency Probe on Connect', () {
    test('marks connected with latencyMs when probe succeeds', () async {
      final engine = _MockEngine();
      final container = ProviderContainer(
        overrides: [
          coreEngineProvider.overrideWithValue(engine),
          connectProbeProvider.overrideWithValue(
            (settings, tag) async => const ConnectProbeResult(
              reachable: true,
              latencyMs: 128,
              exitIp: '203.0.113.10',
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(profilesProvider.notifier).importInput(
            'vless://00000000-0000-0000-0000-000000000000@example.com:443?security=tls#TestHK',
            customName: 'HK',
          );

      await container.read(connectionProvider.notifier).connect();
      await Future<void>.delayed(const Duration(milliseconds: 450));

      final conn = container.read(connectionProvider);
      expect(conn.status, CoreConnectionState.connected);
      expect(conn.latencyMs, 128);
      expect(conn.exitIp, '203.0.113.10');
      expect(conn.diagnosticPromptNonce, 0);
      expect(engine.stopCalls, 0);
    });

    test('fails connection, stops core, and triggers diagnostic prompt on timeout', () async {
      final engine = _MockEngine();
      final container = ProviderContainer(
        overrides: [
          coreEngineProvider.overrideWithValue(engine),
          connectProbeProvider.overrideWithValue(
            (settings, tag) async => const ConnectProbeResult(
              reachable: false,
              error: 'timed out after 5000ms',
            ),
          ),
        ],
      );
      addTearDown(container.dispose);

      await container.read(profilesProvider.notifier).importInput(
            'vless://00000000-0000-0000-0000-000000000000@example.com:443?security=tls#DeadNode',
            customName: 'Dead',
          );

      await container.read(connectionProvider.notifier).connect();
      await Future<void>.delayed(const Duration(milliseconds: 450));

      final conn = container.read(connectionProvider);
      expect(conn.status, CoreConnectionState.error);
      expect(conn.errorMessage, contains('超时'));
      expect(conn.diagnosticPromptNonce, 1);
      expect(conn.diagnosticPromptReason, contains('DeadNode'));
      expect(engine.stopCalls, greaterThanOrEqualTo(1));
    });
  });

  group('Simplified 3-Type / 3-Action Route Rules, TUN Process & User Diagnostics', () {
    test('exposes exactly 3 editable match types with examples and 3 actions', () {
      expect(
        RouteMatchType.editableTypes,
        equals([
          RouteMatchType.domainSuffix,
          RouteMatchType.ipCidr,
          RouteMatchType.processName,
        ]),
      );
      for (final t in RouteMatchType.editableTypes) {
        expect(t.exampleChips, isNotEmpty);
        expect(t.exampleHint(isZh: true), isNotEmpty);
        expect(t.helperText(isZh: true), isNotEmpty);
      }
      expect(
        RouteRuleAction.editableActions,
        equals([
          RouteRuleAction.proxy,
          RouteRuleAction.direct,
          RouteRuleAction.reject,
        ]),
      );
      final presets = RouteRulePresets.catalog(isZh: true);
      expect(presets, isNotEmpty);
      for (final p in presets) {
        expect(RouteMatchType.editableTypes, contains(p.matchType));
        expect(RouteRuleAction.editableActions, contains(p.action));
      }
    });

    test('emits route.find_process in Windows TUN mode and passes sing-box check', () async {
      final node = makeNode('HK-TUN');
      final profile = ProxyProfile(
        id: 'p_tun',
        name: 'TUN',
        nodes: [node],
        selectedNodeId: node.id,
        updatedAt: DateTime(2026, 1, 1),
      );
      final tunWin = SingBoxConfigGenerator.generate(
        profile: profile,
        settings: const AppSettings(serviceMode: ServiceMode.vpn),
        isAndroid: false,
      );
      expect((tunWin['route'] as Map)['find_process'], isTrue);

      final sysWin = SingBoxConfigGenerator.generate(
        profile: profile,
        settings: const AppSettings(serviceMode: ServiceMode.systemProxy),
        isAndroid: false,
      );
      expect((sysWin['route'] as Map).containsKey('find_process'), isFalse);

      final tunAndroid = SingBoxConfigGenerator.generate(
        profile: profile,
        settings: const AppSettings(serviceMode: ServiceMode.vpn),
        isAndroid: true,
      );
      expect((tunAndroid['route'] as Map).containsKey('find_process'), isFalse);

      final bin = File('assets/bin/windows/sing-box.exe');
      if (Platform.isWindows && await bin.exists()) {
        final tmp = File(
          '${Directory.systemTemp.path}${Platform.pathSeparator}sb_tun_fp_${DateTime.now().microsecondsSinceEpoch}.json',
        );
        await tmp.writeAsString(jsonEncode(tunWin));
        try {
          final res = await Process.run(bin.path, ['check', '-c', tmp.path]);
          expect(res.exitCode, 0, reason: '${res.stderr}\n${res.stdout}');
        } finally {
          if (await tmp.exists()) await tmp.delete();
        }
      }
    });

    test('ActiveConnection parses process name from processPath and detects proxied state', () {
      final proxied = ActiveConnection.fromJson({
        'id': 'c1',
        'metadata': {
          'host': 'github.com',
          'destinationPort': '443',
          'network': 'tcp',
          'processPath': r'C:\Program Files\Google\Chrome\Application\chrome.exe',
        },
        'chains': ['proxy', 'HK-1'],
        'upload': 100,
        'download': 200,
      });
      expect(proxied.process, 'chrome.exe');
      expect(proxied.isProxied, isTrue);

      final direct = ActiveConnection.fromJson({
        'id': 'c2',
        'metadata': {
          'host': 'baidu.com',
          'destinationPort': '443',
          'network': 'tcp',
          'process': 'curl.exe',
        },
        'chains': ['direct'],
      });
      expect(direct.process, 'curl.exe');
      expect(direct.isProxied, isFalse);
    });

    test('UserDiagnosticSummary maps raw report into 5 plain-language stages', () {
      final healthy = DiagnosticReport(
        tool: 'debug.exe',
        version: '1.4.1',
        generatedAt: '2027-01-01T00:00:00Z',
        source: 'debug.exe',
        host: const DiagnosticHostSnapshot(isAdmin: true, hasSingBoxExe: true),
        passCount: 4,
        warnCount: 0,
        failCount: 0,
        infoCount: 0,
        rawJson: '{}',
        checks: const [
          DiagnosticCheckItem(
            id: 'config_check',
            title: 'Config',
            category: 'Core',
            severity: 'PASS',
            durationMs: 12,
            summary: 'ok',
          ),
          DiagnosticCheckItem(
            id: 'dns_cn',
            title: 'DNS',
            category: 'DNS',
            severity: 'PASS',
            durationMs: 20,
            summary: 'ok',
          ),
          DiagnosticCheckItem(
            id: 'proxy_connectivity',
            title: 'Proxy',
            category: 'Proxy',
            severity: 'PASS',
            durationMs: 110,
            summary: 'ok',
          ),
          DiagnosticCheckItem(
            id: 'env_check',
            title: 'Host',
            category: 'System',
            severity: 'PASS',
            durationMs: 5,
            summary: 'ok',
          ),
        ],
      );
      final okSummary = UserDiagnosticSummary.fromReport(
        healthy,
        isZh: true,
        isConnected: true,
      );
      expect(okSummary.stages.length, 5);
      expect(okSummary.overallStatus, DiagnosticStageStatus.ok);
      expect(okSummary.headline, contains('一切正常'));

      final failedProxy = DiagnosticReport(
        tool: 'built-in',
        version: '1.4.1',
        generatedAt: '2027-01-01T00:00:00Z',
        source: 'built-in',
        host: const DiagnosticHostSnapshot(),
        passCount: 1,
        warnCount: 0,
        failCount: 1,
        infoCount: 0,
        rawJson: '{}',
        checks: const [
          DiagnosticCheckItem(
            id: 'proxy_connectivity',
            title: 'Proxy',
            category: 'Proxy',
            severity: 'FAIL',
            durationMs: 6000,
            summary: 'timed out',
            recommendations: ['切换其他可用节点'],
          ),
        ],
      );
      final failSummary = UserDiagnosticSummary.fromReport(
        failedProxy,
        isZh: true,
        isConnected: true,
      );
      expect(failSummary.overallStatus, DiagnosticStageStatus.error);
      expect(failSummary.primaryAction, DiagnosticQuickAction.switchNode);
      expect(failSummary.headline, contains('节点'));
    });
  });
}
