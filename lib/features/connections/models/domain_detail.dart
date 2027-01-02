class DomainIcpInfo {
  const DomainIcpInfo({
    required this.domain,
    required this.hasIcp,
    required this.fetchedAt,
    this.licence,
    this.unitName,
    this.natureName,
    this.province,
    this.source = 'uapis.cn',
    this.error,
  });

  final String domain;
  final bool hasIcp;
  final String? licence;
  final String? unitName;
  final String? natureName;
  final String? province;
  final String source;
  final String? error;
  final DateTime fetchedAt;
}

class DomainOwnerInfo {
  const DomainOwnerInfo({
    this.organization,
    this.country,
    this.province,
    this.city,
    this.registrar,
    this.registrarCountry,
    this.privacyRedacted = false,
    this.inferredFromIcp = false,
    this.source = 'WHOIS',
  });

  final String? organization;
  final String? country;
  final String? province;
  final String? city;
  final String? registrar;
  final String? registrarCountry;
  final bool privacyRedacted;
  final bool inferredFromIcp;
  final String source;

  String? get displayRegion {
    final parts = <String>[];
    for (final raw in [country, province, city]) {
      final v = raw?.trim() ?? '';
      if (v.isEmpty) continue;
      if (!parts.contains(v)) parts.add(v);
    }
    return parts.isEmpty ? null : parts.join(' · ');
  }

  bool get hasAnyOwnerData =>
      (organization?.trim().isNotEmpty ?? false) || displayRegion != null;
}

class DomainIpGeoInfo {
  const DomainIpGeoInfo({
    required this.ip,
    this.region,
    this.isp,
    this.asn,
    this.llc,
    this.source = 'uapis.cn',
    this.note,
  });

  final String ip;
  final String? region;
  final String? isp;
  final String? asn;
  final String? llc;
  final String source;
  final String? note;

  String get displaySummary {
    final parts = <String>[];
    if (region?.trim().isNotEmpty ?? false) parts.add(region!.trim());
    final netLabel = (llc?.trim().isNotEmpty ?? false)
        ? llc!.trim()
        : (isp?.trim() ?? '');
    if (netLabel.isNotEmpty) parts.add(netLabel);
    if (asn?.trim().isNotEmpty ?? false) parts.add(asn!.trim());
    if (parts.isEmpty && (note?.trim().isNotEmpty ?? false)) {
      return note!.trim();
    }
    return parts.join(' · ');
  }
}

class DnsViewResult {
  const DnsViewResult({
    required this.sourceLabel,
    this.cnames = const [],
    this.ips = const [],
    this.error,
  });

  final String sourceLabel;
  final List<String> cnames;
  final List<DomainIpGeoInfo> ips;
  final String? error;
}

class DomainDetail {
  const DomainDetail({
    required this.host,
    required this.fetchedAt,
    this.rootDomain,
    this.icp,
    this.owner,
    this.directDns,
    this.globalDns,
    this.connectionIpGeo,
    this.isCdn = false,
    this.cdnProviders = const [],
    this.cdnAnalysisNote,
  });

  final String host;
  final String? rootDomain;
  final DomainIcpInfo? icp;
  final DomainOwnerInfo? owner;
  final DnsViewResult? directDns;
  final DnsViewResult? globalDns;
  final DomainIpGeoInfo? connectionIpGeo;
  final bool isCdn;
  final List<String> cdnProviders;
  final String? cdnAnalysisNote;
  final DateTime fetchedAt;
}

class IcpProxyAuditItem {
  const IcpProxyAuditItem({
    required this.rootDomain,
    required this.hosts,
    required this.icp,
    required this.connectionCount,
    required this.totalBytes,
    required this.processes,
    required this.alreadyInDirectRules,
    required this.chains,
  });

  final String rootDomain;
  final List<String> hosts;
  final DomainIcpInfo icp;
  final int connectionCount;
  final int totalBytes;
  final List<String> processes;
  final bool alreadyInDirectRules;
  final List<String> chains;
}
