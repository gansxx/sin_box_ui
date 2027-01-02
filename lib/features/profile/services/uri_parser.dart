import 'dart:convert';

import 'package:http/http.dart' as http;

import '../../core/services/local_proxy_helper.dart';
import '../models/proxy_node.dart';

class ProxyUriParser {
  const ProxyUriParser._();

  static int _idCounter = 0;

  static String _nextId(String prefix) {
    _idCounter += 1;
    return '${prefix}_${DateTime.now().microsecondsSinceEpoch}_$_idCounter';
  }

  static String _safeBase64Decode(String input) {
    var normalized = input.trim().replaceAll('-', '+').replaceAll('_', '/');
    normalized = normalized.replaceAll(RegExp(r'\s+'), '');
    final rem = normalized.length % 4;
    if (rem != 0) {
      normalized += '=' * (4 - rem);
    }
    return utf8.decode(base64.decode(normalized), allowMalformed: true);
  }

  static bool _looksLikeBase64(String input) {
    final compact = input.trim().replaceAll(RegExp(r'\s+'), '');
    if (compact.length < 12) return false;
    if (compact.contains('://')) return false;
    if (compact.startsWith('{') || compact.startsWith('[')) return false;
    return RegExp(r'^[A-Za-z0-9+/=_\-]+$').hasMatch(compact);
  }

  static bool _isTruthy(String? value) {
    if (value == null) return false;
    final lower = value.toLowerCase();
    return lower == '1' || lower == 'true' || lower == 'yes';
  }

  static String _decodeFragment(String fragment, String fallback) {
    if (fragment.isEmpty) return fallback;
    try {
      final decoded = Uri.decodeComponent(fragment).trim();
      return decoded.isEmpty ? fallback : decoded;
    } catch (_) {
      return fragment.trim().isEmpty ? fallback : fragment.trim();
    }
  }

  static Map<String, dynamic>? _buildTransport({
    required String type,
    String? path,
    String? host,
    String? serviceName,
    String? headerType,
  }) {
    final t = type.toLowerCase().trim();
    if (t.isEmpty || t == 'tcp' || t == 'raw') {
      if (headerType != null && headerType.toLowerCase() == 'http') {
        final headers = <String, dynamic>{};
        if (host != null && host.isNotEmpty) {
          headers['Host'] = host;
        }
        return {
          'type': 'http',
          if (path != null && path.isNotEmpty) 'path': path,
          if (headers.isNotEmpty) 'headers': headers,
        };
      }
      return null;
    }
    if (t == 'ws' || t == 'websocket') {
      return {
        'type': 'ws',
        if (path != null && path.isNotEmpty) 'path': path,
        if (host != null && host.isNotEmpty)
          'headers': {
            'Host': host,
          },
      };
    }
    if (t == 'grpc') {
      return {
        'type': 'grpc',
        if (serviceName != null && serviceName.isNotEmpty)
          'service_name': serviceName
        else if (path != null && path.isNotEmpty)
          'service_name': path,
      };
    }
    if (t == 'http' || t == 'h2') {
      return {
        'type': 'http',
        if (path != null && path.isNotEmpty) 'path': path,
        if (host != null && host.isNotEmpty)
          'host': host.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
      };
    }
    if (t == 'httpupgrade') {
      return {
        'type': 'httpupgrade',
        if (path != null && path.isNotEmpty) 'path': path,
        if (host != null && host.isNotEmpty) 'host': host,
      };
    }
    return null;
  }

  static Map<String, dynamic>? _buildTls(Map<String, String> q, {
    required String defaultServerName,
    bool forceTls = false,
  }) {
    final security = (q['security'] ?? '').toLowerCase();
    final isReality = security == 'reality' ||
        ((q['pbk'] ?? '').isNotEmpty);
    final isTls = forceTls || security == 'tls' || security == 'xtls' || isReality;
    if (!isTls) return null;

    final sni = (q['sni'] ?? q['peer'] ?? '').trim();
    final fp = (q['fp'] ?? q['fingerprint'] ?? '').trim();
    final alpnRaw = (q['alpn'] ?? '').trim();
    final insecure = _isTruthy(q['allowInsecure'] ?? q['insecure']);

    final tls = <String, dynamic>{
      'enabled': true,
      if (sni.isNotEmpty)
        'server_name': sni
      else if (defaultServerName.isNotEmpty)
        'server_name': defaultServerName,
      if (insecure) 'insecure': true,
      if (alpnRaw.isNotEmpty)
        'alpn': alpnRaw
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList(),
    };

    if (fp.isNotEmpty || isReality) {
      tls['utls'] = {
        'enabled': true,
        'fingerprint': fp.isNotEmpty ? fp : 'chrome',
      };
    }

    if (isReality) {
      final pbk = (q['pbk'] ?? '').trim();
      final sid = (q['sid'] ?? '').trim();
      tls['reality'] = {
        'enabled': true,
        'public_key': pbk,
        'short_id': sid,
      };
    }
    return tls;
  }

  static ProxyNode parseSingle(String rawUri) {
    final trimmed = rawUri.trim();
    if (trimmed.isEmpty) {
      throw const FormatException('Empty proxy URI');
    }
    final schemeEnd = trimmed.indexOf('://');
    if (schemeEnd <= 0) {
      throw FormatException('Invalid proxy URI scheme: $trimmed');
    }
    final scheme = trimmed.substring(0, schemeEnd).toLowerCase();
    switch (scheme) {
      case 'vless':
        return _parseVless(trimmed);
      case 'vmess':
        return _parseVmess(trimmed);
      case 'trojan':
        return _parseTrojan(trimmed);
      case 'ss':
        return _parseShadowsocks(trimmed);
      case 'hy2':
      case 'hysteria2':
        return _parseHysteria2(trimmed);
      case 'tuic':
        return _parseTuic(trimmed);
      default:
        throw FormatException('Unsupported protocol scheme: $scheme');
    }
  }

  static ProxyNode _parseVless(String rawUri) {
    final uri = Uri.parse(rawUri);
    final uuid = Uri.decodeComponent(uri.userInfo);
    final server = uri.host;
    final port = uri.hasPort ? uri.port : 443;
    if (uuid.isEmpty || server.isEmpty) {
      throw const FormatException('Invalid VLESS URI: missing UUID or server');
    }
    final q = uri.queryParameters;
    final tag = _decodeFragment(uri.fragment, '$server:$port');
    final flow = (q['flow'] ?? '').trim();
    final security = (q['security'] ?? '').toLowerCase();
    final tls = _buildTls(q, defaultServerName: server);
    final transport = _buildTransport(
      type: q['type'] ?? 'tcp',
      path: q['path'],
      host: q['host'],
      serviceName: q['serviceName'],
      headerType: q['headerType'],
    );
    final packetEncoding = (q['packetEncoding'] ?? 'xudp').trim();

    final outbound = <String, dynamic>{
      'type': 'vless',
      'tag': tag,
      'server': server,
      'server_port': port,
      'uuid': uuid,
      if (flow.isNotEmpty) 'flow': flow,
      if (packetEncoding.isNotEmpty) 'packet_encoding': packetEncoding,
      'tls': ?tls,
      'transport': ?transport,
    };

    String? securityLabel;
    if (security == 'reality' || (q['pbk'] ?? '').isNotEmpty) {
      securityLabel = 'reality';
    } else if (security == 'tls') {
      securityLabel = 'tls';
    }

    return ProxyNode(
      id: _nextId('vless'),
      tag: tag,
      protocol: ProxyProtocol.vless,
      server: server,
      serverPort: port,
      outboundConfig: outbound,
      rawUri: rawUri,
      securityLabel: securityLabel,
    );
  }

  static ProxyNode _parseVmess(String rawUri) {
    final body = rawUri.substring('vmess://'.length).trim();
    final hashIdx = body.indexOf('#');
    final encoded = hashIdx >= 0 ? body.substring(0, hashIdx) : body;
    final decoded = _safeBase64Decode(encoded);
    final data = jsonDecode(decoded);
    if (data is! Map) {
      throw const FormatException('Invalid VMess JSON payload');
    }
    final map = Map<String, dynamic>.from(data);
    final server = (map['add'] ?? '').toString().trim();
    final port = int.tryParse((map['port'] ?? '443').toString()) ?? 443;
    final uuid = (map['id'] ?? '').toString().trim();
    final alterId = int.tryParse((map['aid'] ?? '0').toString()) ?? 0;
    final security = (map['scy'] ?? 'auto').toString().trim();
    final net = (map['net'] ?? 'tcp').toString().trim();
    final headerType = (map['type'] ?? 'none').toString().trim();
    final host = (map['host'] ?? '').toString().trim();
    final path = (map['path'] ?? '').toString().trim();
    final tlsStr = (map['tls'] ?? '').toString().toLowerCase();
    final sni = (map['sni'] ?? '').toString().trim();
    final fp = (map['fp'] ?? '').toString().trim();
    final alpnRaw = (map['alpn'] ?? '').toString().trim();
    final tag = (map['ps'] ?? '').toString().trim().isNotEmpty
        ? map['ps'].toString().trim()
        : '$server:$port';

    if (server.isEmpty || uuid.isEmpty) {
      throw const FormatException('Invalid VMess URI: missing server or id');
    }

    final isTls = tlsStr == 'tls';
    final transport = _buildTransport(
      type: net,
      path: path,
      host: host,
      serviceName: net == 'grpc' ? path : null,
      headerType: headerType,
    );

    final outbound = <String, dynamic>{
      'type': 'vmess',
      'tag': tag,
      'server': server,
      'server_port': port,
      'uuid': uuid,
      'security': security.isEmpty ? 'auto' : security,
      'alter_id': alterId,
      if (isTls)
        'tls': {
          'enabled': true,
          'server_name': sni.isNotEmpty ? sni : (host.isNotEmpty ? host : server),
          if (alpnRaw.isNotEmpty)
            'alpn': alpnRaw.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
          if (fp.isNotEmpty)
            'utls': {
              'enabled': true,
              'fingerprint': fp,
            },
        },
      'transport': ?transport,
    };

    return ProxyNode(
      id: _nextId('vmess'),
      tag: tag,
      protocol: ProxyProtocol.vmess,
      server: server,
      serverPort: port,
      outboundConfig: outbound,
      rawUri: rawUri,
      securityLabel: isTls ? 'tls' : null,
    );
  }

  static ProxyNode _parseTrojan(String rawUri) {
    final uri = Uri.parse(rawUri);
    final password = Uri.decodeComponent(uri.userInfo);
    final server = uri.host;
    final port = uri.hasPort ? uri.port : 443;
    if (password.isEmpty || server.isEmpty) {
      throw const FormatException('Invalid Trojan URI: missing password or server');
    }
    final q = uri.queryParameters;
    final tag = _decodeFragment(uri.fragment, '$server:$port');
    final tls = _buildTls(q, defaultServerName: server, forceTls: true);
    final transport = _buildTransport(
      type: q['type'] ?? 'tcp',
      path: q['path'],
      host: q['host'],
      serviceName: q['serviceName'],
      headerType: q['headerType'],
    );
    final isReality = (q['security'] ?? '').toLowerCase() == 'reality' ||
        (q['pbk'] ?? '').isNotEmpty;

    final outbound = <String, dynamic>{
      'type': 'trojan',
      'tag': tag,
      'server': server,
      'server_port': port,
      'password': password,
      'tls': ?tls,
      'transport': ?transport,
    };

    return ProxyNode(
      id: _nextId('trojan'),
      tag: tag,
      protocol: ProxyProtocol.trojan,
      server: server,
      serverPort: port,
      outboundConfig: outbound,
      rawUri: rawUri,
      securityLabel: isReality ? 'reality' : 'tls',
    );
  }

  static ProxyNode _parseShadowsocks(String rawUri) {
    final withoutScheme = rawUri.substring('ss://'.length).trim();
    final hashIdx = withoutScheme.indexOf('#');
    final fragment = hashIdx >= 0 ? withoutScheme.substring(hashIdx + 1) : '';
    final mainPart = hashIdx >= 0 ? withoutScheme.substring(0, hashIdx) : withoutScheme;

    String method;
    String password;
    String server;
    int port;

    if (mainPart.contains('@')) {
      // SIP002: base64(method:password)@host:port or method:password@host:port
      final atIdx = mainPart.lastIndexOf('@');
      final userPart = mainPart.substring(0, atIdx);
      final hostQuery = mainPart.substring(atIdx + 1);
      final queryIdx = hostQuery.indexOf('?');
      final hostPort = queryIdx >= 0 ? hostQuery.substring(0, queryIdx) : hostQuery;
      final hpUri = Uri.parse('ss://$hostPort');
      server = hpUri.host;
      port = hpUri.hasPort ? hpUri.port : 8388;

      String decodedUser;
      final decodedRaw = Uri.decodeComponent(userPart);
      if (decodedRaw.contains(':')) {
        decodedUser = decodedRaw;
      } else {
        decodedUser = _safeBase64Decode(decodedRaw);
      }
      final colonIdx = decodedUser.indexOf(':');
      if (colonIdx <= 0) {
        throw const FormatException('Invalid Shadowsocks credentials');
      }
      method = decodedUser.substring(0, colonIdx);
      password = decodedUser.substring(colonIdx + 1);
    } else {
      // Legacy: ss://base64(method:password@host:port)#tag
      final decoded = _safeBase64Decode(mainPart);
      final atIdx = decoded.lastIndexOf('@');
      if (atIdx <= 0) {
        throw const FormatException('Invalid legacy Shadowsocks URI');
      }
      final userPart = decoded.substring(0, atIdx);
      final hostPort = decoded.substring(atIdx + 1);
      final colonIdx = userPart.indexOf(':');
      if (colonIdx <= 0) {
        throw const FormatException('Invalid legacy Shadowsocks method/password');
      }
      method = userPart.substring(0, colonIdx);
      password = userPart.substring(colonIdx + 1);
      final hpUri = Uri.parse('ss://$hostPort');
      server = hpUri.host;
      port = hpUri.hasPort ? hpUri.port : 8388;
    }

    if (server.isEmpty || method.isEmpty) {
      throw const FormatException('Invalid Shadowsocks URI');
    }
    final tag = _decodeFragment(fragment, '$server:$port');
    final outbound = <String, dynamic>{
      'type': 'shadowsocks',
      'tag': tag,
      'server': server,
      'server_port': port,
      'method': method,
      'password': password,
    };

    return ProxyNode(
      id: _nextId('ss'),
      tag: tag,
      protocol: ProxyProtocol.shadowsocks,
      server: server,
      serverPort: port,
      outboundConfig: outbound,
      rawUri: rawUri,
    );
  }

  static ProxyNode _parseHysteria2(String rawUri) {
    final normalized = rawUri.startsWith('hy2://')
        ? 'hysteria2://${rawUri.substring('hy2://'.length)}'
        : rawUri;
    final uri = Uri.parse(normalized);
    final password = Uri.decodeComponent(uri.userInfo);
    final server = uri.host;
    final port = uri.hasPort ? uri.port : 443;
    if (server.isEmpty) {
      throw const FormatException('Invalid Hysteria2 URI: missing server');
    }
    final q = uri.queryParameters;
    final tag = _decodeFragment(uri.fragment, '$server:$port');
    final sni = (q['sni'] ?? '').trim();
    final insecure = _isTruthy(q['insecure']);
    final obfsType = (q['obfs'] ?? '').trim();
    final obfsPassword = (q['obfs-password'] ?? '').trim();

    final outbound = <String, dynamic>{
      'type': 'hysteria2',
      'tag': tag,
      'server': server,
      'server_port': port,
      if (password.isNotEmpty) 'password': password,
      if (obfsType.isNotEmpty && obfsType != 'none')
        'obfs': {
          'type': obfsType,
          if (obfsPassword.isNotEmpty) 'password': obfsPassword,
        },
      'tls': {
        'enabled': true,
        'server_name': sni.isNotEmpty ? sni : server,
        if (insecure) 'insecure': true,
      },
    };

    return ProxyNode(
      id: _nextId('hy2'),
      tag: tag,
      protocol: ProxyProtocol.hysteria2,
      server: server,
      serverPort: port,
      outboundConfig: outbound,
      rawUri: rawUri,
      securityLabel: 'tls',
    );
  }

  static ProxyNode _parseTuic(String rawUri) {
    final uri = Uri.parse(rawUri);
    final userInfo = Uri.decodeComponent(uri.userInfo);
    final colonIdx = userInfo.indexOf(':');
    final uuid = colonIdx >= 0 ? userInfo.substring(0, colonIdx) : userInfo;
    final password = colonIdx >= 0 ? userInfo.substring(colonIdx + 1) : '';
    final server = uri.host;
    final port = uri.hasPort ? uri.port : 443;
    if (uuid.isEmpty || server.isEmpty) {
      throw const FormatException('Invalid TUIC URI: missing UUID or server');
    }
    final q = uri.queryParameters;
    final tag = _decodeFragment(uri.fragment, '$server:$port');
    final sni = (q['sni'] ?? '').trim();
    final alpnRaw = (q['alpn'] ?? 'h3').trim();
    final cc = (q['congestion_control'] ?? 'bbr').trim();
    final udpMode = (q['udp_relay_mode'] ?? 'native').trim();
    final insecure = _isTruthy(q['allow_insecure'] ?? q['insecure']);

    final outbound = <String, dynamic>{
      'type': 'tuic',
      'tag': tag,
      'server': server,
      'server_port': port,
      'uuid': uuid,
      if (password.isNotEmpty) 'password': password,
      'congestion_control': cc,
      'udp_relay_mode': udpMode,
      'tls': {
        'enabled': true,
        'server_name': sni.isNotEmpty ? sni : server,
        if (insecure) 'insecure': true,
        if (alpnRaw.isNotEmpty)
          'alpn': alpnRaw.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
      },
    };

    return ProxyNode(
      id: _nextId('tuic'),
      tag: tag,
      protocol: ProxyProtocol.tuic,
      server: server,
      serverPort: port,
      outboundConfig: outbound,
      rawUri: rawUri,
      securityLabel: 'tls',
    );
  }

  static List<ProxyNode> parseInput(String rawInput) {
    var content = rawInput.trim();
    if (content.isEmpty) {
      throw const FormatException('Input is empty');
    }

    // Raw sing-box JSON config or outbound object
    if (content.startsWith('{') || content.startsWith('[')) {
      final parsed = jsonDecode(content);
      final rawOutbounds = <Map<String, dynamic>>[];
      if (parsed is Map && parsed['outbounds'] is List) {
        for (final item in parsed['outbounds'] as List) {
          if (item is Map) {
            final map = Map<String, dynamic>.from(item);
            final type = (map['type'] ?? '').toString();
            if (const {
              'direct',
              'block',
              'dns',
              'selector',
              'urltest',
            }.contains(type)) {
              continue;
            }
            rawOutbounds.add(map);
          }
        }
      } else if (parsed is List) {
        for (final item in parsed) {
          if (item is Map) {
            rawOutbounds.add(Map<String, dynamic>.from(item));
          }
        }
      } else if (parsed is Map && parsed['type'] != null) {
        rawOutbounds.add(Map<String, dynamic>.from(parsed));
      }
      if (rawOutbounds.isEmpty) {
        throw const FormatException('No proxy outbounds found in JSON');
      }
      return _deduplicateTags(
        rawOutbounds.map((ob) {
          final type = (ob['type'] ?? '').toString();
          final tag = (ob['tag'] ?? 'node').toString();
          final server = (ob['server'] ?? '').toString();
          final port = (ob['server_port'] as num?)?.toInt() ?? 443;
          final protocol = switch (type) {
            'vless' => ProxyProtocol.vless,
            'vmess' => ProxyProtocol.vmess,
            'trojan' => ProxyProtocol.trojan,
            'shadowsocks' => ProxyProtocol.shadowsocks,
            'hysteria2' => ProxyProtocol.hysteria2,
            'tuic' => ProxyProtocol.tuic,
            _ => ProxyProtocol.rawJson,
          };
          final tls = ob['tls'];
          String? securityLabel;
          if (tls is Map) {
            if (tls['reality'] is Map && tls['reality']['enabled'] == true) {
              securityLabel = 'reality';
            } else if (tls['enabled'] == true) {
              securityLabel = 'tls';
            }
          }
          return ProxyNode(
            id: _nextId('json'),
            tag: tag,
            protocol: protocol,
            server: server,
            serverPort: port,
            outboundConfig: ob,
            securityLabel: securityLabel,
          );
        }).toList(),
      );
    }

    // Base64-encoded subscription content
    if (_looksLikeBase64(content)) {
      try {
        final decoded = _safeBase64Decode(content);
        if (decoded.contains('://') || decoded.trimLeft().startsWith('{')) {
          content = decoded;
        }
      } catch (_) {
        // Not base64, continue parsing as lines
      }
    }

    final nodes = <ProxyNode>[];
    final errors = <String>[];
    for (final rawLine in content.split(RegExp(r'\r?\n'))) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      if (!line.contains('://')) continue;
      try {
        nodes.add(parseSingle(line));
      } catch (e) {
        errors.add(e.toString());
      }
    }

    if (nodes.isEmpty) {
      throw FormatException(
        errors.isNotEmpty
            ? 'Failed to parse input: ${errors.first}'
            : 'No supported proxy URI found',
      );
    }

    return _deduplicateTags(nodes);
  }

  static List<ProxyNode> _deduplicateTags(List<ProxyNode> nodes) {
    final seen = <String, int>{};
    final reserved = <String>{'proxy', 'direct', 'auto'};
    return nodes.map((node) {
      var base = node.tag.trim().isEmpty ? '${node.server}:${node.serverPort}' : node.tag.trim();
      if (reserved.contains(base.toLowerCase())) {
        base = '$base-node';
      }
      final count = (seen[base] ?? 0) + 1;
      seen[base] = count;
      final uniqueTag = count == 1 ? base : '$base ($count)';
      final updatedOutbound = Map<String, dynamic>.from(node.outboundConfig)
        ..['tag'] = uniqueTag;
      return node.copyWith(tag: uniqueTag, outboundConfig: updatedOutbound);
    }).toList();
  }

  static Future<ProxyProfile> fetchSubscription(
    String url, {
    String? customName,
    http.Client? client,
    int? localProxyPort,
    bool preferProxy = false,
  }) async {
    final parsedUrl = Uri.parse(url.trim());
    if (!parsedUrl.hasScheme ||
        (parsedUrl.scheme != 'http' && parsedUrl.scheme != 'https')) {
      throw const FormatException('Subscription URL must start with http:// or https://');
    }

    const reqHeaders = {
      'User-Agent': 'HiddifyNext/2.0 (sing-box)',
      'Accept': '*/*',
    };

    late final int statusCode;
    late final List<int> bodyBytes;
    late final Map<String, String> headers;

    if (client != null) {
      final response = await client
          .get(parsedUrl, headers: reqHeaders)
          .timeout(const Duration(seconds: 20));
      statusCode = response.statusCode;
      bodyBytes = response.bodyBytes;
      headers = {
        for (final entry in response.headers.entries)
          entry.key.toLowerCase(): entry.value,
      };
    } else {
      final res = await LocalProxyHelper.getBytesWithProxyFallback(
        parsedUrl,
        headers: reqHeaders,
        preferredMixedPort: localProxyPort,
        preferProxy: preferProxy,
        timeout: const Duration(seconds: 20),
      );
      statusCode = res.statusCode;
      bodyBytes = res.bodyBytes;
      headers = res.headers;
    }

    if (statusCode < 200 || statusCode >= 300) {
      throw HttpExceptionWithStatus(
        statusCode,
        'Subscription request failed (HTTP $statusCode)',
      );
    }

    final body = utf8.decode(bodyBytes, allowMalformed: true);
    final nodes = parseInput(body);

    int? upload;
    int? download;
    int? total;
    int? expire;
    final userInfo = headers['subscription-userinfo'];
    if (userInfo != null) {
      for (final pair in userInfo.split(';')) {
        final kv = pair.trim().split('=');
        if (kv.length != 2) continue;
        final k = kv[0].trim().toLowerCase();
        final v = int.tryParse(kv[1].trim());
        switch (k) {
          case 'upload':
            upload = v;
          case 'download':
            download = v;
          case 'total':
            total = v;
          case 'expire':
            expire = v;
        }
      }
    }

    String name = customName?.trim() ?? '';
    if (name.isEmpty) {
      final profileTitle = headers['profile-title'];
      if (profileTitle != null && profileTitle.trim().isNotEmpty) {
        if (profileTitle.startsWith('base64:')) {
          try {
            name = _safeBase64Decode(profileTitle.substring(7)).trim();
          } catch (_) {
            name = profileTitle.trim();
          }
        } else {
          name = profileTitle.trim();
        }
      }
    }
    if (name.isEmpty) {
      name = parsedUrl.host;
    }

    return ProxyProfile(
      id: _nextId('sub'),
      name: name,
      nodes: nodes,
      selectedNodeId: nodes.first.id,
      updatedAt: DateTime.now(),
      subscriptionUrl: url.trim(),
      uploadBytes: upload,
      downloadBytes: download,
      totalBytes: total,
      expireTimestamp: expire,
    );
  }
}

class HttpExceptionWithStatus implements Exception {
  const HttpExceptionWithStatus(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => message;
}
