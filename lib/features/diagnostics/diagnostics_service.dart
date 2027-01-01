import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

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
  }) async {
    final exe = await findDebugExePath();
    final cfgPath = await findConfigPath();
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
          return DiagnosticReport.fromDebugExeJson(out.substring(jsonStart));
        }
      } catch (_) {
        // Fall through to built-in cross-platform probes if debug.exe fails.
      }
    }
    return _runBuiltInDiagnostics(
      settings: settings,
      engine: engine,
      configJson: configJson,
      configPath: cfgPath,
    );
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
