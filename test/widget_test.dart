import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sin_box_ui/app.dart';
import 'package:sin_box_ui/features/core/services/core_engine.dart';
import 'package:sin_box_ui/features/settings/models/app_settings.dart';
import 'package:sin_box_ui/features/state/app_providers.dart';

class _FakeCoreEngine implements CoreEngine {
  final _state = StreamController<CoreConnectionState>.broadcast();
  final _logs = StreamController<CoreLogEntry>.broadcast();
  final _stats = StreamController<NativeStatsEvent>.broadcast();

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
    _state.add(CoreConnectionState.connected);
  }

  @override
  Future<void> stop() async {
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

  testWidgets('desktop NavigationRail switches across Groups, Routing, IP Check, and Settings',
      (tester) async {
    tester.view.physicalSize = const Size(1280, 820);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [coreEngineProvider.overrideWithValue(_FakeCoreEngine())],
        child: const SingBoxApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(NavigationRail), findsOneWidget);
    expect(find.text('SingBox UI'), findsWidgets);
    // Quick Service Mode switcher (including TUN mode) and Diagnostics button are visible on Home
    expect(find.text('TUN 模式'), findsOneWidget);
    expect(find.byTooltip('立即诊断'), findsOneWidget);

    await tester.tap(find.text('订阅组'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('订阅组管理'), findsOneWidget);

    await tester.tap(find.text('路由'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('路由与 DNS 规则'), findsOneWidget);
    expect(find.text('Route 路由'), findsOneWidget);
    expect(find.text('DNS 解析'), findsOneWidget);
    expect(find.text('Rule-Sets 规则集'), findsOneWidget);
    expect(find.text('路由策略组'), findsOneWidget);
    expect(find.text('绕过大陆 (Bypass CN)'), findsWidgets);
    expect(find.text('Bypass LAN / Private IPs'), findsOneWidget);

    await tester.tap(find.text('IP检测'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('IP 质量与连通性检测'), findsOneWidget);
    expect(find.text('开始检测'), findsWidgets);

    await tester.tap(find.text('设置'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('通用'), findsOneWidget);
    expect(find.text('TUN 协议栈'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('检查更新'),
      300.0,
      scrollable: find.descendant(
        of: find.byType(ListView).last,
        matching: find.byType(Scrollable),
      ),
      maxScrolls: 20,
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('检查更新'), findsOneWidget);
    expect(find.text('复制下载链接'), findsNothing);

    // Verify Survey feedback dialog opens cleanly
    await tester.tap(find.text('首页'));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byTooltip('反馈 / Survey'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('功能需求与反馈收集'), findsOneWidget);
    expect(find.text('提交反馈'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.close_rounded).last);
    await tester.pump(const Duration(milliseconds: 400));

    // Verify Logs screen wraps logs in SelectionArea and exposes save/refresh controls
    await tester.tap(find.text('日志'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.byType(SelectionArea), findsWidgets);
    expect(find.byTooltip('刷新日志'), findsOneWidget);
    expect(find.byTooltip('保存日志'), findsOneWidget);
    expect(find.text('自动保存'), findsOneWidget);
    await tester.tap(find.byTooltip('刷新日志'));
    await tester.pump(const Duration(milliseconds: 200));

    // Verify Home Diagnostics button opens native user-friendly DiagnosticsScreen
    await tester.tap(find.text('首页'));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tap(find.byTooltip('立即诊断'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('一键网络诊断'), findsOneWidget);
  });

  testWidgets('renders mobile NavigationBar with Routing and IP Check tabs',
      (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [coreEngineProvider.overrideWithValue(_FakeCoreEngine())],
        child: const SingBoxApp(),
      ),
    );
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.text('路由'), findsOneWidget);
    expect(find.descendant(of: find.byType(NavigationBar), matching: find.text('IP检测')), findsOneWidget);
  });
}
