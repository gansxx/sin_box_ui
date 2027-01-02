import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/services/clash_api_client.dart';
import '../models/domain_detail.dart';

class _CacheEntry<T> {
  _CacheEntry(this.value, this.storedAt);
  final T value;
  final DateTime storedAt;

  bool isExpired(Duration ttl) => DateTime.now().difference(storedAt) > ttl;
}

class DomainInspectorService {
  DomainInspectorService({
    this.cacheTtl = const Duration(minutes: 15),
    this.persistentIcpTtl = const Duration(days: 7),
    this.requestTimeout = const Duration(seconds: 6),
  });

  static const String icpPrefsKey = 'sin_box_ui_icp_cache_v1';
  static const int maxPersistentIcpEntries = 300;

  final Duration cacheTtl;
  final Duration persistentIcpTtl;
  final Duration requestTimeout;

  Future<void>? _persistentLoadFuture;
  bool _persistentLoaded = false;

  final Map<String, _CacheEntry<DomainIcpInfo>> _icpCache = {};
  final Map<String, Future<DomainIcpInfo>> _icpInFlight = {};

  final Map<String, _CacheEntry<DomainIpGeoInfo>> _ipGeoCache = {};
  final Map<String, Future<DomainIpGeoInfo>> _ipGeoInFlight = {};

  final Map<String, _CacheEntry<DomainDetail>> _detailCache = {};
  final Map<String, Future<DomainDetail>> _detailInFlight = {};

  static const Set<String> _multiPartSuffixes = {
    'com.cn',
    'net.cn',
    'org.cn',
    'gov.cn',
    'edu.cn',
    'ac.cn',
    'mil.cn',
    'com.hk',
    'org.hk',
    'net.hk',
    'edu.hk',
    'com.tw',
    'org.tw',
    'net.tw',
    'edu.tw',
    'co.jp',
    'ne.jp',
    'or.jp',
    'ac.jp',
    'go.jp',
    'co.uk',
    'org.uk',
    'ac.uk',
    'gov.uk',
    'com.au',
    'net.au',
    'org.au',
    'com.sg',
    'edu.sg',
    'co.kr',
    'or.kr',
    'com.br',
    'com.my',
    'co.in',
    'co.nz',
  };

  static const Map<String, String> _icpProvinceMap = {
    '京': '中国 北京',
    '津': '中国 天津',
    '沪': '中国 上海',
    '渝': '中国 重庆',
    '冀': '中国 河北',
    '晋': '中国 山西',
    '辽': '中国 辽宁',
    '吉': '中国 吉林',
    '黑': '中国 黑龙江',
    '苏': '中国 江苏',
    '浙': '中国 浙江',
    '皖': '中国 安徽',
    '闽': '中国 福建',
    '赣': '中国 江西',
    '鲁': '中国 山东',
    '豫': '中国 河南',
    '鄂': '中国 湖北',
    '湘': '中国 湖南',
    '粤': '中国 广东',
    '琼': '中国 海南',
    '川': '中国 四川',
    '蜀': '中国 四川',
    '贵': '中国 贵州',
    '黔': '中国 贵州',
    '云': '中国 云南',
    '滇': '中国 云南',
    '陕': '中国 陕西',
    '秦': '中国 陕西',
    '甘': '中国 甘肃',
    '陇': '中国 甘肃',
    '青': '中国 青海',
    '桂': '中国 广西',
    '蒙': '中国 内蒙古',
    '藏': '中国 西藏',
    '宁': '中国 宁夏',
    '新': '中国 新疆',
  };

  static const List<({String name, List<String> keywords})> _cdnSignatures = [
    (
      name: 'Cloudflare',
      keywords: ['cloudflare', 'cdn.cloudflare.net', 'as13335'],
    ),
    (
      name: 'Akamai',
      keywords: [
        'akamai',
        'edgesuite',
        'edgekey',
        'akamaiedge',
        'as20940',
        'as16625',
      ],
    ),
    (
      name: 'Fastly',
      keywords: ['fastly', 'as54113'],
    ),
    (
      name: 'AWS CloudFront',
      keywords: ['cloudfront.net', 'as16509'],
    ),
    (
      name: 'Alibaba Cloud CDN',
      keywords: [
        'alikunlun',
        'alicdn',
        'kunlun',
        'cdngslb',
        'danuoyi',
        'tbcache',
      ],
    ),
    (
      name: 'Tencent Cloud CDN / EdgeOne',
      keywords: [
        'cdn.dnsv1',
        'tcdn',
        'qcloud',
        'edgeone',
        'cdntip',
        'spcdntip',
      ],
    ),
    (
      name: 'Wangsu / ChinaNetCenter',
      keywords: ['wscdns', 'wscloudcdn', 'lxdns', 'ourwebcdn', 'wsdvs'],
    ),
    (
      name: 'Bilibili CDN',
      keywords: ['bilicdn', 'biliapi', 'hdslb'],
    ),
    (
      name: 'ByteDance / Volcano CDN',
      keywords: ['bytefcdn', 'bytedns', 'volccdn', 'toutiaocdn', 'snssdk'],
    ),
    (
      name: 'Baidu Cloud CDN',
      keywords: ['bdydns', 'jomodns', 'shifen.com', 'bcebos'],
    ),
    (
      name: 'Qiniu / UPYUN CDN',
      keywords: ['qiniudns', 'aicdn', 'upyun', 'b0.upaiyun'],
    ),
    (
      name: 'Google Edge',
      keywords: ['1e100.net', 'googleusercontent', 'gvt1.com', 'gvt2.com'],
    ),
    (
      name: 'Microsoft Azure Edge',
      keywords: ['azureedge', 'trafficmanager', 'msecnd', 'azurefd'],
    ),
  ];

  // ---------------------------------------------------------------------------
  // Pure helpers (unit-testable)
  // ---------------------------------------------------------------------------

  static String normalizeHost(String raw) {
    var h = raw.trim().toLowerCase();
    if (h.isEmpty || h == 'unknown') return '';
    if (h.startsWith('[')) {
      final end = h.indexOf(']');
      if (end > 1) {
        h = h.substring(1, end).trim();
      }
    } else if (InternetAddress.tryParse(h) == null &&
        ':'.allMatches(h).length == 1) {
      h = h.substring(0, h.indexOf(':')).trim();
    }
    while (h.endsWith('.')) {
      h = h.substring(0, h.length - 1);
    }
    while (h.startsWith('.')) {
      h = h.substring(1);
    }
    return h;
  }

  static String? extractRegistrableDomain(String host) {
    final normalized = normalizeHost(host);
    if (normalized.isEmpty ||
        normalized == 'localhost' ||
        !normalized.contains('.')) {
      return null;
    }
    if (InternetAddress.tryParse(normalized) != null) return null;
    final labels =
        normalized.split('.').where((l) => l.isNotEmpty).toList(growable: false);
    if (labels.length < 2) return null;
    if (labels.length >= 3) {
      final tail2 = '${labels[labels.length - 2]}.${labels.last}';
      if (_multiPartSuffixes.contains(tail2)) {
        return '${labels[labels.length - 3]}.$tail2';
      }
    }
    return '${labels[labels.length - 2]}.${labels.last}';
  }

  static String? extractIcpProvince(String? licence) {
    final trimmed = licence?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    final first = trimmed.substring(0, 1);
    return _icpProvinceMap[first];
  }

  static bool isFakeIp(String ip) {
    final parsed = InternetAddress.tryParse(ip.trim());
    if (parsed == null || parsed.type != InternetAddressType.IPv4) return false;
    final octets = parsed.rawAddress;
    return octets.length == 4 &&
        octets[0] == 198 &&
        (octets[1] == 18 || octets[1] == 19);
  }

  static bool isPrivateOrLoopbackIp(String ip) {
    final trimmed = ip.trim();
    final parsed = InternetAddress.tryParse(trimmed);
    if (parsed == null) return false;
    if (parsed.isLoopback || parsed.isLinkLocal || parsed.isMulticast) {
      return true;
    }
    final b = parsed.rawAddress;
    if (parsed.type == InternetAddressType.IPv4 && b.length == 4) {
      if (b[0] == 10) return true;
      if (b[0] == 127) return true;
      if (b[0] == 0) return true;
      if (b[0] == 172 && b[1] >= 16 && b[1] <= 31) return true;
      if (b[0] == 192 && b[1] == 168) return true;
      if (b[0] == 100 && b[1] >= 64 && b[1] <= 127) return true;
      return false;
    }
    if (parsed.type == InternetAddressType.IPv6 && b.length == 16) {
      // fc00::/7 Unique Local Address
      if ((b[0] & 0xfe) == 0xfc) return true;
    }
    return false;
  }

  static bool _isRedactedValue(String? value) {
    final v = value?.trim().toLowerCase() ?? '';
    if (v.isEmpty) return false;
    return v.contains('redacted') ||
        v.contains('privacy') ||
        v.contains('proxy') ||
        v.contains('protected') ||
        v.contains('statutory') ||
        v.contains('data redacted') ||
        v.contains('not disclosed') ||
        v.contains('whoisguard') ||
        v == 'n/a' ||
        v == 'none';
  }

  static String? _cleanField(dynamic raw) {
    final s = raw?.toString().trim() ?? '';
    if (s.isEmpty || _isRedactedValue(s)) return null;
    return s;
  }

  static DomainIcpInfo parseUapisIcp(
    String domain,
    Map<String, dynamic> json, {
    DateTime? now,
  }) {
    final code = (json['code'] ?? '').toString().trim().toUpperCase();
    final licence = (json['serviceLicence'] ?? '').toString().trim();
    final unitName = (json['unitName'] ?? '').toString().trim();
    final natureName = (json['natureName'] ?? '').toString().trim();
    final fetchedAt = now ?? DateTime.now();

    if ((code == '200' || code.isEmpty) && licence.isNotEmpty) {
      return DomainIcpInfo(
        domain: domain,
        hasIcp: true,
        licence: licence,
        unitName: unitName.isEmpty ? null : unitName,
        natureName: natureName.isEmpty ? null : natureName,
        province: extractIcpProvince(licence),
        source: 'uapis.cn',
        fetchedAt: fetchedAt,
      );
    }

    if (code == 'NOT_FOUND' || code == '404' || licence.isEmpty) {
      return DomainIcpInfo(
        domain: domain,
        hasIcp: false,
        source: 'uapis.cn',
        fetchedAt: fetchedAt,
      );
    }

    return DomainIcpInfo(
      domain: domain,
      hasIcp: false,
      source: 'uapis.cn',
      error: (json['message'] ?? json['msg'] ?? 'ICP lookup code $code')
          .toString(),
      fetchedAt: fetchedAt,
    );
  }

  static DomainOwnerInfo parseUapisWhois(Map<String, dynamic> json) {
    final whois = json['whois'] is Map
        ? Map<String, dynamic>.from(json['whois'] as Map)
        : const <String, dynamic>{};
    final registrant = whois['registrant'] is Map
        ? Map<String, dynamic>.from(whois['registrant'] as Map)
        : const <String, dynamic>{};
    final registrar = whois['registrar'] is Map
        ? Map<String, dynamic>.from(whois['registrar'] as Map)
        : const <String, dynamic>{};

    final rawOrg = registrant['organization']?.toString();
    final rawCountry = registrant['country']?.toString();
    final rawProvince = registrant['province']?.toString();
    final rawCity = registrant['city']?.toString();

    final org = _cleanField(rawOrg);
    final country = _cleanField(rawCountry);
    final province = _cleanField(rawProvince);
    final city = _cleanField(rawCity);

    final redacted = _isRedactedValue(rawOrg) ||
        _isRedactedValue(rawCountry) ||
        _isRedactedValue(rawProvince) ||
        _isRedactedValue(rawCity) ||
        (org == null &&
            country == null &&
            province == null &&
            city == null &&
            (registrant.isNotEmpty || json['registered'] == true));

    return DomainOwnerInfo(
      organization: org,
      country: country,
      province: province,
      city: city,
      registrar: _cleanField(registrar['name']),
      registrarCountry: _cleanField(registrar['country']) ??
          _cleanField(registrar['province']),
      privacyRedacted: redacted,
      source: 'WHOIS (uapis.cn)',
    );
  }

  static DomainOwnerInfo parseRdap(Map<String, dynamic> json) {
    final entities = json['entities'] as List? ?? const [];
    String? org;
    String? country;
    String? province;
    String? city;
    String? registrar;
    String? registrarCountry;
    bool redacted = false;

    for (final rawEntity in entities) {
      if (rawEntity is! Map) continue;
      final roles = (rawEntity['roles'] as List? ?? const [])
          .map((r) => r.toString().toLowerCase())
          .toList();
      final vcard = rawEntity['vcardArray'];
      if (vcard is! List || vcard.length < 2 || vcard[1] is! List) continue;
      final entries = vcard[1] as List;

      String? fn;
      String? vcOrg;
      String? vcCity;
      String? vcProvince;
      String? vcCountry;

      for (final row in entries) {
        if (row is! List || row.length < 4) continue;
        final key = row[0].toString().toLowerCase();
        final value = row[3];
        if (key == 'fn') {
          fn = value?.toString();
        } else if (key == 'org') {
          vcOrg = value?.toString();
        } else if (key == 'adr' && value is List && value.length >= 7) {
          vcCity = value[3]?.toString();
          vcProvince = value[4]?.toString();
          vcCountry = value[6]?.toString();
        }
      }

      if (roles.contains('registrant')) {
        if (_isRedactedValue(vcOrg) ||
            _isRedactedValue(fn) ||
            _isRedactedValue(vcCountry)) {
          redacted = true;
        }
        org ??= _cleanField(vcOrg) ?? _cleanField(fn);
        city ??= _cleanField(vcCity);
        province ??= _cleanField(vcProvince);
        country ??= _cleanField(vcCountry);
      } else if (roles.contains('registrar')) {
        registrar ??= _cleanField(fn) ?? _cleanField(vcOrg);
        registrarCountry ??= _cleanField(vcCountry) ?? _cleanField(vcProvince);
      }
    }

    if (org == null && country == null && province == null && city == null) {
      redacted = true;
    }

    return DomainOwnerInfo(
      organization: org,
      country: country,
      province: province,
      city: city,
      registrar: registrar,
      registrarCountry: registrarCountry,
      privacyRedacted: redacted,
      source: 'RDAP',
    );
  }

  static ({List<String> cnames, List<String> ips}) parseDohJson(
    Map<String, dynamic> json,
  ) {
    final answers = json['Answer'] as List? ?? const [];
    final cnames = <String>[];
    final ips = <String>[];
    for (final raw in answers) {
      if (raw is! Map) continue;
      final type = (raw['type'] as num?)?.toInt();
      var data = (raw['data'] ?? '').toString().trim();
      if (data.isEmpty) continue;
      if (type == 5) {
        while (data.endsWith('.')) {
          data = data.substring(0, data.length - 1);
        }
        if (data.isNotEmpty && !cnames.contains(data)) {
          cnames.add(data);
        }
      } else if (type == 1 || type == 28) {
        if (InternetAddress.tryParse(data) != null && !ips.contains(data)) {
          ips.add(data);
        }
      }
    }
    return (cnames: cnames, ips: ips);
  }

  static DomainIpGeoInfo parseUapisIpInfo(
    String ip,
    Map<String, dynamic> json,
  ) {
    String? nonEmpty(dynamic v) {
      final s = v?.toString().trim() ?? '';
      return s.isEmpty ? null : s;
    }

    return DomainIpGeoInfo(
      ip: ip,
      region: nonEmpty(json['region']),
      isp: nonEmpty(json['isp']),
      asn: nonEmpty(json['asn']),
      llc: nonEmpty(json['llc']),
      source: 'uapis.cn',
    );
  }

  static DomainIpGeoInfo parseIpWhoIs(String ip, Map<String, dynamic> json) {
    String? nonEmpty(dynamic v) {
      final s = v?.toString().trim() ?? '';
      return s.isEmpty ? null : s;
    }

    final parts = <String>[];
    for (final k in ['country', 'region', 'city']) {
      final v = nonEmpty(json[k]);
      if (v != null && !parts.contains(v)) parts.add(v);
    }
    final conn = json['connection'] is Map
        ? Map<String, dynamic>.from(json['connection'] as Map)
        : const <String, dynamic>{};
    final asnVal = conn['asn'];
    final asn = asnVal != null ? 'AS$asnVal' : null;
    return DomainIpGeoInfo(
      ip: ip,
      region: parts.isEmpty ? null : parts.join(' '),
      isp: nonEmpty(conn['isp']),
      asn: asn,
      llc: nonEmpty(conn['org']),
      source: 'ipwho.is',
    );
  }

  static bool _isChinaRegion(String? region) {
    if (region == null || region.trim().isEmpty) return false;
    final r = region.trim();
    if (r.contains('香港') || r.contains('台湾') || r.contains('澳门')) {
      return false;
    }
    final low = r.toLowerCase();
    if (low.contains('hong kong') ||
        low.contains('taiwan') ||
        low.contains('macau') ||
        low.contains('macao')) {
      return false;
    }
    return r.contains('中国') || low.contains('china');
  }

  static ({bool isCdn, List<String> providers, String? note}) analyzeCdn({
    required List<String> directCnames,
    required List<String> globalCnames,
    required List<DomainIpGeoInfo> directIps,
    required List<DomainIpGeoInfo> globalIps,
    DomainIpGeoInfo? connectionIpGeo,
  }) {
    final providers = <String>[];
    void addProvider(String name) {
      if (!providers.contains(name)) providers.add(name);
    }

    final haystackTokens = <String>[
      ...directCnames.map((e) => e.toLowerCase()),
      ...globalCnames.map((e) => e.toLowerCase()),
      for (final ip in [...directIps, ...globalIps]) ...[
        if (ip.isp != null) ip.isp!.toLowerCase(),
        if (ip.llc != null) ip.llc!.toLowerCase(),
        if (ip.asn != null) ip.asn!.toLowerCase(),
      ],
      if (connectionIpGeo?.isp != null) connectionIpGeo!.isp!.toLowerCase(),
      if (connectionIpGeo?.llc != null) connectionIpGeo!.llc!.toLowerCase(),
      if (connectionIpGeo?.asn != null) connectionIpGeo!.asn!.toLowerCase(),
    ];

    for (final sig in _cdnSignatures) {
      for (final token in haystackTokens) {
        if (sig.keywords.any(token.contains)) {
          addProvider(sig.name);
          break;
        }
      }
    }

    final hasCname = directCnames.isNotEmpty || globalCnames.isNotEmpty;
    final directIpSet = directIps.map((e) => e.ip).toSet();
    final globalIpSet = globalIps.map((e) => e.ip).toSet();
    final hasGeoSplit = directIpSet.isNotEmpty &&
        globalIpSet.isNotEmpty &&
        directIpSet.intersection(globalIpSet).isEmpty;

    final directHasCn = directIps.any((e) => _isChinaRegion(e.region));
    final globalHasNonCn = globalIps.any(
      (e) => (e.region?.isNotEmpty ?? false) && !_isChinaRegion(e.region),
    );
    final connHasNonCn = connectionIpGeo != null &&
        (connectionIpGeo.region?.isNotEmpty ?? false) &&
        !_isChinaRegion(connectionIpGeo.region) &&
        !isFakeIp(connectionIpGeo.ip) &&
        !isPrivateOrLoopbackIp(connectionIpGeo.ip);

    final isCdn = providers.isNotEmpty || hasGeoSplit;

    final notes = <String>[];
    if (providers.isNotEmpty) {
      notes.add(
        '解析结果命中 ${providers.join(' / ')}，当前 IP 可能是 CDN 边缘节点，不代表源站真实位置。',
      );
    } else if (hasCname) {
      notes.add(
        '存在 CNAME 别名解析（${{...directCnames, ...globalCnames}.take(2).join(' → ')}），可能使用了 CDN 或云负载均衡。',
      );
    }

    if (hasGeoSplit && directHasCn && globalHasNonCn) {
      notes.add(
        '检测到 GeoDNS 分区解析：直连 (AliDNS) 返回大陆边缘 IP，代理 (Cloudflare DoH) 返回海外边缘 IP。',
      );
    } else if (hasGeoSplit) {
      notes.add(
        '直连 DNS 与代理 DNS 返回了不同 IP，属于典型的智能解析 / 就近调度。',
      );
    } else if (directHasCn && connHasNonCn) {
      notes.add(
        '直连 DNS 解析位于大陆，而当前连接目标 IP 位于海外，可能因走代理节点触发远端 CDN 调度。',
      );
    }

    return (
      isCdn: isCdn,
      providers: providers,
      note: notes.isEmpty ? null : notes.join(' '),
    );
  }

  // ---------------------------------------------------------------------------
  // Cache controls
  // ---------------------------------------------------------------------------

  Future<void> ensurePersistentCacheLoaded() {
    if (_persistentLoaded) return Future.value();
    final inFlight = _persistentLoadFuture;
    if (inFlight != null) return inFlight;

    final future = () async {
      try {
        final prefs = await SharedPreferences.getInstance();
        final raw = prefs.getString(icpPrefsKey);
        if (raw != null && raw.isNotEmpty) {
          final decoded = jsonDecode(raw);
          if (decoded is Map) {
            final now = DateTime.now();
            decoded.forEach((key, value) {
              if (value is! Map) return;
              final domain = normalizeHost(key.toString());
              if (domain.isEmpty) return;
              final storedMs = (value['storedAtMs'] as num?)?.toInt();
              if (storedMs == null) return;
              final storedAt = DateTime.fromMillisecondsSinceEpoch(storedMs);
              if (now.difference(storedAt) > persistentIcpTtl) return;
              final info = DomainIcpInfo(
                domain: domain,
                hasIcp: value['hasIcp'] == true,
                licence: value['licence']?.toString(),
                unitName: value['unitName']?.toString(),
                natureName: value['natureName']?.toString(),
                province: value['province']?.toString(),
                source: (value['source'] ?? 'uapis.cn').toString(),
                fetchedAt: storedAt,
              );
              _icpCache.putIfAbsent(domain, () => _CacheEntry(info, storedAt));
            });
          }
        }
      } catch (_) {
        // Ignore corrupt cache safely.
      } finally {
        _persistentLoaded = true;
      }
    }();

    _persistentLoadFuture = future;
    future.whenComplete(() => _persistentLoadFuture = null);
    return future;
  }

  Future<void> _savePersistentIcpCache() async {
    try {
      final now = DateTime.now();
      final validEntries = _icpCache.entries
          .where((e) =>
              e.value.value.error == null &&
              now.difference(e.value.storedAt) <= persistentIcpTtl)
          .toList()
        ..sort((a, b) => b.value.storedAt.compareTo(a.value.storedAt));

      final map = <String, dynamic>{};
      for (final e in validEntries.take(maxPersistentIcpEntries)) {
        final info = e.value.value;
        map[e.key] = {
          'hasIcp': info.hasIcp,
          if (info.licence != null) 'licence': info.licence,
          if (info.unitName != null) 'unitName': info.unitName,
          if (info.natureName != null) 'natureName': info.natureName,
          if (info.province != null) 'province': info.province,
          'source': info.source,
          'storedAtMs': e.value.storedAt.millisecondsSinceEpoch,
        };
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(icpPrefsKey, jsonEncode(map));
    } catch (_) {}
  }

  Future<void> clearCache() async {
    _icpCache.clear();
    _ipGeoCache.clear();
    _detailCache.clear();
    _persistentLoaded = false;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(icpPrefsKey);
    } catch (_) {}
  }

  void invalidateHost(String host) {
    final normalized = normalizeHost(host);
    final root = extractRegistrableDomain(normalized);
    if (root != null) {
      _icpCache.remove(root);
    }
    _detailCache.removeWhere((key, _) => key.startsWith('$normalized|'));
  }

  DomainIcpInfo? peekCachedIcp(String hostOrDomain) {
    final root = extractRegistrableDomain(hostOrDomain) ??
        normalizeHost(hostOrDomain);
    if (root.isEmpty) return null;
    final entry = _icpCache[root];
    if (entry == null || entry.isExpired(persistentIcpTtl)) return null;
    return entry.value;
  }

  // ---------------------------------------------------------------------------
  // Low-level HTTP helper
  // ---------------------------------------------------------------------------

  Future<Map<String, dynamic>?> _getJson(
    Uri uri, {
    int? proxyPort,
    Map<String, String>? headers,
  }) async {
    final client = HttpClient();
    client.connectionTimeout = requestTimeout;
    client.findProxy = (_) =>
        proxyPort != null ? 'PROXY 127.0.0.1:$proxyPort' : 'DIRECT';
    try {
      final req = await client.getUrl(uri).timeout(requestTimeout);
      if (headers != null) {
        headers.forEach((k, v) => req.headers.set(k, v));
      }
      final res = await req.close().timeout(requestTimeout);
      final body =
          await res.transform(utf8.decoder).join().timeout(requestTimeout);
      if (res.statusCode < 200 || res.statusCode >= 300) {
        // uapis.cn returns 404 JSON {"code":"NOT_FOUND",...} for unfiled ICP domains.
        if (res.statusCode == 404 && body.trim().startsWith('{')) {
          final decoded = jsonDecode(body);
          if (decoded is Map) return Map<String, dynamic>.from(decoded);
        }
        return null;
      }
      final decoded = jsonDecode(body);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }

  // ---------------------------------------------------------------------------
  // Live queries with TTL cache + in-flight deduplication
  // ---------------------------------------------------------------------------

  Future<DomainIcpInfo> lookupIcp(
    String hostOrDomain, {
    int? mixedPort,
    bool forceRefresh = false,
  }) {
    final root = extractRegistrableDomain(hostOrDomain) ??
        normalizeHost(hostOrDomain);
    if (root.isEmpty) {
      return Future.value(
        DomainIcpInfo(
          domain: hostOrDomain,
          hasIcp: false,
          error: '无效域名',
          fetchedAt: DateTime.now(),
        ),
      );
    }

    if (!forceRefresh) {
      final cached = _icpCache[root];
      if (cached != null && !cached.isExpired(persistentIcpTtl)) {
        return Future.value(cached.value);
      }
    }

    final existing = _icpInFlight[root];
    if (existing != null) return existing;

    final future = () async {
      await ensurePersistentCacheLoaded();
      if (!forceRefresh) {
        final cached = _icpCache[root];
        if (cached != null && !cached.isExpired(persistentIcpTtl)) {
          return cached.value;
        }
      }
      final uri = Uri.https(
        'uapis.cn',
        '/api/v1/network/icp',
        {'domain': root},
      );
      var json = await _getJson(uri);
      if (json == null && mixedPort != null) {
        json = await _getJson(uri, proxyPort: mixedPort);
      }
      final info = json != null
          ? parseUapisIcp(root, json)
          : DomainIcpInfo(
              domain: root,
              hasIcp: false,
              source: 'uapis.cn',
              error: 'ICP 查询失败（网络超时或接口暂不可用）',
              fetchedAt: DateTime.now(),
            );
      if (info.error == null) {
        _icpCache[root] = _CacheEntry(info, DateTime.now());
        unawaited(_savePersistentIcpCache());
      }
      return info;
    }();

    _icpInFlight[root] = future;
    future.whenComplete(() => _icpInFlight.remove(root));
    return future;
  }

  Future<DomainIpGeoInfo> lookupIpGeo(
    String rawIp, {
    int? mixedPort,
    bool forceRefresh = false,
  }) {
    final ip = rawIp.trim();
    if (ip.isEmpty) {
      return Future.value(const DomainIpGeoInfo(ip: '', note: '无 IP'));
    }
    if (isFakeIp(ip)) {
      return Future.value(
        DomainIpGeoInfo(
          ip: ip,
          region: 'Fake-IP (TUN 虚拟映射)',
          source: 'local',
          note: '该地址为 sing-box TUN Fake-IP 虚拟映射段 (198.18.0.0/15)，非真实公网 IP。',
        ),
      );
    }
    if (isPrivateOrLoopbackIp(ip)) {
      return Future.value(
        DomainIpGeoInfo(
          ip: ip,
          region: '内网 / 保留地址',
          source: 'local',
          note: '本地回环或局域网私有 IP，无需公网归属地查询。',
        ),
      );
    }

    if (!forceRefresh) {
      final cached = _ipGeoCache[ip];
      if (cached != null && !cached.isExpired(cacheTtl)) {
        return Future.value(cached.value);
      }
    }

    final existing = _ipGeoInFlight[ip];
    if (existing != null) return existing;

    final future = () async {
      final uapisUri = Uri.https(
        'uapis.cn',
        '/api/v1/network/ipinfo',
        {'ip': ip},
      );
      final uapisJson = await _getJson(uapisUri);
      if (uapisJson != null &&
          ((uapisJson['region']?.toString().trim().isNotEmpty ?? false) ||
              (uapisJson['isp']?.toString().trim().isNotEmpty ?? false))) {
        final info = parseUapisIpInfo(ip, uapisJson);
        _ipGeoCache[ip] = _CacheEntry(info, DateTime.now());
        return info;
      }

      if (mixedPort != null) {
        final ipWhoUri = Uri.https('ipwho.is', '/$ip');
        final ipWhoJson = await _getJson(ipWhoUri, proxyPort: mixedPort);
        if (ipWhoJson != null && ipWhoJson['success'] != false) {
          final info = parseIpWhoIs(ip, ipWhoJson);
          _ipGeoCache[ip] = _CacheEntry(info, DateTime.now());
          return info;
        }
      }

      return DomainIpGeoInfo(
        ip: ip,
        source: 'uapis.cn',
        note: '未能获取该 IP 的地理位置信息',
      );
    }();

    _ipGeoInFlight[ip] = future;
    future.whenComplete(() => _ipGeoInFlight.remove(ip));
    return future;
  }

  Future<DomainOwnerInfo> _lookupOwner(
    String rootDomain, {
    int? mixedPort,
    DomainIcpInfo? icp,
  }) async {
    final whoisUri = Uri.https(
      'uapis.cn',
      '/api/v1/network/whois',
      {'domain': rootDomain, 'format': 'json'},
    );
    final whoisJson = await _getJson(whoisUri);
    DomainOwnerInfo? best;
    if (whoisJson != null) {
      best = parseUapisWhois(whoisJson);
    }

    if ((best == null || best.displayRegion == null) && mixedPort != null) {
      final rdapUri = Uri.https('rdap.org', '/domain/$rootDomain');
      final rdapJson = await _getJson(rdapUri, proxyPort: mixedPort);
      if (rdapJson != null) {
        final rdapOwner = parseRdap(rdapJson);
        if (best == null ||
            (rdapOwner.displayRegion != null) ||
            (!best.hasAnyOwnerData && rdapOwner.hasAnyOwnerData)) {
          best = DomainOwnerInfo(
            organization: rdapOwner.organization ?? best?.organization,
            country: rdapOwner.country ?? best?.country,
            province: rdapOwner.province ?? best?.province,
            city: rdapOwner.city ?? best?.city,
            registrar: rdapOwner.registrar ?? best?.registrar,
            registrarCountry:
                rdapOwner.registrarCountry ?? best?.registrarCountry,
            privacyRedacted:
                rdapOwner.privacyRedacted && (best?.privacyRedacted ?? true),
            source: rdapOwner.displayRegion != null
                ? 'RDAP'
                : (best?.source ?? 'RDAP'),
          );
        }
      }
    }

    // Fallback to ICP filing entity/province when WHOIS/RDAP registrant region is redacted.
    if (icp != null &&
        icp.hasIcp &&
        (best == null || best.displayRegion == null)) {
      return DomainOwnerInfo(
        organization: best?.organization ?? icp.unitName,
        country: best?.country ?? icp.province,
        province: best?.province,
        city: best?.city,
        registrar: best?.registrar,
        registrarCountry: best?.registrarCountry,
        privacyRedacted: best?.privacyRedacted ?? true,
        inferredFromIcp: true,
        source: 'ICP 备案主体推算',
      );
    }

    return best ??
        const DomainOwnerInfo(
          privacyRedacted: true,
          source: 'WHOIS',
        );
  }

  Future<DnsViewResult> _resolveDns({
    required String host,
    required bool useGlobalProxy,
    int? mixedPort,
  }) async {
    final label = useGlobalProxy ? 'Cloudflare DoH (代理/海外)' : 'AliDNS (直连/境内)';
    final uri = useGlobalProxy
        ? Uri.https(
            'cloudflare-dns.com',
            '/dns-query',
            {'name': host, 'type': 'A'},
          )
        : Uri.https(
            'dns.alidns.com',
            '/resolve',
            {'name': host, 'type': 'A'},
          );

    final json = await _getJson(
      uri,
      proxyPort: useGlobalProxy ? mixedPort : null,
      headers: useGlobalProxy ? const {'Accept': 'application/dns-json'} : null,
    );
    if (json == null) {
      return DnsViewResult(
        sourceLabel: label,
        error: useGlobalProxy ? '代理 DoH 解析超时或不可用' : 'AliDNS 解析超时或不可用',
      );
    }

    final parsed = parseDohJson(json);
    final ipSlice = parsed.ips.take(3).toList();
    final geoList = await Future.wait(
      ipSlice.map((ip) => lookupIpGeo(ip, mixedPort: mixedPort)),
    );
    return DnsViewResult(
      sourceLabel: label,
      cnames: parsed.cnames,
      ips: geoList,
    );
  }

  Future<DomainDetail> inspectDomain({
    required String host,
    String? connectionDestinationIp,
    int? mixedPort,
    bool forceRefresh = false,
  }) {
    final normalized = normalizeHost(host);
    final root = extractRegistrableDomain(normalized);
    final connIp = connectionDestinationIp?.trim() ?? '';
    final cacheKey = '$normalized|$connIp|${mixedPort ?? ''}';

    if (forceRefresh) {
      invalidateHost(normalized);
    } else {
      final cached = _detailCache[cacheKey];
      if (cached != null && !cached.isExpired(cacheTtl)) {
        return Future.value(cached.value);
      }
    }

    final existing = _detailInFlight[cacheKey];
    if (existing != null) return existing;

    final future = () async {
      // Raw IP connection (no domain name)
      if (root == null) {
        final ipTarget =
            connIp.isNotEmpty ? connIp : (normalized.isNotEmpty ? normalized : '');
        final ipGeo = ipTarget.isNotEmpty
            ? await lookupIpGeo(
                ipTarget,
                mixedPort: mixedPort,
                forceRefresh: forceRefresh,
              )
            : null;
        final cdn = analyzeCdn(
          directCnames: const [],
          globalCnames: const [],
          directIps: const [],
          globalIps: const [],
          connectionIpGeo: ipGeo,
        );
        final detail = DomainDetail(
          host: normalized.isEmpty ? host : normalized,
          rootDomain: null,
          connectionIpGeo: ipGeo,
          isCdn: cdn.isCdn,
          cdnProviders: cdn.providers,
          cdnAnalysisNote: cdn.note,
          fetchedAt: DateTime.now(),
        );
        _detailCache[cacheKey] = _CacheEntry(detail, DateTime.now());
        return detail;
      }

      late final DomainIcpInfo icp;
      late final DnsViewResult directDns;
      DnsViewResult? globalDns;
      DomainIpGeoInfo? connIpGeo;

      await Future.wait([
        () async {
          icp = await lookupIcp(
            root,
            mixedPort: mixedPort,
            forceRefresh: forceRefresh,
          );
        }(),
        () async {
          directDns = await _resolveDns(
            host: normalized,
            useGlobalProxy: false,
            mixedPort: mixedPort,
          );
        }(),
        if (mixedPort != null)
          () async {
            globalDns = await _resolveDns(
              host: normalized,
              useGlobalProxy: true,
              mixedPort: mixedPort,
            );
          }(),
        if (connIp.isNotEmpty)
          () async {
            connIpGeo = await lookupIpGeo(
              connIp,
              mixedPort: mixedPort,
              forceRefresh: forceRefresh,
            );
          }(),
      ]);

      final owner = await _lookupOwner(
        root,
        mixedPort: mixedPort,
        icp: icp,
      );

      final cdn = analyzeCdn(
        directCnames: directDns.cnames,
        globalCnames: globalDns?.cnames ?? const [],
        directIps: directDns.ips,
        globalIps: globalDns?.ips ?? const [],
        connectionIpGeo: connIpGeo,
      );

      final detail = DomainDetail(
        host: normalized,
        rootDomain: root,
        icp: icp,
        owner: owner,
        directDns: directDns,
        globalDns: globalDns,
        connectionIpGeo: connIpGeo,
        isCdn: cdn.isCdn,
        cdnProviders: cdn.providers,
        cdnAnalysisNote: cdn.note,
        fetchedAt: DateTime.now(),
      );
      _detailCache[cacheKey] = _CacheEntry(detail, DateTime.now());
      return detail;
    }();

    _detailInFlight[cacheKey] = future;
    future.whenComplete(() => _detailInFlight.remove(cacheKey));
    return future;
  }

  Future<List<IcpProxyAuditItem>> auditProxiedConnections({
    required List<ActiveConnection> connections,
    required bool Function(String domain) isAlreadyDirect,
    int? mixedPort,
    int maxDomains = 15,
    int maxConcurrency = 4,
  }) async {
    await ensurePersistentCacheLoaded();
    final grouped = <String,
        ({
          Set<String> hosts,
          int count,
          int bytes,
          Set<String> processes,
          Set<String> chains,
        })>{};

    for (final c in connections) {
      if (!c.isProxied || !c.isDomainHost) continue;
      final root = extractRegistrableDomain(c.rawHost);
      if (root == null) continue;
      final prev = grouped[root];
      final bytes = c.upload + c.download;
      if (prev == null) {
        grouped[root] = (
          hosts: {c.rawHost},
          count: 1,
          bytes: bytes,
          processes: {if (c.process.isNotEmpty) c.process},
          chains: {...c.chains},
        );
      } else {
        prev.hosts.add(c.rawHost);
        if (c.process.isNotEmpty) prev.processes.add(c.process);
        prev.chains.addAll(c.chains);
        grouped[root] = (
          hosts: prev.hosts,
          count: prev.count + 1,
          bytes: prev.bytes + bytes,
          processes: prev.processes,
          chains: prev.chains,
        );
      }
    }

    if (grouped.isEmpty) return const [];

    final ranked = grouped.entries.toList()
      ..sort((a, b) {
        final byBytes = b.value.bytes.compareTo(a.value.bytes);
        if (byBytes != 0) return byBytes;
        return b.value.count.compareTo(a.value.count);
      });

    final selected = ranked.take(maxDomains).toList();
    final results = <IcpProxyAuditItem>[];

    for (var i = 0; i < selected.length; i += maxConcurrency) {
      final batch = selected.skip(i).take(maxConcurrency).toList();
      final batchIcp = await Future.wait(
        batch.map((entry) => lookupIcp(entry.key, mixedPort: mixedPort)),
      );
      for (var j = 0; j < batch.length; j++) {
        final icp = batchIcp[j];
        if (!icp.hasIcp) continue;
        final entry = batch[j];
        results.add(
          IcpProxyAuditItem(
            rootDomain: entry.key,
            hosts: entry.value.hosts.toList()..sort(),
            icp: icp,
            connectionCount: entry.value.count,
            totalBytes: entry.value.bytes,
            processes: entry.value.processes.toList()..sort(),
            alreadyInDirectRules: isAlreadyDirect(entry.key),
            chains: entry.value.chains.toList(),
          ),
        );
      }
    }

    results.sort((a, b) {
      if (a.alreadyInDirectRules != b.alreadyInDirectRules) {
        return a.alreadyInDirectRules ? 1 : -1;
      }
      final byBytes = b.totalBytes.compareTo(a.totalBytes);
      if (byBytes != 0) return byBytes;
      return b.connectionCount.compareTo(a.connectionCount);
    });
    return results;
  }
}
