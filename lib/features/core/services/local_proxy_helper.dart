import 'dart:async';
import 'dart:io';

class ProxyFetchResult {
  const ProxyFetchResult({
    required this.statusCode,
    required this.bodyBytes,
    required this.headers,
    required this.routeLabel,
    this.proxyUsed,
  });

  final int statusCode;
  final List<int> bodyBytes;
  final Map<String, String> headers;
  final String routeLabel;
  final String? proxyUsed;
}

class LocalProxyHelper {
  const LocalProxyHelper._();

  static const List<int> _commonLocalPorts = [10808, 7890, 7897, 10809, 10800];

  /// Normalizes a proxy URI or host:port into bare `host:port` for Dart `findProxy`
  /// and WinHTTP named proxy arguments.
  static String? normalizeHostPort(String? raw) {
    if (raw == null) return null;
    var s = raw.trim();
    if (s.isEmpty) return null;
    final lower = s.toLowerCase();
    if (lower.startsWith('http://')) {
      s = s.substring(7);
    } else if (lower.startsWith('https://')) {
      s = s.substring(8);
    } else if (lower.startsWith('socks5://')) {
      s = s.substring(9);
    } else if (lower.startsWith('socks://')) {
      s = s.substring(8);
    }
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.contains('=')) {
      // WinINET multi-protocol syntax: http=127.0.0.1:7890;https=127.0.0.1:7890
      final pairs = s.split(';');
      for (final p in pairs) {
        final idx = p.indexOf('=');
        if (idx <= 0) continue;
        final k = p.substring(0, idx).trim().toLowerCase();
        final v = p.substring(idx + 1).trim();
        if ((k == 'https' || k == 'http') && v.isNotEmpty) {
          return normalizeHostPort(v);
        }
      }
      return null;
    }
    return s.contains(':') ? s : null;
  }

  static Future<bool> isLocalPortOpen(
    String hostPort, {
    Duration timeout = const Duration(milliseconds: 220),
  }) async {
    final idx = hostPort.lastIndexOf(':');
    if (idx <= 0 || idx == hostPort.length - 1) return false;
    final host = hostPort.substring(0, idx);
    final port = int.tryParse(hostPort.substring(idx + 1));
    if (port == null || port <= 0 || port > 65535) return false;
    // Only fast-probe loopback hosts; assume remote env proxies are reachable.
    if (host != '127.0.0.1' && host != 'localhost') return true;
    try {
      final sock = await Socket.connect(host, port, timeout: timeout);
      sock.destroy();
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> readWindowsSystemProxy() async {
    if (!Platform.isWindows) return null;
    try {
      final res = await Process.run('reg', const [
        'query',
        r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings',
      ]).timeout(const Duration(seconds: 2));
      if (res.exitCode != 0) return null;
      final out = res.stdout.toString();
      final enableMatch = RegExp(r'ProxyEnable\s+REG_DWORD\s+0x([0-9a-fA-F]+)')
          .firstMatch(out);
      final enabled = enableMatch != null &&
          (int.tryParse(enableMatch.group(1)!, radix: 16) ?? 0) != 0;
      if (!enabled) return null;
      final serverMatch =
          RegExp(r'ProxyServer\s+REG_SZ\s+([^\r\n]+)').firstMatch(out);
      return normalizeHostPort(serverMatch?.group(1));
    } catch (_) {
      return null;
    }
  }

  /// Discovers reachable HTTP proxy `host:port` candidates in priority order.
  static Future<List<String>> detectProxyCandidates({
    int? preferredMixedPort,
    bool probeCommonPorts = true,
  }) async {
    final candidates = <String>[];
    final seen = <String>{};

    Future<void> addIfReachable(String? raw, {bool skipProbe = false}) async {
      final norm = normalizeHostPort(raw);
      if (norm == null || !seen.add(norm.toLowerCase())) return;
      if (skipProbe || await isLocalPortOpen(norm)) {
        candidates.add(norm);
      }
    }

    if (preferredMixedPort != null && preferredMixedPort > 0) {
      await addIfReachable('127.0.0.1:$preferredMixedPort');
    }

    for (final envKey in const [
      'HTTPS_PROXY',
      'https_proxy',
      'HTTP_PROXY',
      'http_proxy',
    ]) {
      final val = Platform.environment[envKey];
      if (val != null && val.trim().isNotEmpty) {
        await addIfReachable(val);
      }
    }

    final sysProxy = await readWindowsSystemProxy();
    if (sysProxy != null) {
      await addIfReachable(sysProxy);
    }

    if (probeCommonPorts) {
      for (final port in _commonLocalPorts) {
        if (preferredMixedPort == port) continue;
        await addIfReachable('127.0.0.1:$port');
      }
    }

    return candidates;
  }

  /// Performs an HTTP GET trying either proxy-first (when [preferProxy] is true)
  /// or direct-first with automatic fallback to detected local proxies.
  static Future<ProxyFetchResult> getBytesWithProxyFallback(
    Uri uri, {
    Map<String, String>? headers,
    int? preferredMixedPort,
    bool preferProxy = false,
    Duration timeout = const Duration(seconds: 15),
    int maxRedirects = 5,
    bool Function(String url)? validateUrl,
  }) async {
    final proxies = await detectProxyCandidates(
      preferredMixedPort: preferredMixedPort,
    );

    final routes = <String?>[];
    if (preferProxy && proxies.isNotEmpty) {
      routes.addAll(proxies);
      routes.add(null);
    } else {
      routes.add(null);
      routes.addAll(proxies);
    }

    Object? lastError;
    for (final proxy in routes) {
      final routeLabel = proxy == null ? '直连' : '代理 $proxy';
      final client = HttpClient()..connectionTimeout = timeout;
      client.findProxy = (_) => proxy == null ? 'DIRECT' : 'PROXY $proxy';
      try {
        var currentUri = uri;
        HttpClientResponse? activeRes;
        for (var hop = 0; hop < maxRedirects; hop++) {
          if (validateUrl != null && !validateUrl(currentUri.toString())) {
            throw StateError('Untrusted redirect target: $currentUri');
          }
          final req = await client.getUrl(currentUri).timeout(timeout);
          req.followRedirects = false;
          if (headers != null) {
            headers.forEach((k, v) => req.headers.set(k, v));
          }
          final res = await req.close().timeout(timeout);
          if (res.statusCode >= 300 && res.statusCode < 400) {
            final loc = res.headers.value(HttpHeaders.locationHeader);
            await res.drain<void>();
            if (loc == null || loc.isEmpty) {
              throw StateError('Redirect missing Location header');
            }
            currentUri = currentUri.resolve(loc);
            continue;
          }
          activeRes = res;
          break;
        }
        if (activeRes == null) {
          throw StateError('Too many redirects for $uri');
        }
        final chunks = <int>[];
        await for (final chunk in activeRes.timeout(timeout)) {
          chunks.addAll(chunk);
        }
        final respHeaders = <String, String>{};
        activeRes.headers.forEach((name, values) {
          respHeaders[name.toLowerCase()] = values.join('; ');
        });
        return ProxyFetchResult(
          statusCode: activeRes.statusCode,
          bodyBytes: chunks,
          headers: respHeaders,
          routeLabel: routeLabel,
          proxyUsed: proxy,
        );
      } catch (e) {
        lastError = e;
      } finally {
        client.close(force: true);
      }
    }

    throw lastError ?? const SocketException('All direct and proxy routes failed');
  }
}
