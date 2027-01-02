import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../connections/models/domain_detail.dart';
import '../connections/services/domain_inspector_service.dart';
import '../core/services/clash_api_client.dart';
import '../core/services/core_engine.dart';
import '../settings/models/app_settings.dart';

class DiagnosticCheckItem {
  const DiagnosticCheckItem({
    required this.id,
    required this.title,
    required this.category,
    required this.severity,
    required this.durationMs,
    required this.summary,
    this.recommendations = const [],
    this.evidenceJson = '{}',
  });

  final String id;
  final String title;
  final String category;
  final String severity; // PASS | WARN | FAIL | INFO
  final int durationMs;
  final String summary;
  final List<String> recommendations;
  final String evidenceJson;

  factory DiagnosticCheckItem.fromJson(Map<String, dynamic> json) {
    final ev = json['evidence'];
    final evStr = ev == null
        ? '{}'
        : const JsonEncoder.withIndent('  ').convert(ev);
    return DiagnosticCheckItem(
      id: (json['id'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      category: (json['category'] ?? '').toString(),
      severity: (json['severity'] ?? 'INFO').toString().toUpperCase(),
      durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
      summary: (json['summary'] ?? '').toString(),
      recommendations: (json['recommendations'] as List? ?? const [])
          .map((e) => e.toString())
          .toList(),
      evidenceJson: evStr,
    );
  }
}

class DiagnosticHostSnapshot {
  const DiagnosticHostSnapshot({
    this.hostName = '',
    this.isAdmin = false,
    this.hasSingBoxExe = false,
    this.hasWintunDll = false,
    this.configPath = '',
    this.configExists = false,
    this.proxyEnable = false,
    this.proxyServer = '',
    this.autoConfigUrl = '',
  });

  final String hostName;
  final bool isAdmin;
  final bool hasSingBoxExe;
  final bool hasWintunDll;
  final String configPath;
  final bool configExists;
  final bool proxyEnable;
  final String proxyServer;
  final String autoConfigUrl;

  factory DiagnosticHostSnapshot.fromJson(Map<String, dynamic> json) {
    final reg = json['registryProxy'] is Map
        ? Map<String, dynamic>.from(json['registryProxy'] as Map)
        : const <String, dynamic>{};
    return DiagnosticHostSnapshot(
      hostName: (json['hostName'] ?? '').toString(),
      isAdmin: json['isAdmin'] == true,
      hasSingBoxExe: json['hasSingBoxExe'] == true,
      hasWintunDll: json['hasWintunDll'] == true,
      configPath: (json['configPath'] ?? '').toString(),
      configExists: json['configExists'] == true,
      proxyEnable: reg['proxyEnable'] == true,
      proxyServer: (reg['proxyServer'] ?? '').toString(),
      autoConfigUrl: (reg['autoConfigUrl'] ?? '').toString(),
    );
  }
}

class DiagnosticReport {
  const DiagnosticReport({
    required this.tool,
    required this.version,
    required this.generatedAt,
    required this.source,
    required this.host,
    required this.passCount,
    required this.warnCount,
    required this.failCount,
    required this.infoCount,
    required this.checks,
    required this.rawJson,
    this.icpAuditItems = const [],
  });

  final String tool;
  final String version;
  final String generatedAt;
  final String source; // 'debug.exe' | 'built-in'
  final DiagnosticHostSnapshot host;
  final int passCount;
  final int warnCount;
  final int failCount;
  final int infoCount;
  final List<DiagnosticCheckItem> checks;
  final String rawJson;
  final List<IcpProxyAuditItem> icpAuditItems;

  DiagnosticReport withIcpAudit({
    required DiagnosticCheckItem auditCheck,
    required List<IcpProxyAuditItem> items,
  }) {
    final nextChecks = [...checks, auditCheck];
    int pass = 0, warn = 0, fail = 0, info = 0;
    for (final c in nextChecks) {
      switch (c.severity.toUpperCase()) {
        case 'PASS':
          pass++;
        case 'WARN':
          warn++;
        case 'FAIL':
          fail++;
        default:
          info++;
      }
    }
    return DiagnosticReport(
      tool: tool,
      version: version,
      generatedAt: generatedAt,
      source: source,
      host: host,
      passCount: pass,
      warnCount: warn,
      failCount: fail,
      infoCount: info,
      checks: nextChecks,
      rawJson: rawJson,
      icpAuditItems: items,
    );
  }

  factory DiagnosticReport.fromDebugExeJson(String raw) {
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    final summary = decoded['summary'] is Map
        ? Map<String, dynamic>.from(decoded['summary'] as Map)
        : const <String, dynamic>{};
    final hostMap = decoded['host'] is Map
        ? Map<String, dynamic>.from(decoded['host'] as Map)
        : const <String, dynamic>{};
    final checksList = (decoded['checks'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => DiagnosticCheckItem.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    return DiagnosticReport(
      tool: (decoded['tool'] ?? 'SingBox UI debug.exe').toString(),
      version: (decoded['version'] ?? '').toString(),
      generatedAt: (decoded['generatedAt'] ?? '').toString(),
      source: 'debug.exe',
      host: DiagnosticHostSnapshot.fromJson(hostMap),
      passCount: (summary['pass'] as num?)?.toInt() ?? 0,
      warnCount: (summary['warn'] as num?)?.toInt() ?? 0,
      failCount: (summary['fail'] as num?)?.toInt() ?? 0,
      infoCount: (summary['info'] as num?)?.toInt() ?? 0,
      checks: checksList,
      rawJson: const JsonEncoder.withIndent('  ').convert(decoded),
    );
  }
}

enum DiagnosticStageStatus { ok, warning, error, info }

enum DiagnosticQuickAction {
  none,
  reconnect,
  switchNode,
  openRouting,
  openLogs,
  openSettings,
  openIpCheck,
}

class UserDiagnosticStage {
  const UserDiagnosticStage({
    required this.id,
    required this.title,
    required this.status,
    required this.plainSummary,
    this.tips = const [],
    this.quickAction = DiagnosticQuickAction.none,
    this.quickActionLabel = '',
    this.rawChecks = const [],
  });

  final String id;
  final String title;
  final DiagnosticStageStatus status;
  final String plainSummary;
  final List<String> tips;
  final DiagnosticQuickAction quickAction;
  final String quickActionLabel;
  final List<DiagnosticCheckItem> rawChecks;
}

class UserDiagnosticSummary {
  const UserDiagnosticSummary({
    required this.overallStatus,
    required this.headline,
    required this.subHeadline,
    required this.primaryAction,
    required this.primaryActionLabel,
    required this.stages,
  });

  final DiagnosticStageStatus overallStatus;
  final String headline;
  final String subHeadline;
  final DiagnosticQuickAction primaryAction;
  final String primaryActionLabel;
  final List<UserDiagnosticStage> stages;

  List<UserDiagnosticStage> get attentionStages =>
      stages.where((s) => s.status != DiagnosticStageStatus.ok).toList();

  List<UserDiagnosticStage> get passedStages =>
      stages.where((s) => s.status == DiagnosticStageStatus.ok).toList();

  static int statusPriority(DiagnosticStageStatus status) {
    return switch (status) {
      DiagnosticStageStatus.error => 0,
      DiagnosticStageStatus.warning => 1,
      DiagnosticStageStatus.info => 2,
      DiagnosticStageStatus.ok => 3,
    };
  }

  static int rawSeverityPriority(String severity) {
    return switch (severity.toUpperCase()) {
      'FAIL' => 0,
      'WARN' => 1,
      'INFO' => 2,
      'PASS' => 3,
      _ => 2,
    };
  }

  static DiagnosticStageStatus _mapSeverity(String sev) {
    return switch (sev.toUpperCase()) {
      'FAIL' => DiagnosticStageStatus.error,
      'WARN' => DiagnosticStageStatus.warning,
      'PASS' => DiagnosticStageStatus.ok,
      _ => DiagnosticStageStatus.info,
    };
  }

  static DiagnosticStageStatus _worst(List<DiagnosticCheckItem> items) {
    var hasWarn = false;
    var hasOk = false;
    for (final c in items) {
      final s = _mapSeverity(c.severity);
      if (s == DiagnosticStageStatus.error) return DiagnosticStageStatus.error;
      if (s == DiagnosticStageStatus.warning) hasWarn = true;
      if (s == DiagnosticStageStatus.ok) hasOk = true;
    }
    if (hasWarn) return DiagnosticStageStatus.warning;
    if (hasOk) return DiagnosticStageStatus.ok;
    return DiagnosticStageStatus.info;
  }

  static String _classify(DiagnosticCheckItem c) {
    final key = '${c.id} ${c.category} ${c.title}'.toLowerCase();
    if (key.contains('icp') || key.contains('routing_icp')) {
      return 'routing_icp';
    }
    if (key.contains('dns') || key.contains('doh') || key.contains('resolve')) {
      return 'dns_health';
    }
    if (key.contains('config') ||
        key.contains('mixed_port') ||
        key.contains('clash_api') ||
        key.contains('port_listen') ||
        key.contains('core')) {
      return 'core_engine';
    }
    if (key.contains('proxy') ||
        key.contains('exit') ||
        key.contains('reach') ||
        key.contains('latency') ||
        key.contains('overseas') ||
        key.contains('connectivity')) {
      return 'proxy_tunnel';
    }
    if (key.contains('quic') ||
        key.contains('mtu') ||
        key.contains('ipv6') ||
        key.contains('conflict') ||
        key.contains('route') ||
        key.contains('leak')) {
      return 'network_tuning';
    }
    return 'local_env';
  }

  static UserDiagnosticSummary fromReport(
    DiagnosticReport report, {
    required bool isZh,
    required bool isConnected,
  }) {
    final buckets = <String, List<DiagnosticCheckItem>>{
      'local_env': [],
      'core_engine': [],
      'dns_health': [],
      'proxy_tunnel': [],
      'network_tuning': [],
      'routing_icp': [],
    };
    for (final c in report.checks) {
      buckets[_classify(c)]!.add(c);
    }

    List<String> collectTips(List<DiagnosticCheckItem> items, List<String> fallback) {
      final seen = <String>{};
      final out = <String>[];
      for (final item in items) {
        final sev = _mapSeverity(item.severity);
        if (sev != DiagnosticStageStatus.warning &&
            sev != DiagnosticStageStatus.error) {
          continue;
        }
        for (final rec in item.recommendations) {
          final t = rec.trim();
          if (t.isNotEmpty && seen.add(t)) out.add(t);
        }
      }
      return out.isNotEmpty ? out : fallback;
    }

    UserDiagnosticStage buildStage({
      required String id,
      required String title,
      required String okText,
      required String warnText,
      required String errText,
      required String infoText,
      required List<String> defaultTips,
      required DiagnosticQuickAction action,
      required String actionLabel,
    }) {
      final items = buckets[id]!;
      final status = items.isEmpty ? DiagnosticStageStatus.info : _worst(items);
      final summary = switch (status) {
        DiagnosticStageStatus.ok => okText,
        DiagnosticStageStatus.warning => warnText,
        DiagnosticStageStatus.error => errText,
        DiagnosticStageStatus.info => infoText,
      };
      final showTips = status == DiagnosticStageStatus.warning ||
          status == DiagnosticStageStatus.error;
      return UserDiagnosticStage(
        id: id,
        title: title,
        status: status,
        plainSummary: summary,
        tips: showTips ? collectTips(items, defaultTips) : const [],
        quickAction: showTips ? action : DiagnosticQuickAction.none,
        quickActionLabel: showTips ? actionLabel : '',
        rawChecks: items,
      );
    }

    final stages = [
      buildStage(
        id: 'local_env',
        title: isZh ? '本机网络与系统环境' : 'Device & System Environment',
        okText: isZh
            ? '系统环境与本地网络组件状态正常。'
            : 'Local system environment and components look healthy.',
        warnText: isZh
            ? '部分系统环境项存在提醒（如权限或系统代理残留）。'
            : 'Some system environment items need attention.',
        errText: isZh
            ? '检测到系统环境异常，可能会阻止代理正常运行。'
            : 'System environment issue detected that may block connections.',
        infoText: isZh
            ? '未发现明显系统环境异常。'
            : 'No obvious system environment issues detected.',
        defaultTips: [
          isZh ? '若使用 TUN 模式，请确保以管理员权限运行或允许 UAC 提权。' : 'Allow Administrator elevation for TUN mode.',
          isZh ? '如开启了其他代理软件，请先关闭避免冲突。' : 'Close other VPN/proxy apps to avoid conflicts.',
        ],
        action: DiagnosticQuickAction.openSettings,
        actionLabel: isZh ? '打开设置' : 'Open Settings',
      ),
      buildStage(
        id: 'core_engine',
        title: isZh ? '代理内核与配置' : 'Proxy Core & Config',
        okText: isZh
            ? '配置文件有效，代理内核已正常监听本地端口。'
            : 'Configuration is valid and the core is listening locally.',
        warnText: isConnected
            ? (isZh ? '本地端口或控制接口响应较慢。' : 'Local core port or API responded slowly.')
            : (isZh ? '当前尚未连接，因此代理内核处于未启动状态。' : 'Not connected yet — proxy core is stopped.'),
        errText: isZh
            ? '代理配置校验失败或本地端口无法启动。'
            : 'Configuration validation failed or core could not start.',
        infoText: isConnected
            ? (isZh ? '内核基本就绪。' : 'Core appears ready.')
            : (isZh ? '点击连接后内核会自动启动。' : 'Core starts automatically when you connect.'),
        defaultTips: [
          isZh ? '检查节点参数（地址、端口、UUID/密码、SNI）是否填写正确。' : 'Verify node server, port, credentials, and SNI.',
          isZh ? '若端口被占用，可在「设置」中修改混合代理端口。' : 'Change the mixed port in Settings if occupied.',
        ],
        action: isConnected
            ? DiagnosticQuickAction.openLogs
            : DiagnosticQuickAction.reconnect,
        actionLabel: isConnected
            ? (isZh ? '查看日志' : 'View Logs')
            : (isZh ? '立即连接' : 'Connect Now'),
      ),
      buildStage(
        id: 'dns_health',
        title: isZh ? '域名解析 (DNS)' : 'Domain Name Resolution (DNS)',
        okText: isZh
            ? '常用国内外域名均能正常解析。'
            : 'Common local and overseas domains resolved properly.',
        warnText: isZh
            ? '域名解析延迟较高或存在潜在异常。'
            : 'DNS resolution is slow or returned warnings.',
        errText: isZh
            ? '域名解析失败，网页与节点域名可能无法打开。'
            : 'DNS lookup failed — websites and node hosts may be unreachable.',
        infoText: isZh ? '未检测到 DNS 故障。' : 'No DNS issues detected.',
        defaultTips: [
          isZh ? '确认当前 Wi-Fi / 网线已连接外网。' : 'Ensure your device has active internet access.',
          isZh ? '可在「路由 → DNS 解析」中检查直连/远程 DNS 设置。' : 'Check DNS servers under Routing -> DNS.',
        ],
        action: DiagnosticQuickAction.openRouting,
        actionLabel: isZh ? '检查路由与 DNS' : 'Check DNS',
      ),
      buildStage(
        id: 'proxy_tunnel',
        title: isZh ? '节点与海外连通性' : 'Node & Overseas Reachability',
        okText: isZh
            ? '当前节点可以正常访问外部网络。'
            : 'Active node reaches external websites normally.',
        warnText: isConnected
            ? (isZh ? '节点暂时无响应或延迟超时，建议切换其他节点。' : 'Active node timed out or did not respond.')
            : (isZh ? '尚未连接节点，连接后可测试真实代理连通性。' : 'Connect to a node to verify proxy reachability.'),
        errText: isZh
            ? '无法通过当前节点访问外网，可能节点失效或被阻断。'
            : 'Cannot reach external sites through this node.',
        infoText: isZh ? '暂未执行代理出口探测。' : 'Proxy probe not yet completed.',
        defaultTips: [
          isZh ? '前往「订阅组」切换其他延迟较低的节点重试。' : 'Switch to another healthy node in Groups.',
          isZh ? '如节点已过期，请点击「更新订阅」。' : 'Refresh your subscription if nodes are outdated.',
        ],
        action: DiagnosticQuickAction.switchNode,
        actionLabel: isZh ? '切换节点' : 'Switch Node',
      ),
      buildStage(
        id: 'network_tuning',
        title: isZh ? '进阶传输与冲突检查' : 'Advanced Transport & Conflicts',
        okText: isZh
            ? '未发现明显的端口冲突、IPv6 黑洞或 QUIC 阻断。'
            : 'No obvious port conflicts, IPv6 blackholes, or QUIC blocks.',
        warnText: isZh
            ? '检测到可能影响速度或稳定性的网络因素。'
            : 'Detected network conditions that may affect speed or stability.',
        errText: isZh
            ? '存在明显的路由/传输冲突，可能导致部分网站打不开。'
            : 'Transport or routing conflict detected.',
        infoText: isZh ? '当前无额外提醒。' : 'No extra tuning alerts.',
        defaultTips: [
          isZh ? '如部分视频/网页卡顿，可尝试在「设置」中关闭 IPv6 或调整 MTU。' : 'Try disabling IPv6 or adjusting MTU in Settings.',
          isZh ? '可通过「IP检测」对比直连与代理出口质量。' : 'Use IP Check to compare direct vs proxy quality.',
        ],
        action: DiagnosticQuickAction.openIpCheck,
        actionLabel: isZh ? '去 IP 检测' : 'Open IP Check',
      ),
      if (buckets['routing_icp']!.isNotEmpty)
        buildStage(
          id: 'routing_icp',
          title: isZh
              ? '活跃连接 ICP 备案与分流建议'
              : 'Active Connections ICP & Routing Audit',
          okText: isZh
              ? '活跃代理连接中未发现需要改为直连的大陆 ICP 备案域名。'
              : 'No Mainland ICP-registered domains need moving to direct rules.',
          warnText: isZh
              ? '检测到部分已通过大陆 ICP 备案的域名当前正在走代理，建议加入直连规则。'
              : 'Some Mainland ICP-registered domains are currently routed via proxy.',
          errText: isZh
              ? '活跃连接分流审计异常，请检查当前规则集。'
              : 'Active connection routing audit encountered an error.',
          infoText: isZh
              ? '已加入直连规则的大陆域名仍在沿用旧代理连接，重载后对新连接生效。'
              : 'ICP domains are already in direct rules; reload connection to apply.',
          defaultTips: [
            isZh
                ? '可在下方「活跃连接 ICP 备案直连建议」卡片中一键将域名加入当前规则集直连。'
                : 'Use the ICP audit card below to add domains to direct rules.',
          ],
          action: DiagnosticQuickAction.openRouting,
          actionLabel: isZh ? '查看路由规则' : 'Open Routing',
        ),
    ];

    // Sort stages stably so failed checks appear first, then warnings, info, and passed last.
    final indexed = stages.asMap().entries.toList()
      ..sort((a, b) {
        final byPriority =
            statusPriority(a.value.status).compareTo(statusPriority(b.value.status));
        if (byPriority != 0) return byPriority;
        return a.key.compareTo(b.key);
      });
    final sortedStages = indexed.map((e) => e.value).toList();

    final hasErr = sortedStages.any((e) => e.status == DiagnosticStageStatus.error);
    final hasWarn =
        sortedStages.any((e) => e.status == DiagnosticStageStatus.warning);
    final proxyStage = sortedStages.firstWhere((e) => e.id == 'proxy_tunnel');
    final coreStage = sortedStages.firstWhere((e) => e.id == 'core_engine');
    final dnsStage = sortedStages.firstWhere((e) => e.id == 'dns_health');

    if (hasErr || (hasWarn && !isConnected)) {
      if (coreStage.status == DiagnosticStageStatus.error) {
        return UserDiagnosticSummary(
          overallStatus: DiagnosticStageStatus.error,
          headline: isZh ? '代理内核启动或配置有误' : 'Core Configuration Issue',
          subHeadline: isZh
              ? '请先检查日志或修复配置后再尝试连接。'
              : 'Review logs or fix your config before reconnecting.',
          primaryAction: DiagnosticQuickAction.openLogs,
          primaryActionLabel: isZh ? '查看日志' : 'View Logs',
          stages: sortedStages,
        );
      }
      if (dnsStage.status == DiagnosticStageStatus.error) {
        return UserDiagnosticSummary(
          overallStatus: DiagnosticStageStatus.error,
          headline: isZh ? '域名解析 (DNS) 异常' : 'DNS Resolution Failed',
          subHeadline: isZh
              ? '当前网络无法正常解析域名，请检查基础网络或 DNS 设置。'
              : 'Unable to resolve domains. Check your network or DNS settings.',
          primaryAction: DiagnosticQuickAction.openRouting,
          primaryActionLabel: isZh ? '检查路由与 DNS' : 'Check DNS',
          stages: sortedStages,
        );
      }
      if (!isConnected) {
        return UserDiagnosticSummary(
          overallStatus: DiagnosticStageStatus.warning,
          headline: isZh ? '当前尚未连接代理' : 'Not Connected Yet',
          subHeadline: isZh
              ? '基础网络已就绪，点击连接后可自动测速并确认代理可用性。'
              : 'Local network looks ready. Connect to verify node reachability.',
          primaryAction: DiagnosticQuickAction.reconnect,
          primaryActionLabel: isZh ? '立即连接' : 'Connect Now',
          stages: sortedStages,
        );
      }
      return UserDiagnosticSummary(
        overallStatus: DiagnosticStageStatus.error,
        headline: isZh ? '当前节点连接异常' : 'Node Connection Problem',
        subHeadline: isZh
            ? '建议切换其他可用节点，或更新订阅后再试。'
            : 'Switch to another healthy node or refresh your subscription.',
        primaryAction: DiagnosticQuickAction.switchNode,
        primaryActionLabel: isZh ? '切换节点' : 'Switch Node',
        stages: sortedStages,
      );
    }

    if (proxyStage.status == DiagnosticStageStatus.warning || hasWarn) {
      final firstIssue = sortedStages.firstWhere(
        (e) => e.status == DiagnosticStageStatus.warning,
        orElse: () => proxyStage,
      );
      return UserDiagnosticSummary(
        overallStatus: DiagnosticStageStatus.warning,
        headline: isZh ? '发现需要留意的网络提醒' : 'Minor Network Warning',
        subHeadline: firstIssue.plainSummary,
        primaryAction: firstIssue.quickAction == DiagnosticQuickAction.none
            ? DiagnosticQuickAction.switchNode
            : firstIssue.quickAction,
        primaryActionLabel: firstIssue.quickActionLabel.isNotEmpty
            ? firstIssue.quickActionLabel
            : (isZh ? '切换节点' : 'Switch Node'),
        stages: sortedStages,
      );
    }

    return UserDiagnosticSummary(
      overallStatus: DiagnosticStageStatus.ok,
      headline: isZh ? '一切正常，连接畅通' : 'Everything Looks Good',
      subHeadline: isZh
          ? '本机环境、代理内核、DNS 与节点连通性均未发现问题。'
          : 'Device, core, DNS, and node reachability all passed.',
      primaryAction: DiagnosticQuickAction.openIpCheck,
      primaryActionLabel: isZh ? '查看 IP 质量' : 'Check Exit IP',
      stages: sortedStages,
    );
  }
}

class DiagnosticsService {
  const DiagnosticsService._();

  static const Utf8Codec _utf8Lenient = Utf8Codec(allowMalformed: true);

  static Future<String?> findDebugExePath() async {
    if (!Platform.isWindows) return null;
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final candidates = [
      p.join(exeDir, 'debug.exe'),
      p.join(Directory.current.path, 'build', 'windows', 'x64', 'runner', 'Release', 'debug.exe'),
      p.join(Directory.current.path, 'build', 'windows', 'x64', 'runner', 'Debug', 'debug.exe'),
    ];
    for (final c in candidates) {
      if (await File(c).exists()) return c;
    }
    return null;
  }

  static Future<String?> findConfigPath() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final cfg = File(p.join(dir.path, 'sing-box-config.json'));
      if (await cfg.exists()) return cfg.path;
    } catch (_) {}
    return null;
  }

  static Future<bool> launchExternalDebuggerDashboard(AppSettings settings) async {
    final exe = await findDebugExePath();
    if (exe == null) return false;
    final cfgPath = await findConfigPath();
    final args = <String>[
      '--serve',
      '--open',
      '--mixed-port',
      '${settings.mixedPort}',
      '--clash-port',
      '${settings.clashApiPort}',
      if (cfgPath != null) ...['--config', cfgPath],
    ];
    await Process.start(exe, args, mode: ProcessStartMode.detached);
    return true;
  }

  static Future<DiagnosticReport> runInAppDiagnostics({
    required AppSettings settings,
    required CoreEngine engine,
    String? configJson,
    DomainInspectorService? domainInspector,
    bool Function(String domain)? isDomainDirect,
  }) async {
    DiagnosticReport report;
    final exe = await findDebugExePath();
    final cfgPath = await findConfigPath();
    DiagnosticReport? exeReport;
    if (exe != null) {
      try {
        final args = <String>[
          '--json',
          '--mixed-port',
          '${settings.mixedPort}',
          '--clash-port',
          '${settings.clashApiPort}',
          if (cfgPath != null) ...['--config', cfgPath],
        ];
        final res = await Process.run(
          exe,
          args,
          stdoutEncoding: _utf8Lenient,
          stderrEncoding: _utf8Lenient,
        ).timeout(const Duration(seconds: 30));
        final out = res.stdout.toString().trim();
        final jsonStart = out.indexOf('{');
        if (jsonStart >= 0) {
          exeReport = DiagnosticReport.fromDebugExeJson(out.substring(jsonStart));
        }
      } catch (_) {
        // Fall through to built-in cross-platform probes if debug.exe fails.
      }
    }
    report = exeReport ??
        await _runBuiltInDiagnostics(
          settings: settings,
          engine: engine,
          configJson: configJson,
          configPath: cfgPath,
        );

    final inspector = domainInspector ?? DomainInspectorService();
    final directChecker = isDomainDirect ?? (_) => false;
    final icpAudit = await _runActiveConnectionsIcpAudit(
      settings: settings,
      inspector: inspector,
      isDomainDirect: directChecker,
    );
    if (icpAudit != null) {
      report = report.withIcpAudit(
        auditCheck: icpAudit.check,
        items: icpAudit.items,
      );
    }
    return report;
  }

  static Future<({DiagnosticCheckItem check, List<IcpProxyAuditItem> items})?>
      _runActiveConnectionsIcpAudit({
    required AppSettings settings,
    required DomainInspectorService inspector,
    required bool Function(String domain) isDomainDirect,
  }) async {
    final sw = Stopwatch()..start();
    try {
      final snap = await ClashApiClient(port: settings.clashApiPort)
          .getConnections();
      final proxiedDomains = <String>{};
      for (final c in snap.connections) {
        if (!c.isProxied || !c.isDomainHost) continue;
        final root = DomainInspectorService.extractRegistrableDomain(c.rawHost);
        if (root != null) proxiedDomains.add(root);
      }
      if (proxiedDomains.isEmpty) {
        sw.stop();
        return (
          check: DiagnosticCheckItem(
            id: 'active_connections_icp_audit',
            title: '活跃连接 ICP 备案分流检查',
            category: 'routing_icp',
            severity: 'PASS',
            durationMs: sw.elapsedMilliseconds,
            summary: '当前没有活跃的代理域名连接。',
          ),
          items: const <IcpProxyAuditItem>[],
        );
      }

      final items = await inspector.auditProxiedConnections(
        connections: snap.connections,
        isAlreadyDirect: isDomainDirect,
        mixedPort: settings.mixedPort,
        maxDomains: 15,
      );
      sw.stop();

      final pendingDirect =
          items.where((i) => !i.alreadyInDirectRules).toList();
      if (pendingDirect.isNotEmpty) {
        final preview =
            pendingDirect.take(5).map((e) => e.rootDomain).join(', ');
        return (
          check: DiagnosticCheckItem(
            id: 'active_connections_icp_audit',
            title: '活跃连接 ICP 备案分流检查',
            category: 'routing_icp',
            severity: 'WARN',
            durationMs: sw.elapsedMilliseconds,
            summary:
                '发现 ${pendingDirect.length} 个已备案大陆域名当前走代理：$preview${pendingDirect.length > 5 ? ' 等' : ''}',
            recommendations: const [
              '可在下方「活跃连接 ICP 备案直连建议」卡片中快捷加入当前规则集的直连规则，降低延迟并节省代理流量。',
            ],
          ),
          items: items,
        );
      }

      if (items.isNotEmpty) {
        return (
          check: DiagnosticCheckItem(
            id: 'active_connections_icp_audit',
            title: '活跃连接 ICP 备案分流检查',
            category: 'routing_icp',
            severity: 'INFO',
            durationMs: sw.elapsedMilliseconds,
            summary:
                '发现 ${items.length} 个已备案大陆域名仍沿用旧代理连接（已加入直连规则，重载后对新连接生效）。',
          ),
          items: items,
        );
      }

      return (
        check: DiagnosticCheckItem(
          id: 'active_connections_icp_audit',
          title: '活跃连接 ICP 备案分流检查',
          category: 'routing_icp',
          severity: 'PASS',
          durationMs: sw.elapsedMilliseconds,
          summary:
              '已检查 ${proxiedDomains.length > 15 ? 15 : proxiedDomains.length} 个活跃代理域名，未发现漏走代理的大陆 ICP 备案域名。',
        ),
        items: const <IcpProxyAuditItem>[],
      );
    } catch (_) {
      // Clash API unreachable (e.g. disconnected) — omit ICP audit cleanly.
      return null;
    }
  }

  static Future<DiagnosticReport> _runBuiltInDiagnostics({
    required AppSettings settings,
    required CoreEngine engine,
    String? configJson,
    String? configPath,
  }) async {
    final checks = <DiagnosticCheckItem>[];

    // 1. Config check
    if (configJson != null && configJson.trim().isNotEmpty) {
      final sw = Stopwatch()..start();
      final err = await engine.checkConfig(configJson);
      sw.stop();
      checks.add(DiagnosticCheckItem(
        id: 'config_check',
        title: 'sing-box 配置校验',
        category: 'Core',
        severity: err == null ? 'PASS' : 'FAIL',
        durationMs: sw.elapsedMilliseconds,
        summary: err ?? '当前配置通过 sing-box 校验。',
        recommendations: err == null
            ? const []
            : const ['检查节点参数、DNS 服务器和规则集引用。'],
      ));
    }

    // 2. Local mixed port check
    {
      final sw = Stopwatch()..start();
      bool listening = false;
      String? err;
      try {
        final s = await Socket.connect(
          '127.0.0.1',
          settings.mixedPort,
          timeout: const Duration(seconds: 2),
        );
        s.destroy();
        listening = true;
      } catch (e) {
        err = e.toString();
      }
      sw.stop();
      checks.add(DiagnosticCheckItem(
        id: 'mixed_port_listen',
        title: '本地混合代理端口 (127.0.0.1:${settings.mixedPort})',
        category: 'Core',
        severity: listening ? 'PASS' : 'WARN',
        durationMs: sw.elapsedMilliseconds,
        summary: listening
            ? '端口正在监听，内核可接收代理请求。'
            : '端口未监听（内核可能尚未启动或已因超时中止）：${err ?? ''}',
        recommendations: listening
            ? const []
            : const ['点击连接启动内核，或查看实时日志排查端口冲突/启动错误。'],
      ));
    }

    // 3. Clash API check
    {
      final sw = Stopwatch()..start();
      bool ok = false;
      String summary = '';
      try {
        final res = await http
            .get(Uri.parse('http://127.0.0.1:${settings.clashApiPort}/version'))
            .timeout(const Duration(seconds: 2));
        ok = res.statusCode == 200;
        summary = ok ? 'Clash API 响应正常：${res.body.trim()}' : 'HTTP ${res.statusCode}';
      } catch (e) {
        summary = 'Clash API 未响应：$e';
      }
      sw.stop();
      checks.add(DiagnosticCheckItem(
        id: 'clash_api_check',
        title: 'Clash API (127.0.0.1:${settings.clashApiPort})',
        category: 'Core',
        severity: ok ? 'PASS' : 'INFO',
        durationMs: sw.elapsedMilliseconds,
        summary: summary,
      ));
    }

    // 4. DNS lookups
    for (final domain in ['www.baidu.com', 'github.com']) {
      final sw = Stopwatch()..start();
      try {
        final addrs = await InternetAddress.lookup(domain)
            .timeout(const Duration(seconds: 4));
        sw.stop();
        checks.add(DiagnosticCheckItem(
          id: 'dns_$domain',
          title: '系统 DNS 解析 ($domain)',
          category: 'DNS',
          severity: addrs.isNotEmpty ? 'PASS' : 'WARN',
          durationMs: sw.elapsedMilliseconds,
          summary: addrs.isNotEmpty
              ? '解析成功：${addrs.take(3).map((e) => e.address).join(', ')}'
              : '未返回 IP 地址',
        ));
      } catch (e) {
        sw.stop();
        checks.add(DiagnosticCheckItem(
          id: 'dns_$domain',
          title: '系统 DNS 解析 ($domain)',
          category: 'DNS',
          severity: 'FAIL',
          durationMs: sw.elapsedMilliseconds,
          summary: '解析失败：$e',
          recommendations: const ['检查本地网络连接或 DNS 服务器设置。'],
        ));
      }
    }

    // 5. Proxy connectivity probe
    {
      final sw = Stopwatch()..start();
      final res = await ClashApiClient.verifyExitIp(
        settings.mixedPort,
        timeout: const Duration(seconds: 6),
      );
      sw.stop();
      checks.add(DiagnosticCheckItem(
        id: 'proxy_connectivity',
        title: '代理出口连通性探测',
        category: 'Proxy',
        severity: res.reachable ? 'PASS' : 'WARN',
        durationMs: sw.elapsedMilliseconds,
        summary: res.reachable
            ? '连通正常${res.ip != null ? ' · 出口 IP: ${res.ip}' : ''}${res.latencyMs != null ? ' · ${res.latencyMs} ms' : ''}'
            : '代理不可达：${res.error ?? '超时'}',
        recommendations: res.reachable
            ? const []
            : const ['尝试切换节点、检查服务器证书/Reality 参数或确认本地时间同步。'],
      ));
    }

    int pass = 0, warn = 0, fail = 0, info = 0;
    for (final c in checks) {
      switch (c.severity) {
        case 'PASS':
          pass++;
        case 'WARN':
          warn++;
        case 'FAIL':
          fail++;
        default:
          info++;
      }
    }

    final map = {
      'tool': 'SingBox UI Built-in Diagnostics',
      'version': '1.4.0',
      'generatedAt': DateTime.now().toUtc().toIso8601String(),
      'summary': {'pass': pass, 'warn': warn, 'fail': fail, 'info': info},
      'checks': checks
          .map((c) => {
                'id': c.id,
                'title': c.title,
                'category': c.category,
                'severity': c.severity,
                'durationMs': c.durationMs,
                'summary': c.summary,
                'recommendations': c.recommendations,
              })
          .toList(),
    };

    return DiagnosticReport(
      tool: 'SingBox UI Built-in Diagnostics',
      version: '1.4.0',
      generatedAt: DateTime.now().toUtc().toIso8601String(),
      source: 'built-in',
      host: DiagnosticHostSnapshot(
        hostName: Platform.localHostname,
        configPath: configPath ?? '',
        configExists: configPath != null,
      ),
      passCount: pass,
      warnCount: warn,
      failCount: fail,
      infoCount: info,
      checks: checks,
      rawJson: const JsonEncoder.withIndent('  ').convert(map),
    );
  }
}
