enum IpKind {
  residential,
  datacenter,
  mobile,
  unknown;

  String label({required bool isZh}) {
    return switch (this) {
      IpKind.residential => isZh ? '住宅 / 宽带' : 'Residential',
      IpKind.datacenter => isZh ? '机房 / 托管' : 'Datacenter / Hosting',
      IpKind.mobile => isZh ? '移动蜂窝' : 'Mobile',
      IpKind.unknown => isZh ? '未知' : 'Unknown',
    };
  }
}

enum IpRiskLevel {
  low,
  medium,
  high;

  String label({required bool isZh}) {
    return switch (this) {
      IpRiskLevel.low => isZh ? '低风险 · 较纯净' : 'Low Risk · Clean',
      IpRiskLevel.medium => isZh ? '中风险 · 一般' : 'Medium Risk',
      IpRiskLevel.high => isZh ? '高风险 · 易风控' : 'High Risk',
    };
  }
}

class IpSourceResult {
  const IpSourceResult({
    required this.sourceName,
    required this.endpoint,
    required this.success,
    required this.latencyMs,
    this.ip,
    this.country,
    this.countryCode,
    this.region,
    this.city,
    this.timezone,
    this.flagEmoji,
    this.asn,
    this.asnCountry,
    this.org,
    this.isp,
    this.cidr,
    this.rir,
    this.ipType = IpKind.unknown,
    this.isProxy,
    this.isVpn,
    this.isTor,
    this.isHosting,
    this.isBroadcast,
    this.riskScore,
    this.extraNote,
    this.error,
  });

  final String sourceName;
  final String endpoint;
  final bool success;
  final int latencyMs;
  final String? ip;
  final String? country;
  final String? countryCode;
  final String? region;
  final String? city;
  final String? timezone;
  final String? flagEmoji;
  final String? asn;
  final String? asnCountry;
  final String? org;
  final String? isp;
  final String? cidr;
  final String? rir;
  final IpKind ipType;
  final bool? isProxy;
  final bool? isVpn;
  final bool? isTor;
  final bool? isHosting;
  final bool? isBroadcast;
  final int? riskScore;
  final String? extraNote;
  final String? error;
}

class ServiceReachabilityResult {
  const ServiceReachabilityResult({
    required this.name,
    required this.url,
    required this.reachable,
    required this.latencyMs,
    this.statusCode,
    this.detail,
  });

  final String name;
  final String url;
  final bool reachable;
  final int latencyMs;
  final int? statusCode;
  final String? detail;
}

class IpCheckReport {
  const IpCheckReport({
    required this.checkedAt,
    required this.viaProxy,
    required this.isCustomIp,
    this.proxyPort,
    this.ipv4,
    this.ipv6,
    this.directIpv4,
    this.cloudflareColo,
    this.cloudflareWarp,
    this.tlsVersion,
    this.country,
    this.countryCode,
    this.flagEmoji,
    this.region,
    this.city,
    this.timezone,
    this.asn,
    this.org,
    this.isp,
    this.cidr,
    this.rir,
    this.ipType = IpKind.unknown,
    this.isNativeIp,
    this.isProxy = false,
    this.isVpn = false,
    this.isTor = false,
    this.isHosting = false,
    required this.compositeRiskScore,
    required this.riskLevel,
    required this.sources,
    required this.reachability,
  });

  final DateTime checkedAt;
  final bool viaProxy;
  final bool isCustomIp;
  final int? proxyPort;
  final String? ipv4;
  final String? ipv6;
  final String? directIpv4;
  final String? cloudflareColo;
  final String? cloudflareWarp;
  final String? tlsVersion;

  final String? country;
  final String? countryCode;
  final String? flagEmoji;
  final String? region;
  final String? city;
  final String? timezone;

  final String? asn;
  final String? org;
  final String? isp;
  final String? cidr;
  final String? rir;

  final IpKind ipType;
  final bool? isNativeIp;
  final bool isProxy;
  final bool isVpn;
  final bool isTor;
  final bool isHosting;

  final int compositeRiskScore;
  final IpRiskLevel riskLevel;
  final List<IpSourceResult> sources;
  final List<ServiceReachabilityResult> reachability;

  String get displayLocation {
    final parts = <String>[
      if (city != null && city!.isNotEmpty) city!,
      if (region != null && region!.isNotEmpty && region != city) region!,
      if (country != null && country!.isNotEmpty) country!,
    ];
    return parts.isEmpty ? 'Unknown' : parts.join(', ');
  }

  int get successSourceCount => sources.where((s) => s.success).length;
}
