import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

class TrafficSample {
  const TrafficSample({required this.up, required this.down});

  final int up;
  final int down;
}

enum ConnectionCategory {
  proxy,
  direct,
  other,
}

class ActiveConnection {
  const ActiveConnection({
    required this.id,
    required this.host,
    required this.network,
    required this.chains,
    required this.upload,
    required this.download,
    required this.rule,
    required this.start,
    this.process = '',
    this.processPath = '',
    this.destinationIp = '',
    this.destinationPort = '',
    this.rulePayload = '',
  });

  final String id;
  final String host;
  final String network;
  final List<String> chains;
  final int upload;
  final int download;
  final String rule;
  final DateTime? start;
  final String process;
  final String processPath;
  final String destinationIp;
  final String destinationPort;
  final String rulePayload;

  /// Host portion without trailing `:port`, safe for IPv4, domains, and IPv6.
  String get rawHost {
    final trimmed = host.trim();
    if (trimmed.isEmpty || trimmed == 'unknown') return '';
    if (trimmed.startsWith('[')) {
      final endBracket = trimmed.indexOf(']');
      if (endBracket > 1) {
        return trimmed.substring(1, endBracket).trim();
      }
    }
    // Check if the full string is already a valid raw IPv6 literal without port.
    if (InternetAddress.tryParse(trimmed) != null) return trimmed;
    final colonCount = ':'.allMatches(trimmed).length;
    if (colonCount == 1) {
      final idx = trimmed.lastIndexOf(':');
      return trimmed.substring(0, idx).trim();
    }
    return trimmed;
  }

  /// True when [rawHost] looks like a DNS hostname rather than a raw IP address.
  bool get isDomainHost {
    final h = rawHost;
    if (h.isEmpty || !h.contains('.')) return false;
    return InternetAddress.tryParse(h) == null;
  }

  /// True when traffic routes through a proxy outbound rather than direct/dns/block/reject.
  bool get isProxied {
    if (chains.isEmpty) return false;
    return !chains.any((c) {
      final low = c.trim().toLowerCase();
      return low == 'direct' ||
          low == 'dns' ||
          low == 'dns-out' ||
          low == 'block' ||
          low == 'reject';
    });
  }

  /// True when traffic is explicitly rejected or blocked.
  bool get isRejected {
    return chains.any((c) {
      final low = c.trim().toLowerCase();
      return low == 'reject' || low == 'block';
    });
  }

  /// True when traffic routes directly without going through a proxy or block outbound.
  bool get isDirect {
    if (isProxied || isRejected) return false;
    return chains.any((c) => c.trim().toLowerCase() == 'direct');
  }

  ConnectionCategory get category {
    if (isProxied) return ConnectionCategory.proxy;
    if (isDirect) return ConnectionCategory.direct;
    return ConnectionCategory.other;
  }

  static String _extractProcessName(String rawPath) {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty) return '';
    final parts = trimmed.split(RegExp(r'[\\/]'));
    return parts.isNotEmpty ? parts.last.trim() : trimmed;
  }

  factory ActiveConnection.fromJson(Map<String, dynamic> json) {
    final metadata =
        Map<String, dynamic>.from(json['metadata'] as Map? ?? const {});
    final dstIp = (metadata['destinationIP'] ?? '').toString().trim();
    final port = (metadata['destinationPort'] ?? '').toString().trim();
    final rawMetaHost = (metadata['host'] ?? '').toString().trim();
    final host = rawMetaHost.isNotEmpty ? rawMetaHost : dstIp;
    final fullHost = port.isNotEmpty && host.isNotEmpty ? '$host:$port' : host;
    final procPath =
        (metadata['processPath'] ?? metadata['process_path'] ?? '')
            .toString()
            .trim();
    var procName =
        (metadata['process'] ?? metadata['processName'] ?? '')
            .toString()
            .trim();
    if (procName.isEmpty && procPath.isNotEmpty) {
      procName = _extractProcessName(procPath);
    }
    return ActiveConnection(
      id: (json['id'] ?? '').toString(),
      host: fullHost.isEmpty ? 'unknown' : fullHost,
      network: (metadata['network'] ?? '').toString().toUpperCase(),
      chains:
          (json['chains'] as List? ?? const []).map((e) => e.toString()).toList(),
      upload: (json['upload'] as num?)?.toInt() ?? 0,
      download: (json['download'] as num?)?.toInt() ?? 0,
      rule: (json['rule'] ?? '').toString(),
      start: DateTime.tryParse((json['start'] ?? '').toString()),
      process: procName,
      processPath: procPath,
      destinationIp: dstIp,
      destinationPort: port,
      rulePayload: (json['rulePayload'] ?? '').toString(),
    );
  }
}

class ConnectionsSnapshot {
  const ConnectionsSnapshot({
    required this.uploadTotal,
    required this.downloadTotal,
    required this.connections,
  });

  final int uploadTotal;
  final int downloadTotal;
  final List<ActiveConnection> connections;
}

class ClashApiClient {
  ClashApiClient({required this.port});

  final int port;

  String get _baseUrl => 'http://127.0.0.1:$port';

  Stream<TrafficSample> streamTraffic() async* {
    final client = http.Client();
    try {
      final request = http.Request('GET', Uri.parse('$_baseUrl/traffic'));
      final response = await client.send(request);
      if (response.statusCode != 200) {
        return;
      }
      await for (final line in response.stream
          .transform(utf8.decoder)
          .transform(const LineSplitter())) {
        final trimmed = line.trim();
        if (trimmed.isEmpty) continue;
        try {
          final data = jsonDecode(trimmed);
          if (data is Map) {
            yield TrafficSample(
              up: (data['up'] as num?)?.toInt() ?? 0,
              down: (data['down'] as num?)?.toInt() ?? 0,
            );
          }
        } catch (_) {
          // Ignore malformed chunk
        }
      }
    } finally {
      client.close();
    }
  }

  Future<ConnectionsSnapshot> getConnections() async {
    final response = await http
        .get(Uri.parse('$_baseUrl/connections'))
        .timeout(const Duration(seconds: 4));
    if (response.statusCode != 200) {
      throw HttpException('Clash API /connections HTTP ${response.statusCode}');
    }
    final map = jsonDecode(response.body) as Map<String, dynamic>;
    final list = (map['connections'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => ActiveConnection.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    return ConnectionsSnapshot(
      uploadTotal: (map['uploadTotal'] as num?)?.toInt() ?? 0,
      downloadTotal: (map['downloadTotal'] as num?)?.toInt() ?? 0,
      connections: list,
    );
  }

  Future<bool> closeConnection(String id) async {
    if (id.trim().isEmpty) return false;
    final encodedId = Uri.encodeComponent(id.trim());
    try {
      final response = await http
          .delete(Uri.parse('$_baseUrl/connections/$encodedId'))
          .timeout(const Duration(seconds: 4));
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<bool> closeAllConnections() async {
    try {
      final response = await http
          .delete(Uri.parse('$_baseUrl/connections'))
          .timeout(const Duration(seconds: 4));
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (_) {
      return false;
    }
  }

  Future<String?> getSelectedProxyName(String groupTag) async {
    final encodedGroup = Uri.encodeComponent(groupTag);
    try {
      final response = await http
          .get(Uri.parse('$_baseUrl/proxies/$encodedGroup'))
          .timeout(const Duration(seconds: 4));
      if (response.statusCode != 200) return null;
      final map = jsonDecode(response.body);
      if (map is Map && map['now'] is String) {
        return map['now'] as String;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> selectProxy(String group, String nodeTag) async {
    final encodedGroup = Uri.encodeComponent(group);
    final response = await http
        .put(
          Uri.parse('$_baseUrl/proxies/$encodedGroup'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({'name': nodeTag}),
        )
        .timeout(const Duration(seconds: 5));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('Failed to switch node (HTTP ${response.statusCode})');
    }
  }

  Future<void> setRoutingMode(String mode) async {
    final response = await http
        .patch(
          Uri.parse('$_baseUrl/configs'),
          headers: const {'Content-Type': 'application/json'},
          body: jsonEncode({'mode': mode}),
        )
        .timeout(const Duration(seconds: 5));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw HttpException('Failed to set routing mode (HTTP ${response.statusCode})');
    }
  }

  Future<int?> testDelay(
    String nodeTag, {
    String url = 'https://www.gstatic.com/generate_204',
    int timeoutMs = 6000,
  }) async {
    final encodedTag = Uri.encodeComponent(nodeTag);
    final uri = Uri.parse('$_baseUrl/proxies/$encodedTag/delay').replace(
      queryParameters: {
        'url': url,
        'timeout': timeoutMs.toString(),
      },
    );
    try {
      final response = await http
          .get(uri)
          .timeout(Duration(milliseconds: timeoutMs + 2000));
      if (response.statusCode != 200) return null;
      final map = jsonDecode(response.body);
      if (map is Map && map['delay'] is num) {
        return (map['delay'] as num).toInt();
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Verifies proxy connectivity and fetches public exit IP through the local
  /// mixed proxy, with automatic fallback endpoints.
  static Future<
      ({
        bool reachable,
        String? ip,
        int? latencyMs,
        String? probeUrl,
        String? error,
      })> verifyExitIp(
    int mixedPort, {
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final client = HttpClient();
    client.connectionTimeout = timeout;
    client.findProxy = (_) => 'PROXY 127.0.0.1:$mixedPort';
    try {
      int? latency;
      bool reachable = false;
      String? hitProbeUrl;
      String? lastErr;

      const probeUrls = [
        'https://www.gstatic.com/generate_204',
        'https://cp.cloudflare.com/generate_204',
      ];
      for (final probe in probeUrls) {
        try {
          final sw = Stopwatch()..start();
          final req = await client.getUrl(Uri.parse(probe)).timeout(timeout);
          final res = await req.close().timeout(timeout);
          await res.drain<void>();
          sw.stop();
          if (res.statusCode == 204 || res.statusCode == 200) {
            latency = sw.elapsedMilliseconds;
            reachable = true;
            hitProbeUrl = probe;
            break;
          }
          lastErr = 'HTTP ${res.statusCode} ($probe)';
        } catch (e) {
          lastErr = e.toString();
        }
      }

      String? exitIp;
      try {
        final reqIp = await client
            .getUrl(Uri.parse('https://api.ipify.org?format=json'))
            .timeout(timeout);
        final resIp = await reqIp.close().timeout(timeout);
        final body = await resIp.transform(utf8.decoder).join().timeout(timeout);
        if (resIp.statusCode == 200) {
          final decoded = jsonDecode(body);
          if (decoded is Map && decoded['ip'] is String) {
            exitIp = decoded['ip'] as String;
            reachable = true;
          }
        } else {
          lastErr ??= 'HTTP ${resIp.statusCode}';
        }
      } catch (e) {
        lastErr ??= e.toString();
      }

      if (exitIp == null) {
        try {
          final reqTrace = await client
              .getUrl(Uri.parse('https://1.1.1.1/cdn-cgi/trace'))
              .timeout(timeout);
          final resTrace = await reqTrace.close().timeout(timeout);
          final body =
              await resTrace.transform(utf8.decoder).join().timeout(timeout);
          if (resTrace.statusCode == 200) {
            for (final line in const LineSplitter().convert(body)) {
              if (line.startsWith('ip=')) {
                final candidate = line.substring(3).trim();
                if (candidate.isNotEmpty) {
                  exitIp = candidate;
                  reachable = true;
                  break;
                }
              }
            }
          }
        } catch (_) {}
      }

      return (
        reachable: reachable,
        ip: exitIp,
        latencyMs: latency,
        probeUrl: hitProbeUrl,
        error: reachable ? null : lastErr,
      );
    } catch (e) {
      return (
        reachable: false,
        ip: null,
        latencyMs: null,
        probeUrl: null,
        error: e.toString(),
      );
    } finally {
      client.close(force: true);
    }
  }
}
