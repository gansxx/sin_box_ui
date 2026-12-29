import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

class TrafficSample {
  const TrafficSample({required this.up, required this.down});

  final int up;
  final int down;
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
  });

  final String id;
  final String host;
  final String network;
  final List<String> chains;
  final int upload;
  final int download;
  final String rule;
  final DateTime? start;

  factory ActiveConnection.fromJson(Map<String, dynamic> json) {
    final metadata = Map<String, dynamic>.from(json['metadata'] as Map? ?? const {});
    final host = (metadata['host'] ?? '').toString().isNotEmpty
        ? metadata['host'].toString()
        : (metadata['destinationIP'] ?? '').toString();
    final port = (metadata['destinationPort'] ?? '').toString();
    final fullHost = port.isNotEmpty && host.isNotEmpty ? '$host:$port' : host;
    return ActiveConnection(
      id: (json['id'] ?? '').toString(),
      host: fullHost.isEmpty ? 'unknown' : fullHost,
      network: (metadata['network'] ?? '').toString().toUpperCase(),
      chains: (json['chains'] as List? ?? const []).map((e) => e.toString()).toList(),
      upload: (json['upload'] as num?)?.toInt() ?? 0,
      download: (json['download'] as num?)?.toInt() ?? 0,
      rule: (json['rule'] ?? '').toString(),
      start: DateTime.tryParse((json['start'] ?? '').toString()),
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

  /// Fetches the public exit IP and optional latency through the local mixed proxy.
  static Future<({String? ip, int? latencyMs, String? error})> verifyExitIp(
    int mixedPort, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final client = HttpClient();
    client.connectionTimeout = timeout;
    client.findProxy = (_) => 'PROXY 127.0.0.1:$mixedPort';
    try {
      final sw = Stopwatch()..start();
      final req204 = await client
          .getUrl(Uri.parse('https://www.gstatic.com/generate_204'))
          .timeout(timeout);
      final res204 = await req204.close().timeout(timeout);
      await res204.drain<void>();
      sw.stop();
      final latency = (res204.statusCode == 204 || res204.statusCode == 200)
          ? sw.elapsedMilliseconds
          : null;

      final reqIp = await client
          .getUrl(Uri.parse('https://api.ipify.org?format=json'))
          .timeout(timeout);
      final resIp = await reqIp.close().timeout(timeout);
      final body = await resIp.transform(utf8.decoder).join().timeout(timeout);
      if (resIp.statusCode == 200) {
        final decoded = jsonDecode(body);
        if (decoded is Map && decoded['ip'] is String) {
          return (
            ip: decoded['ip'] as String,
            latencyMs: latency,
            error: null,
          );
        }
      }
      return (
        ip: null,
        latencyMs: latency,
        error: 'HTTP ${resIp.statusCode}',
      );
    } catch (e) {
      return (ip: null, latencyMs: null, error: e.toString());
    } finally {
      client.close(force: true);
    }
  }
}
