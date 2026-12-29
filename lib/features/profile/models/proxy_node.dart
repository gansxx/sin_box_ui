enum ProxyProtocol {
  vless,
  vmess,
  trojan,
  shadowsocks,
  hysteria2,
  tuic,
  rawJson;

  String get displayName {
    switch (this) {
      case ProxyProtocol.vless:
        return 'VLESS';
      case ProxyProtocol.vmess:
        return 'VMess';
      case ProxyProtocol.trojan:
        return 'Trojan';
      case ProxyProtocol.shadowsocks:
        return 'SS';
      case ProxyProtocol.hysteria2:
        return 'Hysteria2';
      case ProxyProtocol.tuic:
        return 'TUIC';
      case ProxyProtocol.rawJson:
        return 'JSON';
    }
  }

  static ProxyProtocol fromString(String value) {
    return ProxyProtocol.values.firstWhere(
      (e) => e.name == value,
      orElse: () => ProxyProtocol.rawJson,
    );
  }
}

class ProxyNode {
  const ProxyNode({
    required this.id,
    required this.tag,
    required this.protocol,
    required this.server,
    required this.serverPort,
    required this.outboundConfig,
    this.rawUri = '',
    this.securityLabel,
    this.latencyMs,
  });

  final String id;
  final String tag;
  final ProxyProtocol protocol;
  final String server;
  final int serverPort;
  final Map<String, dynamic> outboundConfig;
  final String rawUri;
  final String? securityLabel;
  final int? latencyMs;

  String get protocolBadge {
    if (securityLabel != null && securityLabel!.isNotEmpty) {
      return '${protocol.displayName} · ${securityLabel!.toUpperCase()}';
    }
    return protocol.displayName;
  }

  ProxyNode copyWith({
    String? id,
    String? tag,
    ProxyProtocol? protocol,
    String? server,
    int? serverPort,
    Map<String, dynamic>? outboundConfig,
    String? rawUri,
    String? securityLabel,
    int? latencyMs,
    bool clearLatency = false,
  }) {
    return ProxyNode(
      id: id ?? this.id,
      tag: tag ?? this.tag,
      protocol: protocol ?? this.protocol,
      server: server ?? this.server,
      serverPort: serverPort ?? this.serverPort,
      outboundConfig: outboundConfig ?? this.outboundConfig,
      rawUri: rawUri ?? this.rawUri,
      securityLabel: securityLabel ?? this.securityLabel,
      latencyMs: clearLatency ? null : (latencyMs ?? this.latencyMs),
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'tag': tag,
        'protocol': protocol.name,
        'server': server,
        'serverPort': serverPort,
        'outboundConfig': outboundConfig,
        'rawUri': rawUri,
        'securityLabel': securityLabel,
        'latencyMs': latencyMs,
      };

  factory ProxyNode.fromJson(Map<String, dynamic> json) => ProxyNode(
        id: json['id'] as String,
        tag: json['tag'] as String,
        protocol: ProxyProtocol.fromString(json['protocol'] as String? ?? ''),
        server: json['server'] as String? ?? '',
        serverPort: (json['serverPort'] as num?)?.toInt() ?? 443,
        outboundConfig: Map<String, dynamic>.from(
          json['outboundConfig'] as Map? ?? const {},
        ),
        rawUri: json['rawUri'] as String? ?? '',
        securityLabel: json['securityLabel'] as String?,
        latencyMs: (json['latencyMs'] as num?)?.toInt(),
      );
}

class ProxyProfile {
  const ProxyProfile({
    required this.id,
    required this.name,
    required this.nodes,
    required this.selectedNodeId,
    required this.updatedAt,
    this.subscriptionUrl,
    this.uploadBytes,
    this.downloadBytes,
    this.totalBytes,
    this.expireTimestamp,
    this.autoFailover = false,
    this.failoverUrl = defaultFailoverUrl,
    this.failoverIntervalSec = 180,
    this.failoverToleranceMs = 50,
    this.interruptExistingConnections = true,
  });

  static const String defaultFailoverUrl = 'https://www.gstatic.com/generate_204';

  final String id;
  final String name;
  final List<ProxyNode> nodes;
  final String selectedNodeId;
  final DateTime updatedAt;
  final String? subscriptionUrl;
  final int? uploadBytes;
  final int? downloadBytes;
  final int? totalBytes;
  final int? expireTimestamp;

  /// Opt-in automatic failover (sing-box `urltest`). Defaults to `false` so
  /// users must explicitly enable it per subscription group.
  final bool autoFailover;
  final String failoverUrl;
  final int failoverIntervalSec;
  final int failoverToleranceMs;
  final bool interruptExistingConnections;

  ProxyNode? get selectedNode {
    if (nodes.isEmpty) return null;
    for (final node in nodes) {
      if (node.id == selectedNodeId) return node;
    }
    return nodes.first;
  }

  bool get isSubscription =>
      subscriptionUrl != null && subscriptionUrl!.trim().isNotEmpty;

  ProxyProfile copyWith({
    String? id,
    String? name,
    List<ProxyNode>? nodes,
    String? selectedNodeId,
    DateTime? updatedAt,
    String? subscriptionUrl,
    int? uploadBytes,
    int? downloadBytes,
    int? totalBytes,
    int? expireTimestamp,
    bool? autoFailover,
    String? failoverUrl,
    int? failoverIntervalSec,
    int? failoverToleranceMs,
    bool? interruptExistingConnections,
  }) {
    return ProxyProfile(
      id: id ?? this.id,
      name: name ?? this.name,
      nodes: nodes ?? this.nodes,
      selectedNodeId: selectedNodeId ?? this.selectedNodeId,
      updatedAt: updatedAt ?? this.updatedAt,
      subscriptionUrl: subscriptionUrl ?? this.subscriptionUrl,
      uploadBytes: uploadBytes ?? this.uploadBytes,
      downloadBytes: downloadBytes ?? this.downloadBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      expireTimestamp: expireTimestamp ?? this.expireTimestamp,
      autoFailover: autoFailover ?? this.autoFailover,
      failoverUrl: failoverUrl ?? this.failoverUrl,
      failoverIntervalSec: failoverIntervalSec ?? this.failoverIntervalSec,
      failoverToleranceMs: failoverToleranceMs ?? this.failoverToleranceMs,
      interruptExistingConnections:
          interruptExistingConnections ?? this.interruptExistingConnections,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'nodes': nodes.map((e) => e.toJson()).toList(),
        'selectedNodeId': selectedNodeId,
        'updatedAt': updatedAt.toIso8601String(),
        'subscriptionUrl': subscriptionUrl,
        'uploadBytes': uploadBytes,
        'downloadBytes': downloadBytes,
        'totalBytes': totalBytes,
        'expireTimestamp': expireTimestamp,
        'autoFailover': autoFailover,
        'failoverUrl': failoverUrl,
        'failoverIntervalSec': failoverIntervalSec,
        'failoverToleranceMs': failoverToleranceMs,
        'interruptExistingConnections': interruptExistingConnections,
      };

  factory ProxyProfile.fromJson(Map<String, dynamic> json) {
    final nodesList = (json['nodes'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => ProxyNode.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    return ProxyProfile(
      id: json['id'] as String,
      name: json['name'] as String? ?? 'Profile',
      nodes: nodesList,
      selectedNodeId: json['selectedNodeId'] as String? ??
          (nodesList.isNotEmpty ? nodesList.first.id : ''),
      updatedAt: DateTime.tryParse(json['updatedAt'] as String? ?? '') ??
          DateTime.now(),
      subscriptionUrl: json['subscriptionUrl'] as String?,
      uploadBytes: (json['uploadBytes'] as num?)?.toInt(),
      downloadBytes: (json['downloadBytes'] as num?)?.toInt(),
      totalBytes: (json['totalBytes'] as num?)?.toInt(),
      expireTimestamp: (json['expireTimestamp'] as num?)?.toInt(),
      autoFailover: json['autoFailover'] as bool? ?? false,
      failoverUrl: (json['failoverUrl'] as String?)?.trim().isNotEmpty == true
          ? (json['failoverUrl'] as String).trim()
          : defaultFailoverUrl,
      failoverIntervalSec:
          ((json['failoverIntervalSec'] as num?)?.toInt() ?? 180).clamp(10, 3600),
      failoverToleranceMs:
          ((json['failoverToleranceMs'] as num?)?.toInt() ?? 50).clamp(0, 5000),
      interruptExistingConnections:
          json['interruptExistingConnections'] as bool? ?? true,
    );
  }
}
