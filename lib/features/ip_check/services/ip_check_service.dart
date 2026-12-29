import 'dart:convert';
import 'dart:io';

import '../models/ip_check_models.dart';

enum IpCheckMode {
  proxy,
  direct,
  custom,
}

class IpCheckService {
  const IpCheckService();

  static const Duration _sourceTimeout = Duration(seconds: 8);
  static const String _userAgent = 'SingBoxUI/1.0';

  static HttpClient _createClient({required bool useProxy, int? mixedPort}) {
    final client = HttpClient()
      ..connectionTimeout = _sourceTimeout
      ..userAgent = _userAgent;
    if (useProxy && mixedPort != null && mixedPort > 0) {
      client.findProxy = (_) => 'PROXY 127.0.0.1:$mixedPort';
    } else {
      client.findProxy = (_) => 'DIRECT';
    }
    return client;
  }

  static Future<({String body, int statusCode, int latencyMs})> _get(
    String url, {
    required bool useProxy,
    int? mixedPort,
    Duration timeout = _sourceTimeout,
  }) async {
    final client = _createClient(useProxy: useProxy, mixedPort: mixedPort);
    final sw = Stopwatch()..start();
    try {
      final req = await client.getUrl(Uri.parse(url)).timeout(timeout);
      req.headers.set(HttpHeaders.userAgentHeader, _userAgent);
      req.headers.set(HttpHeaders.acceptHeader, 'application/json, text/plain, */*');
      final res = await req.close().timeout(timeout);
      final body = await res.transform(utf8.decoder).join().timeout(timeout);
      sw.stop();
      return (
        body: body,
        statusCode: res.statusCode,
        latencyMs: sw.elapsedMilliseconds,
      );
    } finally {
      client.close(force: true);
    }
  }

  // ---------------------------------------------------------------------------
  // Pure parsers (also unit-tested directly against real API response shapes)
  // ---------------------------------------------------------------------------

  static Map<String, String> parseCloudflareTrace(String body) {
    final map = <String, String>{};
    for (final line in body.split(RegExp(r'\r?\n'))) {
      final idx = line.indexOf('=');
      if (idx <= 0) continue;
      final k = line.substring(0, idx).trim();
      final v = line.substring(idx + 1).trim();
      if (k.isNotEmpty) map[k] = v;
    }
    return map;
  }

  static IpSourceResult parseIpPure(
    Map<String, dynamic> data, {
    required int latencyMs,
    String endpoint = 'https://my.ippure.com/v1/info',
  }) {
    final isResidential = data['isResidential'] is bool
        ? data['isResidential'] as bool
        : null;
    final isBroadcast = data['isBroadcast'] is bool
        ? data['isBroadcast'] as bool
        : null;
    final fraudScore = (data['fraudScore'] as num?)?.toInt();
    final asnRaw = data['asn'];
    final ipType = isResidential == null
        ? IpKind.unknown
        : (isResidential ? IpKind.residential : IpKind.datacenter);

    return IpSourceResult(
      sourceName: 'IPPure',
      endpoint: endpoint,
      success: true,
      latencyMs: latencyMs,
      ip: data['ip']?.toString(),
      country: data['country']?.toString(),
      countryCode: data['countryCode']?.toString(),
      region: data['region']?.toString(),
      city: data['city']?.toString(),
      timezone: data['timezone']?.toString(),
      asn: asnRaw != null ? 'AS$asnRaw' : null,
      org: data['asOrganization']?.toString(),
      ipType: ipType,
      isHosting: isResidential == null ? null : !isResidential,
      isBroadcast: isBroadcast,
      riskScore: fraudScore?.clamp(0, 100),
      extraNote: isBroadcast == null
          ? null
          : (isBroadcast ? 'Broadcast IP' : 'Native IP'),
    );
  }

  static IpSourceResult parseProxyCheck(
    String targetIp,
    Map<String, dynamic> data, {
    required int latencyMs,
    required String endpoint,
  }) {
    final status = data['status']?.toString().toLowerCase();
    if (status != 'ok') {
      return IpSourceResult(
        sourceName: 'proxycheck.io',
        endpoint: endpoint,
        success: false,
        latencyMs: latencyMs,
        error: data['message']?.toString() ?? 'status=$status',
      );
    }
    final entry = data[targetIp];
    if (entry is! Map) {
      return IpSourceResult(
        sourceName: 'proxycheck.io',
        endpoint: endpoint,
        success: false,
        latencyMs: latencyMs,
        error: 'Missing IP payload',
      );
    }
    final m = Map<String, dynamic>.from(entry);
    final rawType = (m['type'] ?? '').toString();
    final lowerType = rawType.toLowerCase();
    final isHosting = lowerType.contains('hosting') ||
        lowerType.contains('business') ||
        lowerType.contains('cloud');
    final isProxy = (m['proxy'] ?? '').toString().toLowerCase() == 'yes';
    final isVpn = lowerType.contains('vpn');
    final isTor = lowerType.contains('tor');
    final ipType = isHosting
        ? IpKind.datacenter
        : (lowerType.contains('residential')
            ? IpKind.residential
            : (lowerType.contains('wireless') || lowerType.contains('mobile')
                ? IpKind.mobile
                : IpKind.unknown));

    return IpSourceResult(
      sourceName: 'proxycheck.io',
      endpoint: endpoint,
      success: true,
      latencyMs: latencyMs,
      ip: targetIp,
      country: m['country']?.toString(),
      countryCode: m['isocode']?.toString(),
      region: m['region']?.toString(),
      city: m['city']?.toString(),
      timezone: m['timezone']?.toString(),
      asn: m['asn']?.toString(),
      org: m['organisation']?.toString(),
      isp: m['provider']?.toString(),
      cidr: m['range']?.toString(),
      ipType: ipType,
      isProxy: isProxy,
      isVpn: isVpn,
      isTor: isTor,
      isHosting: isHosting,
      riskScore: (m['risk'] as num?)?.toInt().clamp(0, 100),
      extraNote: rawType.isNotEmpty ? 'type=$rawType' : null,
    );
  }

  static IpSourceResult parseIpQuery(
    Map<String, dynamic> data, {
    required int latencyMs,
    required String endpoint,
  }) {
    final ispObj = Map<String, dynamic>.from(data['isp'] as Map? ?? const {});
    final locObj =
        Map<String, dynamic>.from(data['location'] as Map? ?? const {});
    final riskObj = Map<String, dynamic>.from(data['risk'] as Map? ?? const {});

    final isDc = riskObj['is_datacenter'] as bool?;
    final isMobile = riskObj['is_mobile'] as bool?;
    final ipType = isDc == true
        ? IpKind.datacenter
        : (isMobile == true
            ? IpKind.mobile
            : (isDc == false ? IpKind.residential : IpKind.unknown));

    return IpSourceResult(
      sourceName: 'ipquery.io',
      endpoint: endpoint,
      success: true,
      latencyMs: latencyMs,
      ip: data['ip']?.toString(),
      country: locObj['country']?.toString(),
      countryCode: locObj['country_code']?.toString(),
      region: locObj['state']?.toString(),
      city: locObj['city']?.toString(),
      timezone: locObj['timezone']?.toString(),
      asn: ispObj['asn']?.toString(),
      org: ispObj['org']?.toString(),
      isp: ispObj['isp']?.toString(),
      ipType: ipType,
      isProxy: riskObj['is_proxy'] as bool?,
      isVpn: riskObj['is_vpn'] as bool?,
      isTor: riskObj['is_tor'] as bool?,
      isHosting: isDc,
      riskScore: (riskObj['risk_score'] as num?)?.toInt().clamp(0, 100),
    );
  }

  static IpSourceResult parseIpWhoIs(
    Map<String, dynamic> data, {
    required int latencyMs,
    required String endpoint,
  }) {
    if (data['success'] == false) {
      return IpSourceResult(
        sourceName: 'ipwho.is',
        endpoint: endpoint,
        success: false,
        latencyMs: latencyMs,
        error: data['message']?.toString() ?? 'success=false',
      );
    }
    final conn =
        Map<String, dynamic>.from(data['connection'] as Map? ?? const {});
    final tz = Map<String, dynamic>.from(data['timezone'] as Map? ?? const {});
    final flag = Map<String, dynamic>.from(data['flag'] as Map? ?? const {});
    final sec = Map<String, dynamic>.from(data['security'] as Map? ?? const {});

    final connType = (conn['type'] ?? '').toString().toLowerCase();
    final isHosting = connType == 'hosting' || (sec['hosting'] == true);
    final ipType = isHosting
        ? IpKind.datacenter
        : (connType == 'isp' || connType == 'residential'
            ? IpKind.residential
            : IpKind.unknown);

    return IpSourceResult(
      sourceName: 'ipwho.is',
      endpoint: endpoint,
      success: true,
      latencyMs: latencyMs,
      ip: data['ip']?.toString(),
      country: data['country']?.toString(),
      countryCode: data['country_code']?.toString(),
      region: data['region']?.toString(),
      city: data['city']?.toString(),
      timezone: tz['id']?.toString(),
      flagEmoji: flag['emoji']?.toString(),
      asn: conn['asn'] != null ? 'AS${conn['asn']}' : null,
      org: conn['org']?.toString(),
      isp: conn['isp']?.toString(),
      rir: conn['rir']?.toString().toUpperCase(),
      ipType: ipType,
      isProxy: sec['proxy'] as bool?,
      isVpn: sec['vpn'] as bool?,
      isTor: sec['tor'] as bool?,
      isHosting: isHosting ? true : (connType.isNotEmpty ? false : null),
      extraNote: connType.isNotEmpty ? 'type=$connType' : null,
    );
  }

  static IpSourceResult parseIpGuide(
    Map<String, dynamic> data, {
    required int latencyMs,
    required String endpoint,
  }) {
    final net = Map<String, dynamic>.from(data['network'] as Map? ?? const {});
    final asObj = Map<String, dynamic>.from(
        net['autonomous_system'] as Map? ?? const {});
    final loc = Map<String, dynamic>.from(data['location'] as Map? ?? const {});

    final asnNum = asObj['asn'];
    final asnCountry = asObj['country']?.toString();

    return IpSourceResult(
      sourceName: 'ip.guide',
      endpoint: endpoint,
      success: true,
      latencyMs: latencyMs,
      ip: data['ip']?.toString(),
      country: loc['country']?.toString(),
      city: loc['city']?.toString(),
      timezone: loc['timezone']?.toString(),
      asn: asnNum != null ? 'AS$asnNum' : null,
      asnCountry: asnCountry,
      org: asObj['organization']?.toString(),
      isp: asObj['name']?.toString(),
      cidr: net['cidr']?.toString(),
      rir: asObj['rir']?.toString().toUpperCase(),
      extraNote: asnCountry != null ? 'ASN country=$asnCountry' : null,
    );
  }

  static IpSourceResult parseIpApiCom(
    Map<String, dynamic> data, {
    required int latencyMs,
    required String endpoint,
  }) {
    if (data['status']?.toString() != 'success') {
      return IpSourceResult(
        sourceName: 'ip-api.com',
        endpoint: endpoint,
        success: false,
        latencyMs: latencyMs,
        error: data['message']?.toString() ?? 'status!=success',
      );
    }
    final hosting = data['hosting'] as bool?;
    final mobile = data['mobile'] as bool?;
    final ipType = hosting == true
        ? IpKind.datacenter
        : (mobile == true
            ? IpKind.mobile
            : (hosting == false ? IpKind.residential : IpKind.unknown));
    final asStr = data['as']?.toString() ?? '';
    final asn = asStr.isNotEmpty ? asStr.split(' ').first : null;

    return IpSourceResult(
      sourceName: 'ip-api.com',
      endpoint: endpoint,
      success: true,
      latencyMs: latencyMs,
      ip: data['query']?.toString(),
      country: data['country']?.toString(),
      countryCode: data['countryCode']?.toString(),
      region: data['regionName']?.toString(),
      city: data['city']?.toString(),
      asn: asn,
      org: data['org']?.toString(),
      isp: data['isp']?.toString(),
      ipType: ipType,
      isProxy: data['proxy'] as bool?,
      isHosting: hosting,
      extraNote: 'HTTP only (free tier)',
    );
  }

  /// Combines multiple provider results into a single transparent report.
  static IpCheckReport aggregateReport({
    required bool viaProxy,
    required bool isCustomIp,
    int? proxyPort,
    String? ipv4,
    String? ipv6,
    String? directIpv4,
    Map<String, String> cfTrace = const {},
    required List<IpSourceResult> sources,
    required List<ServiceReachabilityResult> reachability,
  }) {
    String? firstNonEmpty(Iterable<String?> items) {
      for (final item in items) {
        if (item != null && item.trim().isNotEmpty) return item.trim();
      }
      return null;
    }

    final ok = sources.where((s) => s.success).toList();
    final country = firstNonEmpty(ok.map((s) => s.country));
    final countryCode = firstNonEmpty([
      ...ok.map((s) => s.countryCode),
      cfTrace['loc'],
    ])?.toUpperCase();
    final region = firstNonEmpty(ok.map((s) => s.region));
    final city = firstNonEmpty(ok.map((s) => s.city));
    final timezone = firstNonEmpty(ok.map((s) => s.timezone));
    final flagEmoji = firstNonEmpty(ok.map((s) => s.flagEmoji));
    final asn = firstNonEmpty(ok.map((s) => s.asn));
    final org = firstNonEmpty(ok.map((s) => s.org));
    final isp = firstNonEmpty(ok.map((s) => s.isp));
    final cidr = firstNonEmpty(ok.map((s) => s.cidr));
    final rir = firstNonEmpty(ok.map((s) => s.rir));

    final dcVotes = ok.where((s) => s.ipType == IpKind.datacenter).length;
    final resVotes = ok.where((s) => s.ipType == IpKind.residential).length;
    final mobVotes = ok.where((s) => s.ipType == IpKind.mobile).length;

    IpKind ipType = IpKind.unknown;
    if (dcVotes > 0 && dcVotes >= resVotes && dcVotes >= mobVotes) {
      ipType = IpKind.datacenter;
    } else if (mobVotes > 0 && mobVotes >= resVotes) {
      ipType = IpKind.mobile;
    } else if (resVotes > 0) {
      ipType = IpKind.residential;
    }

    final isProxy = ok.any((s) => s.isProxy == true);
    final isVpn = ok.any((s) => s.isVpn == true);
    final isTor = ok.any((s) => s.isTor == true);
    final isHosting = ok.any((s) => s.isHosting == true) || ipType == IpKind.datacenter;

    // Native vs Broadcast cross-check:
    // Prefer IPPure's explicit `isBroadcast`, fall back to comparing ASN country vs Geo country (ip.guide).
    bool? isNativeIp;
    for (final s in ok) {
      if (s.isBroadcast != null) {
        isNativeIp = !s.isBroadcast!;
        break;
      }
    }
    if (isNativeIp == null && countryCode != null) {
      final asnCountry = firstNonEmpty(ok.map((s) => s.asnCountry))?.toUpperCase();
      if (asnCountry != null && asnCountry.length == 2) {
        isNativeIp = asnCountry == countryCode;
      }
    }

    // Composite risk score (0–100): transparent average + consensus penalties
    final numericScores = ok
        .map((s) => s.riskScore)
        .whereType<int>()
        .toList();
    double score;
    if (numericScores.isNotEmpty) {
      score = numericScores.reduce((a, b) => a + b) / numericScores.length;
    } else {
      score = 0;
    }
    if (isProxy || isVpn) score += 20;
    if (isHosting && numericScores.isEmpty) score += 30;
    if (isHosting && numericScores.isNotEmpty && score < 30) score += 15;
    if (isNativeIp == false) score += 10;
    if (isTor && score < 80) score = 80;

    final finalScore = score.round().clamp(0, 100);
    final riskLevel = finalScore < 30
        ? IpRiskLevel.low
        : (finalScore < 65 ? IpRiskLevel.medium : IpRiskLevel.high);

    return IpCheckReport(
      checkedAt: DateTime.now(),
      viaProxy: viaProxy,
      isCustomIp: isCustomIp,
      proxyPort: proxyPort,
      ipv4: ipv4,
      ipv6: ipv6,
      directIpv4: directIpv4,
      cloudflareColo: cfTrace['colo'],
      cloudflareWarp: cfTrace['warp'],
      tlsVersion: cfTrace['tls'],
      country: country,
      countryCode: countryCode,
      flagEmoji: flagEmoji,
      region: region,
      city: city,
      timezone: timezone,
      asn: asn,
      org: org,
      isp: isp,
      cidr: cidr,
      rir: rir,
      ipType: ipType,
      isNativeIp: isNativeIp,
      isProxy: isProxy,
      isVpn: isVpn,
      isTor: isTor,
      isHosting: isHosting,
      compositeRiskScore: finalScore,
      riskLevel: riskLevel,
      sources: sources,
      reachability: reachability,
    );
  }

  // ---------------------------------------------------------------------------
  // Live multi-source execution
  // ---------------------------------------------------------------------------

  Future<IpCheckReport> runCheck({
    required bool useProxy,
    int? mixedPort,
    String? customIp,
  }) async {
    final trimmedCustom = customIp?.trim() ?? '';
    final isCustom = trimmedCustom.isNotEmpty;

    String? ipv4;
    String? ipv6;
    String? directIpv4;
    Map<String, String> cfTrace = const {};

    if (isCustom) {
      ipv4 = trimmedCustom;
    } else {
      final discovery = await Future.wait([
        _fetchCloudflareTrace(useProxy: useProxy, mixedPort: mixedPort),
        _fetchIpify('https://api.ipify.org?format=json',
            useProxy: useProxy, mixedPort: mixedPort),
        _fetchIpify('https://api64.ipify.org?format=json',
            useProxy: useProxy, mixedPort: mixedPort),
        if (useProxy)
          _fetchIpify('https://api.ipify.org?format=json', useProxy: false)
        else
          Future<String?>.value(null),
      ]);

      cfTrace = discovery[0] as Map<String, String>;
      final v4 = discovery[1] as String?;
      final v6Candidate = discovery[2] as String?;
      directIpv4 = discovery[3] as String?;

      ipv4 = (cfTrace['ip'] != null && !cfTrace['ip']!.contains(':'))
          ? cfTrace['ip']
          : v4;
      if (v6Candidate != null && v6Candidate.contains(':')) {
        ipv6 = v6Candidate;
      } else if (cfTrace['ip'] != null && cfTrace['ip']!.contains(':')) {
        ipv6 = cfTrace['ip'];
      }
      ipv4 ??= v6Candidate;
    }

    final targetIp = isCustom ? trimmedCustom : (ipv4 ?? ipv6 ?? '');
    if (targetIp.isEmpty) {
      throw StateError(
        useProxy
            ? 'Failed to detect exit IP through proxy 127.0.0.1:$mixedPort'
            : 'Failed to detect public IP address',
      );
    }

    final sourceFutures = <Future<IpSourceResult>>[
      if (!isCustom) _queryIpPure(useProxy: useProxy, mixedPort: mixedPort),
      _queryProxyCheck(targetIp, useProxy: useProxy, mixedPort: mixedPort),
      _queryIpQuery(targetIp, useProxy: useProxy, mixedPort: mixedPort),
      _queryIpWhoIs(targetIp, useProxy: useProxy, mixedPort: mixedPort),
      _queryIpGuide(targetIp, useProxy: useProxy, mixedPort: mixedPort),
      _queryIpApiCom(targetIp, useProxy: useProxy, mixedPort: mixedPort),
    ];

    final reachabilityFuture = isCustom
        ? Future<List<ServiceReachabilityResult>>.value(const [])
        : _runReachabilityProbes(useProxy: useProxy, mixedPort: mixedPort);

    final results = await Future.wait([
      Future.wait(sourceFutures),
      reachabilityFuture,
    ]);

    return aggregateReport(
      viaProxy: useProxy,
      isCustomIp: isCustom,
      proxyPort: useProxy ? mixedPort : null,
      ipv4: ipv4,
      ipv6: ipv6,
      directIpv4: directIpv4,
      cfTrace: cfTrace,
      sources: results[0] as List<IpSourceResult>,
      reachability: results[1] as List<ServiceReachabilityResult>,
    );
  }

  Future<Map<String, String>> _fetchCloudflareTrace({
    required bool useProxy,
    int? mixedPort,
  }) async {
    try {
      final res = await _get(
        'https://1.1.1.1/cdn-cgi/trace',
        useProxy: useProxy,
        mixedPort: mixedPort,
      );
      if (res.statusCode == 200) return parseCloudflareTrace(res.body);
    } catch (_) {}
    return const {};
  }

  Future<String?> _fetchIpify(
    String url, {
    required bool useProxy,
    int? mixedPort,
  }) async {
    try {
      final res = await _get(url, useProxy: useProxy, mixedPort: mixedPort);
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body);
        if (decoded is Map && decoded['ip'] is String) {
          return decoded['ip'] as String;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<IpSourceResult> _queryIpPure({
    required bool useProxy,
    int? mixedPort,
  }) async {
    const endpoint = 'https://my.ippure.com/v1/info';
    final sw = Stopwatch()..start();
    try {
      final res = await _get(endpoint, useProxy: useProxy, mixedPort: mixedPort);
      sw.stop();
      if (res.statusCode != 200) {
        return IpSourceResult(
          sourceName: 'IPPure',
          endpoint: endpoint,
          success: false,
          latencyMs: res.latencyMs,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = Map<String, dynamic>.from(jsonDecode(res.body) as Map);
      return parseIpPure(data, latencyMs: res.latencyMs, endpoint: endpoint);
    } catch (e) {
      sw.stop();
      return IpSourceResult(
        sourceName: 'IPPure',
        endpoint: endpoint,
        success: false,
        latencyMs: sw.elapsedMilliseconds,
        error: e.toString(),
      );
    }
  }

  Future<IpSourceResult> _queryProxyCheck(
    String ip, {
    required bool useProxy,
    int? mixedPort,
  }) async {
    final endpoint = 'https://proxycheck.io/v2/$ip?vpn=1&asn=1&risk=1';
    final sw = Stopwatch()..start();
    try {
      final res = await _get(endpoint, useProxy: useProxy, mixedPort: mixedPort);
      sw.stop();
      if (res.statusCode != 200) {
        return IpSourceResult(
          sourceName: 'proxycheck.io',
          endpoint: endpoint,
          success: false,
          latencyMs: res.latencyMs,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = Map<String, dynamic>.from(jsonDecode(res.body) as Map);
      return parseProxyCheck(ip, data, latencyMs: res.latencyMs, endpoint: endpoint);
    } catch (e) {
      sw.stop();
      return IpSourceResult(
        sourceName: 'proxycheck.io',
        endpoint: endpoint,
        success: false,
        latencyMs: sw.elapsedMilliseconds,
        error: e.toString(),
      );
    }
  }

  Future<IpSourceResult> _queryIpQuery(
    String ip, {
    required bool useProxy,
    int? mixedPort,
  }) async {
    final endpoint = 'https://api.ipquery.io/$ip';
    final sw = Stopwatch()..start();
    try {
      final res = await _get(endpoint, useProxy: useProxy, mixedPort: mixedPort);
      sw.stop();
      if (res.statusCode != 200) {
        return IpSourceResult(
          sourceName: 'ipquery.io',
          endpoint: endpoint,
          success: false,
          latencyMs: res.latencyMs,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = Map<String, dynamic>.from(jsonDecode(res.body) as Map);
      return parseIpQuery(data, latencyMs: res.latencyMs, endpoint: endpoint);
    } catch (e) {
      sw.stop();
      return IpSourceResult(
        sourceName: 'ipquery.io',
        endpoint: endpoint,
        success: false,
        latencyMs: sw.elapsedMilliseconds,
        error: e.toString(),
      );
    }
  }

  Future<IpSourceResult> _queryIpWhoIs(
    String ip, {
    required bool useProxy,
    int? mixedPort,
  }) async {
    final endpoint = 'https://ipwho.is/$ip';
    final sw = Stopwatch()..start();
    try {
      final res = await _get(endpoint, useProxy: useProxy, mixedPort: mixedPort);
      sw.stop();
      if (res.statusCode != 200) {
        return IpSourceResult(
          sourceName: 'ipwho.is',
          endpoint: endpoint,
          success: false,
          latencyMs: res.latencyMs,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = Map<String, dynamic>.from(jsonDecode(res.body) as Map);
      return parseIpWhoIs(data, latencyMs: res.latencyMs, endpoint: endpoint);
    } catch (e) {
      sw.stop();
      return IpSourceResult(
        sourceName: 'ipwho.is',
        endpoint: endpoint,
        success: false,
        latencyMs: sw.elapsedMilliseconds,
        error: e.toString(),
      );
    }
  }

  Future<IpSourceResult> _queryIpGuide(
    String ip, {
    required bool useProxy,
    int? mixedPort,
  }) async {
    final endpoint = 'https://ip.guide/$ip';
    final sw = Stopwatch()..start();
    try {
      final res = await _get(endpoint, useProxy: useProxy, mixedPort: mixedPort);
      sw.stop();
      if (res.statusCode != 200) {
        return IpSourceResult(
          sourceName: 'ip.guide',
          endpoint: endpoint,
          success: false,
          latencyMs: res.latencyMs,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = Map<String, dynamic>.from(jsonDecode(res.body) as Map);
      return parseIpGuide(data, latencyMs: res.latencyMs, endpoint: endpoint);
    } catch (e) {
      sw.stop();
      return IpSourceResult(
        sourceName: 'ip.guide',
        endpoint: endpoint,
        success: false,
        latencyMs: sw.elapsedMilliseconds,
        error: e.toString(),
      );
    }
  }

  Future<IpSourceResult> _queryIpApiCom(
    String ip, {
    required bool useProxy,
    int? mixedPort,
  }) async {
    final endpoint =
        'http://ip-api.com/json/$ip?fields=status,message,country,countryCode,regionName,city,isp,org,as,proxy,hosting,mobile,query';
    final sw = Stopwatch()..start();
    try {
      final res = await _get(endpoint, useProxy: useProxy, mixedPort: mixedPort);
      sw.stop();
      if (res.statusCode != 200) {
        return IpSourceResult(
          sourceName: 'ip-api.com',
          endpoint: endpoint,
          success: false,
          latencyMs: res.latencyMs,
          error: 'HTTP ${res.statusCode}',
        );
      }
      final data = Map<String, dynamic>.from(jsonDecode(res.body) as Map);
      return parseIpApiCom(data, latencyMs: res.latencyMs, endpoint: endpoint);
    } catch (e) {
      sw.stop();
      return IpSourceResult(
        sourceName: 'ip-api.com',
        endpoint: endpoint,
        success: false,
        latencyMs: sw.elapsedMilliseconds,
        error: e.toString(),
      );
    }
  }

  Future<List<ServiceReachabilityResult>> _runReachabilityProbes({
    required bool useProxy,
    int? mixedPort,
  }) async {
    const targets = [
      (name: 'Google', url: 'https://www.gstatic.com/generate_204'),
      (name: 'Cloudflare', url: 'https://1.1.1.1/cdn-cgi/trace'),
      (name: 'GitHub', url: 'https://github.com'),
      (name: 'OpenAI', url: 'https://chatgpt.com/cdn-cgi/trace'),
      (name: 'Claude', url: 'https://claude.ai/cdn-cgi/trace'),
      (name: 'YouTube', url: 'https://www.youtube.com/generate_204'),
    ];

    return Future.wait(
      targets.map((t) async {
        final sw = Stopwatch()..start();
        try {
          final res = await _get(
            t.url,
            useProxy: useProxy,
            mixedPort: mixedPort,
            timeout: const Duration(seconds: 7),
          );
          sw.stop();
          final ok = res.statusCode >= 200 && res.statusCode < 400;
          String? detail;
          if (t.url.endsWith('/cdn-cgi/trace') && ok) {
            final trace = parseCloudflareTrace(res.body);
            final parts = [
              if (trace['loc'] != null) trace['loc']!,
              if (trace['colo'] != null) trace['colo']!,
            ];
            if (parts.isNotEmpty) detail = parts.join(' · ');
          }
          return ServiceReachabilityResult(
            name: t.name,
            url: t.url,
            reachable: ok,
            latencyMs: res.latencyMs,
            statusCode: res.statusCode,
            detail: detail,
          );
        } catch (e) {
          sw.stop();
          return ServiceReachabilityResult(
            name: t.name,
            url: t.url,
            reachable: false,
            latencyMs: sw.elapsedMilliseconds,
            detail: e.toString(),
          );
        }
      }),
    );
  }
}
