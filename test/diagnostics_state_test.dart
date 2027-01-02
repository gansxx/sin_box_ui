import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sin_box_ui/features/connections/models/domain_detail.dart';
import 'package:sin_box_ui/features/diagnostics/diagnostics_provider.dart';
import 'package:sin_box_ui/features/diagnostics/diagnostics_screen.dart';
import 'package:sin_box_ui/features/diagnostics/diagnostics_service.dart';
import 'package:sin_box_ui/features/routing/models/route_rule.dart';
import 'package:sin_box_ui/features/settings/models/app_settings.dart';
import 'package:sin_box_ui/features/state/app_providers.dart';

class _SeededDiagnosticsNotifier extends DiagnosticsNotifier {
  _SeededDiagnosticsNotifier(super.ref, DiagnosticsState initial) {
    state = initial;
  }

  int runCalls = 0;

  @override
  Future<void> run({String? triggerReason}) async {
    runCalls++;
  }
}

DiagnosticReport _sampleReport({
  List<IcpProxyAuditItem> icpItems = const [],
}) {
  return DiagnosticReport(
    tool: 'test',
    version: '1.0',
    generatedAt: '2027-01-01T00:00:00Z',
    source: 'built-in',
    host: const DiagnosticHostSnapshot(),
    passCount: 2,
    warnCount: 1,
    failCount: 1,
    infoCount: 0,
    checks: const [
      DiagnosticCheckItem(
        id: 'config_check',
        title: '配置校验',
        category: 'Core',
        severity: 'PASS',
        durationMs: 12,
        summary: 'ok',
      ),
      DiagnosticCheckItem(
        id: 'dns_www.baidu.com',
        title: 'DNS',
        category: 'DNS',
        severity: 'PASS',
        durationMs: 20,
        summary: 'ok',
      ),
      DiagnosticCheckItem(
        id: 'proxy_connectivity',
        title: '代理出口',
        category: 'Proxy',
        severity: 'FAIL',
        durationMs: 1200,
        summary: 'timeout',
      ),
      DiagnosticCheckItem(
        id: 'active_connections_icp_audit',
        title: '活跃连接 ICP 备案分流检查',
        category: 'routing_icp',
        severity: 'WARN',
        durationMs: 320,
        summary: '发现 1 个已备案大陆域名当前走代理：bilibili.com',
      ),
    ],
    rawJson: '{}',
    icpAuditItems: icpItems,
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('UserDiagnosticSummary ordering & partitioning', () {
    test('sorts error first, then warning, info, ok and splits passed stages', () {
      final summary = UserDiagnosticSummary.fromReport(
        _sampleReport(),
        isZh: true,
        isConnected: true,
      );

      expect(summary.stages.first.id, 'proxy_tunnel');
      expect(summary.stages.first.status, DiagnosticStageStatus.error);

      expect(summary.attentionStages.any((s) => s.id == 'proxy_tunnel'), isTrue);
      expect(summary.attentionStages.any((s) => s.id == 'routing_icp'), isTrue);

      expect(summary.passedStages.any((s) => s.id == 'core_engine'), isTrue);
      expect(summary.passedStages.any((s) => s.id == 'dns_health'), isTrue);

      // Ensure non-decreasing status priority across all stages.
      for (var i = 1; i < summary.stages.length; i++) {
        final prev = UserDiagnosticSummary.statusPriority(
          summary.stages[i - 1].status,
        );
        final curr = UserDiagnosticSummary.statusPriority(
          summary.stages[i].status,
        );
        expect(curr >= prev, isTrue);
      }
    });
  });

  group('SettingsNotifier ICP direct-rule helpers', () {
    test('adds normalized domain after ipIsPrivate, deduplicates, and matches subdomains', () async {
      final container = ProviderContainer();
      addTearDown(container.dispose);

      final notifier = container.read(settingsProvider.notifier);
      // Preset CN domain is already recognized.
      expect(notifier.isDomainCoveredByActiveDirectRules('bilibili.com'), isTrue);
      // Unlisted domain is not covered yet.
      expect(notifier.isDomainCoveredByActiveDirectRules('xiaohongshu.com'), isFalse);

      final first = await notifier.addDirectDomainToActiveGroup('XiaoHongShu.COM.');
      expect(first.added, isTrue);
      expect(first.alreadyCovered, isFalse);
      expect(first.normalizedDomain, 'xiaohongshu.com');

      // Subdomain is now covered by the domainSuffix rule.
      expect(
        notifier.isDomainCoveredByActiveDirectRules('api.xiaohongshu.com'),
        isTrue,
      );

      // Duplicate add is skipped.
      final dup = await notifier.addDirectDomainToActiveGroup('xiaohongshu.com');
      expect(dup.added, isFalse);
      expect(dup.alreadyCovered, isTrue);

      // Rule is inserted right after ipIsPrivate (or index 0 if absent).
      final rules = container.read(settingsProvider).effectiveRouteRules;
      final ruleIdx = rules.indexWhere(
        (r) => r.id == SettingsNotifier.icpDirectRuleId,
      );
      expect(ruleIdx, greaterThanOrEqualTo(0));
      final privIdx = rules.indexWhere(
        (r) => r.matchType == RouteMatchType.ipIsPrivate,
      );
      if (privIdx >= 0) {
        expect(ruleIdx, privIdx + 1);
      } else {
        expect(ruleIdx, 0);
      }

      // Batch add skips already covered and adds new unique domains.
      final batch = await notifier.addDirectDomainsToActiveGroup([
        'www.xiaohongshu.com',
        'meituan.com',
        'MEITUAN.COM.',
        'ctrip.com',
      ]);
      expect(batch.addedCount, 2);
      expect(batch.skippedCount, 1);
      expect(notifier.isDomainCoveredByActiveDirectRules('www.meituan.com'), isTrue);
      expect(notifier.isDomainCoveredByActiveDirectRules('ctrip.com'), isTrue);

      // Process direct & proxy rules deduplicate and insert cleanly.
      final p1 = await notifier.addProcessRuleToActiveGroup(
        'WeChat.exe',
        RouteRuleAction.direct,
      );
      expect(p1.added, isTrue);
      final pDup = await notifier.addProcessRuleToActiveGroup(
        'wechat.exe',
        RouteRuleAction.direct,
      );
      expect(pDup.added, isFalse);
      expect(pDup.alreadyExists, isTrue);

      final pProxy = await notifier.addProcessRuleToActiveGroup(
        'chrome.exe',
        RouteRuleAction.proxy,
      );
      expect(pProxy.added, isTrue);

      final updatedRules = container.read(settingsProvider).effectiveRouteRules;
      expect(
        updatedRules.any((r) => r.id == SettingsNotifier.customProcessDirectRuleId),
        isTrue,
      );
      expect(
        updatedRules.any((r) => r.id == SettingsNotifier.customProcessProxyRuleId),
        isTrue,
      );
    });

    test('AppSettings serializes minimizeToTray and launchAtStartup with safe defaults', () {
      final legacy = AppSettings.fromJson(const {});
      expect(legacy.minimizeToTray, isTrue);
      expect(legacy.launchAtStartup, isFalse);

      final updated = legacy.copyWith(
        minimizeToTray: false,
        launchAtStartup: true,
      );
      final restored = AppSettings.fromJson(updated.toJson());
      expect(restored.minimizeToTray, isFalse);
      expect(restored.launchAtStartup, isTrue);
    });
  });

  group('DiagnosticsScreen persistence, priority & ICP quick action', () {
    testWidgets(
      'preserves report without auto-rerun, collapses passed checks, and adds ICP domain',
      (tester) async {
        final icpItem = IcpProxyAuditItem(
          rootDomain: 'xiaohongshu.com',
          hosts: const ['www.xiaohongshu.com'],
          icp: DomainIcpInfo(
            domain: 'xiaohongshu.com',
            hasIcp: true,
            licence: '沪ICP备13030189号-2',
            unitName: '行吟信息科技（上海）有限公司',
            natureName: '企业',
            province: '中国 上海',
            fetchedAt: DateTime(2027, 1, 1),
          ),
          connectionCount: 3,
          totalBytes: 204800,
          processes: const ['chrome.exe'],
          alreadyInDirectRules: false,
          chains: const ['US-Node', 'proxy'],
        );
        final seededReport = _sampleReport(icpItems: [icpItem]);
        late _SeededDiagnosticsNotifier seededNotifier;

        final container = ProviderContainer(
          overrides: [
            diagnosticsProvider.overrideWith((ref) {
              seededNotifier = _SeededDiagnosticsNotifier(
                ref,
                DiagnosticsState(
                  report: seededReport,
                  lastRunAt: DateTime(2027, 1, 1, 12, 30, 0),
                ),
              );
              return seededNotifier;
            }),
          ],
        );
        addTearDown(container.dispose);

        tester.view.physicalSize = const Size(1280, 1800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: DiagnosticsScreen(autoRun: true),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Did NOT auto-rerun because a previous report is already cached.
        expect(seededNotifier.runCalls, 0);

        // Failed / warning stages are visible immediately.
        expect(find.text('节点与海外连通性'), findsOneWidget);
        expect(find.text('活跃连接 ICP 备案与分流建议'), findsOneWidget);

        // Passed stages are collapsed by default (title of the collapsed tile shows).
        expect(find.textContaining('已通过的检查项'), findsOneWidget);
        expect(find.text('代理内核与配置'), findsNothing);

        // ICP audit card renders with quick-add button.
        expect(find.text('xiaohongshu.com'), findsOneWidget);
        expect(find.text('加入直连'), findsOneWidget);

        // Clicking quick-add updates active direct rules and flips state to Added.
        await tester.tap(find.text('加入直连'));
        await tester.pumpAndSettle();
        expect(find.text('已加入直连 ✓'), findsOneWidget);
        expect(
          container
              .read(settingsProvider.notifier)
              .isDomainCoveredByActiveDirectRules('xiaohongshu.com'),
          isTrue,
        );

        // Expand passed checks, unmount, and remount — state is preserved.
        await tester.ensureVisible(find.textContaining('已通过的检查项'));
        await tester.tap(find.textContaining('已通过的检查项'));
        await tester.pumpAndSettle();
        expect(find.text('代理内核与配置'), findsOneWidget);
        expect(container.read(diagnosticsProvider).passedExpanded, isTrue);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(
          UncontrolledProviderScope(
            container: container,
            child: const MaterialApp(
              home: DiagnosticsScreen(autoRun: true),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(seededNotifier.runCalls, 0);
        expect(find.text('代理内核与配置'), findsOneWidget);
        expect(find.text('已加入直连 ✓'), findsOneWidget);
      },
    );
  });
}
