import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';
import '../models/proxy_node.dart';

Future<ProxyNode?> showNodeEditorDialog(
  BuildContext context, {
  required ProxyNode node,
  required bool isZh,
  bool isCreate = false,
}) async {
  return showDialog<ProxyNode>(
    context: context,
    builder: (ctx) => _NodeEditorDialog(
      node: node,
      isZh: isZh,
      isCreate: isCreate,
    ),
  );
}

Future<ProxyNode?> showCreateManualNodeDialog(
  BuildContext context, {
  required bool isZh,
}) {
  final template = ProxyNode(
    id: 'node_${DateTime.now().microsecondsSinceEpoch}',
    tag: isZh ? '新节点' : 'New Node',
    protocol: ProxyProtocol.vless,
    server: 'example.com',
    serverPort: 443,
    securityLabel: 'tls',
    outboundConfig: const {
      'type': 'vless',
      'tag': 'New Node',
      'server': 'example.com',
      'server_port': 443,
      'uuid': '00000000-0000-0000-0000-000000000000',
      'packet_encoding': 'xudp',
      'tls': {
        'enabled': true,
        'server_name': 'example.com',
        'utls': {'enabled': true, 'fingerprint': 'chrome'},
      },
    },
  );
  return showNodeEditorDialog(
    context,
    node: template,
    isZh: isZh,
    isCreate: true,
  );
}

class _NodeEditorDialog extends StatefulWidget {
  const _NodeEditorDialog({
    required this.node,
    required this.isZh,
    required this.isCreate,
  });

  final ProxyNode node;
  final bool isZh;
  final bool isCreate;

  @override
  State<_NodeEditorDialog> createState() => _NodeEditorDialogState();
}

class _NodeEditorDialogState extends State<_NodeEditorDialog> {
  bool _jsonMode = false;
  String? _error;

  late ProxyProtocol _protocol;
  late Map<String, dynamic> _workingOutbound;

  late final TextEditingController _tagCtrl;
  late final TextEditingController _serverCtrl;
  late final TextEditingController _portCtrl;
  late final TextEditingController _uuidCtrl;
  late final TextEditingController _passwordCtrl;
  late final TextEditingController _flowCtrl;
  late final TextEditingController _methodCtrl;
  late final TextEditingController _alterIdCtrl;
  late final TextEditingController _obfsTypeCtrl;
  late final TextEditingController _obfsPwdCtrl;
  late final TextEditingController _ccCtrl;
  late final TextEditingController _udpModeCtrl;

  // Transport
  String _transportType = 'none';
  late final TextEditingController _trPathCtrl;
  late final TextEditingController _trHostCtrl;

  // TLS / Reality
  String _security = 'none';
  bool _insecure = false;
  late final TextEditingController _sniCtrl;
  late final TextEditingController _alpnCtrl;
  late final TextEditingController _fpCtrl;
  late final TextEditingController _pbkCtrl;
  late final TextEditingController _sidCtrl;

  // Raw JSON editor
  late final TextEditingController _jsonCtrl;

  static Map<String, dynamic> _deepCopy(Map<String, dynamic> src) =>
      Map<String, dynamic>.from(jsonDecode(jsonEncode(src)) as Map);

  @override
  void initState() {
    super.initState();
    _protocol = widget.node.protocol;
    _workingOutbound = _deepCopy(widget.node.outboundConfig);

    _tagCtrl = TextEditingController();
    _serverCtrl = TextEditingController();
    _portCtrl = TextEditingController();
    _uuidCtrl = TextEditingController();
    _passwordCtrl = TextEditingController();
    _flowCtrl = TextEditingController();
    _methodCtrl = TextEditingController();
    _alterIdCtrl = TextEditingController();
    _obfsTypeCtrl = TextEditingController();
    _obfsPwdCtrl = TextEditingController();
    _ccCtrl = TextEditingController();
    _udpModeCtrl = TextEditingController();
    _trPathCtrl = TextEditingController();
    _trHostCtrl = TextEditingController();
    _sniCtrl = TextEditingController();
    _alpnCtrl = TextEditingController();
    _fpCtrl = TextEditingController();
    _pbkCtrl = TextEditingController();
    _sidCtrl = TextEditingController();
    _jsonCtrl = TextEditingController();

    _loadFormFromOutbound(_workingOutbound, nodeMeta: widget.node);
    _jsonCtrl.text = const JsonEncoder.withIndent('  ').convert(_workingOutbound);
  }

  @override
  void dispose() {
    for (final c in [
      _tagCtrl,
      _serverCtrl,
      _portCtrl,
      _uuidCtrl,
      _passwordCtrl,
      _flowCtrl,
      _methodCtrl,
      _alterIdCtrl,
      _obfsTypeCtrl,
      _obfsPwdCtrl,
      _ccCtrl,
      _udpModeCtrl,
      _trPathCtrl,
      _trHostCtrl,
      _sniCtrl,
      _alpnCtrl,
      _fpCtrl,
      _pbkCtrl,
      _sidCtrl,
      _jsonCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  ProxyProtocol _protocolFromType(String type) {
    return switch (type.toLowerCase()) {
      'vless' => ProxyProtocol.vless,
      'vmess' => ProxyProtocol.vmess,
      'trojan' => ProxyProtocol.trojan,
      'shadowsocks' => ProxyProtocol.shadowsocks,
      'hysteria2' => ProxyProtocol.hysteria2,
      'tuic' => ProxyProtocol.tuic,
      _ => ProxyProtocol.rawJson,
    };
  }

  String _typeFromProtocol(ProxyProtocol p) {
    return switch (p) {
      ProxyProtocol.vless => 'vless',
      ProxyProtocol.vmess => 'vmess',
      ProxyProtocol.trojan => 'trojan',
      ProxyProtocol.shadowsocks => 'shadowsocks',
      ProxyProtocol.hysteria2 => 'hysteria2',
      ProxyProtocol.tuic => 'tuic',
      ProxyProtocol.rawJson => (_workingOutbound['type'] ?? 'vless').toString(),
    };
  }

  void _loadFormFromOutbound(Map<String, dynamic> ob, {ProxyNode? nodeMeta}) {
    final typeStr = (ob['type'] ?? '').toString();
    if (typeStr.isNotEmpty) {
      _protocol = _protocolFromType(typeStr);
    } else if (nodeMeta != null) {
      _protocol = nodeMeta.protocol;
    }
    _tagCtrl.text = (ob['tag'] ?? nodeMeta?.tag ?? '').toString();
    _serverCtrl.text = (ob['server'] ?? nodeMeta?.server ?? '').toString();
    _portCtrl.text = ((ob['server_port'] as num?)?.toInt() ?? nodeMeta?.serverPort ?? 443).toString();
    _uuidCtrl.text = (ob['uuid'] ?? '').toString();
    _passwordCtrl.text = (ob['password'] ?? '').toString();
    _flowCtrl.text = (ob['flow'] ?? '').toString();
    _methodCtrl.text = (ob['method'] ?? ob['security'] ?? '').toString();
    _alterIdCtrl.text = ((ob['alter_id'] as num?)?.toInt() ?? 0).toString();

    final obfs = ob['obfs'] is Map ? Map<String, dynamic>.from(ob['obfs'] as Map) : null;
    _obfsTypeCtrl.text = (obfs?['type'] ?? '').toString();
    _obfsPwdCtrl.text = (obfs?['password'] ?? '').toString();

    _ccCtrl.text = (ob['congestion_control'] ?? 'bbr').toString();
    _udpModeCtrl.text = (ob['udp_relay_mode'] ?? 'native').toString();

    final tr = ob['transport'] is Map
        ? Map<String, dynamic>.from(ob['transport'] as Map)
        : null;
    final trType = (tr?['type'] ?? 'none').toString().toLowerCase();
    _transportType = const ['ws', 'grpc', 'http', 'httpupgrade'].contains(trType)
        ? trType
        : 'none';
    _trPathCtrl.text = _transportType == 'grpc'
        ? (tr?['service_name'] ?? '').toString()
        : (tr?['path'] ?? '').toString();
    final trHeaders = tr?['headers'] is Map
        ? Map<String, dynamic>.from(tr!['headers'] as Map)
        : null;
    final rawHost = tr?['host'];
    if (rawHost is List) {
      _trHostCtrl.text = rawHost.join(', ');
    } else if (rawHost != null) {
      _trHostCtrl.text = rawHost.toString();
    } else {
      _trHostCtrl.text = (trHeaders?['Host'] ?? trHeaders?['host'] ?? '').toString();
    }

    final tls = ob['tls'] is Map ? Map<String, dynamic>.from(ob['tls'] as Map) : null;
    final reality = tls?['reality'] is Map
        ? Map<String, dynamic>.from(tls!['reality'] as Map)
        : null;
    final utls = tls?['utls'] is Map
        ? Map<String, dynamic>.from(tls!['utls'] as Map)
        : null;
    if (tls != null && tls['enabled'] == true) {
      _security = (reality != null && reality['enabled'] == true) ? 'reality' : 'tls';
    } else {
      _security = 'none';
    }
    _insecure = tls?['insecure'] == true;
    _sniCtrl.text = (tls?['server_name'] ?? '').toString();
    final alpn = tls?['alpn'];
    _alpnCtrl.text = alpn is List ? alpn.join(', ') : (alpn?.toString() ?? '');
    _fpCtrl.text = (utls?['fingerprint'] ?? '').toString();
    _pbkCtrl.text = (reality?['public_key'] ?? '').toString();
    _sidCtrl.text = (reality?['short_id'] ?? '').toString();
  }

  Map<String, dynamic>? _buildOutboundFromForm() {
    final tag = _tagCtrl.text.trim();
    final server = _serverCtrl.text.trim();
    final port = int.tryParse(_portCtrl.text.trim());
    if (tag.isEmpty) {
      _error = widget.isZh ? '节点名称不能为空' : 'Node name is required';
      return null;
    }
    if (server.isEmpty) {
      _error = widget.isZh ? '服务器地址不能为空' : 'Server address is required';
      return null;
    }
    if (port == null || port < 1 || port > 65535) {
      _error = widget.isZh ? '端口必须在 1 ~ 65535 之间' : 'Port must be 1..65535';
      return null;
    }

    final ob = _deepCopy(_workingOutbound);
    ob['type'] = _typeFromProtocol(_protocol);
    ob['tag'] = tag;
    ob['server'] = server;
    ob['server_port'] = port;

    switch (_protocol) {
      case ProxyProtocol.vless:
        ob['uuid'] = _uuidCtrl.text.trim();
        final flow = _flowCtrl.text.trim();
        if (flow.isNotEmpty) {
          ob['flow'] = flow;
        } else {
          ob.remove('flow');
        }
        ob.putIfAbsent('packet_encoding', () => 'xudp');
      case ProxyProtocol.vmess:
        ob['uuid'] = _uuidCtrl.text.trim();
        ob['security'] =
            _methodCtrl.text.trim().isEmpty ? 'auto' : _methodCtrl.text.trim();
        ob['alter_id'] = int.tryParse(_alterIdCtrl.text.trim()) ?? 0;
      case ProxyProtocol.trojan:
        ob['password'] = _passwordCtrl.text;
      case ProxyProtocol.shadowsocks:
        ob['method'] = _methodCtrl.text.trim().isEmpty
            ? 'aes-256-gcm'
            : _methodCtrl.text.trim();
        ob['password'] = _passwordCtrl.text;
      case ProxyProtocol.hysteria2:
        if (_passwordCtrl.text.isNotEmpty) {
          ob['password'] = _passwordCtrl.text;
        }
        final obfsType = _obfsTypeCtrl.text.trim();
        if (obfsType.isNotEmpty && obfsType != 'none') {
          ob['obfs'] = {
            'type': obfsType,
            if (_obfsPwdCtrl.text.isNotEmpty) 'password': _obfsPwdCtrl.text,
          };
        } else {
          ob.remove('obfs');
        }
      case ProxyProtocol.tuic:
        ob['uuid'] = _uuidCtrl.text.trim();
        if (_passwordCtrl.text.isNotEmpty) {
          ob['password'] = _passwordCtrl.text;
        }
        ob['congestion_control'] =
            _ccCtrl.text.trim().isEmpty ? 'bbr' : _ccCtrl.text.trim();
        ob['udp_relay_mode'] =
            _udpModeCtrl.text.trim().isEmpty ? 'native' : _udpModeCtrl.text.trim();
      case ProxyProtocol.rawJson:
        break;
    }

    // Transport (vless/vmess/trojan)
    if (_protocol == ProxyProtocol.vless ||
        _protocol == ProxyProtocol.vmess ||
        _protocol == ProxyProtocol.trojan) {
      if (_transportType == 'none') {
        ob.remove('transport');
      } else {
        final path = _trPathCtrl.text.trim();
        final host = _trHostCtrl.text.trim();
        final tr = <String, dynamic>{'type': _transportType};
        if (_transportType == 'grpc') {
          if (path.isNotEmpty) tr['service_name'] = path;
        } else if (_transportType == 'ws') {
          if (path.isNotEmpty) tr['path'] = path;
          if (host.isNotEmpty) tr['headers'] = {'Host': host};
        } else if (_transportType == 'http') {
          if (path.isNotEmpty) tr['path'] = path;
          if (host.isNotEmpty) {
            tr['host'] = host
                .split(',')
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty)
                .toList();
          }
        } else if (_transportType == 'httpupgrade') {
          if (path.isNotEmpty) tr['path'] = path;
          if (host.isNotEmpty) tr['host'] = host;
        }
        ob['transport'] = tr;
      }
    }

    // TLS / Reality
    if (_protocol != ProxyProtocol.shadowsocks && _protocol != ProxyProtocol.rawJson) {
      if (_security == 'none') {
        ob.remove('tls');
      } else {
        final sni = _sniCtrl.text.trim();
        final alpnList = _alpnCtrl.text
            .split(',')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
        final fp = _fpCtrl.text.trim();
        final tls = <String, dynamic>{
          'enabled': true,
          'server_name': sni.isNotEmpty ? sni : server,
          if (_insecure) 'insecure': true,
          if (alpnList.isNotEmpty) 'alpn': alpnList,
        };
        if (fp.isNotEmpty || _security == 'reality') {
          tls['utls'] = {
            'enabled': true,
            'fingerprint': fp.isNotEmpty ? fp : 'chrome',
          };
        }
        if (_security == 'reality') {
          tls['reality'] = {
            'enabled': true,
            'public_key': _pbkCtrl.text.trim(),
            'short_id': _sidCtrl.text.trim(),
          };
        }
        ob['tls'] = tls;
      }
    }

    _error = null;
    return ob;
  }

  void _switchMode(bool toJson) {
    if (toJson == _jsonMode) return;
    if (toJson) {
      final built = _buildOutboundFromForm();
      if (built != null) {
        _workingOutbound = built;
        _jsonCtrl.text = const JsonEncoder.withIndent('  ').convert(built);
      }
      setState(() {
        _jsonMode = true;
        _error = null;
      });
    } else {
      try {
        final decoded = jsonDecode(_jsonCtrl.text);
        if (decoded is! Map) {
          throw const FormatException('JSON must be an outbound object');
        }
        final ob = Map<String, dynamic>.from(decoded);
        _workingOutbound = ob;
        _loadFormFromOutbound(ob);
        setState(() {
          _jsonMode = false;
          _error = null;
        });
      } catch (e) {
        setState(() => _error = 'JSON 格式错误: $e');
      }
    }
  }

  void _save() {
    Map<String, dynamic> finalOb;
    if (_jsonMode) {
      try {
        final decoded = jsonDecode(_jsonCtrl.text);
        if (decoded is! Map) {
          setState(() => _error = widget.isZh ? 'JSON 必须是对象' : 'JSON must be object');
          return;
        }
        finalOb = Map<String, dynamic>.from(decoded);
      } catch (e) {
        setState(() => _error = 'JSON 格式错误: $e');
        return;
      }
    } else {
      final built = _buildOutboundFromForm();
      if (built == null) {
        setState(() {});
        return;
      }
      finalOb = built;
    }

    final tag = (finalOb['tag'] ?? widget.node.tag).toString().trim();
    final server = (finalOb['server'] ?? widget.node.server).toString().trim();
    final port = (finalOb['server_port'] as num?)?.toInt() ?? widget.node.serverPort;
    final protocol = _protocolFromType((finalOb['type'] ?? '').toString());
    final tls = finalOb['tls'];
    String? securityLabel;
    if (tls is Map) {
      if (tls['reality'] is Map && tls['reality']['enabled'] == true) {
        securityLabel = 'reality';
      } else if (tls['enabled'] == true) {
        securityLabel = 'tls';
      }
    }

    final updated = ProxyNode(
      id: widget.node.id,
      tag: tag.isEmpty ? '$server:$port' : tag,
      protocol: protocol,
      server: server,
      serverPort: port,
      outboundConfig: finalOb,
      rawUri: '', // clear stale URI since node config was modified
      securityLabel: securityLabel,
      latencyMs: widget.node.latencyMs,
    );
    Navigator.of(context).pop(updated);
  }

  @override
  Widget build(BuildContext context) {
    final isZh = widget.isZh;
    final title = widget.isCreate
        ? (isZh ? '新建节点' : 'Create Node')
        : (isZh ? '编辑节点 · ${widget.node.tag}' : 'Edit Node · ${widget.node.tag}');

    return AlertDialog(
      title: Row(
        children: [
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
          const SizedBox(width: 8),
          SegmentedButton<bool>(
            style: SegmentedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              textStyle: const TextStyle(fontSize: 11),
            ),
            segments: [
              ButtonSegment(value: false, label: Text(isZh ? '表单' : 'Form')),
              const ButtonSegment(value: true, label: Text('JSON')),
            ],
            selected: {_jsonMode},
            onSelectionChanged: (sel) => _switchMode(sel.first),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: _jsonMode ? _buildJsonEditor() : _buildFormEditor(isZh),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(isZh ? '取消' : 'Cancel'),
        ),
        FilledButton.icon(
          onPressed: _save,
          icon: const Icon(Icons.save_rounded, size: 16),
          label: Text(isZh ? '保存' : 'Save'),
        ),
      ],
    );
  }

  Widget _buildJsonEditor() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _jsonCtrl,
          maxLines: 18,
          minLines: 12,
          style: const TextStyle(fontFamily: AppTheme.monoFont, fontSize: 12),
          decoration: const InputDecoration(
            labelText: 'sing-box Outbound JSON',
            alignLabelWithHint: true,
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: const TextStyle(color: AppTheme.accentRed, fontSize: 12)),
        ],
      ],
    );
  }

  Widget _buildFormEditor(bool isZh) {
    final supportsTransport = _protocol == ProxyProtocol.vless ||
        _protocol == ProxyProtocol.vmess ||
        _protocol == ProxyProtocol.trojan;
    final supportsTls = _protocol != ProxyProtocol.shadowsocks &&
        _protocol != ProxyProtocol.rawJson;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              flex: 2,
              child: TextField(
                controller: _tagCtrl,
                decoration: InputDecoration(
                  labelText: isZh ? '节点名称 (tag)' : 'Node Name (tag)',
                  isDense: true,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: DropdownButtonFormField<ProxyProtocol>(
                initialValue: _protocol,
                decoration: InputDecoration(
                  labelText: isZh ? '协议' : 'Protocol',
                  isDense: true,
                ),
                items: ProxyProtocol.values
                    .map((p) => DropdownMenuItem(
                          value: p,
                          child: Text(p.displayName),
                        ))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _protocol = v);
                },
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              flex: 3,
              child: TextField(
                controller: _serverCtrl,
                decoration: InputDecoration(
                  labelText: isZh ? '服务器地址' : 'Server Address',
                  isDense: true,
                ),
                style: const TextStyle(fontFamily: AppTheme.monoFont, fontSize: 13),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _portCtrl,
                keyboardType: TextInputType.number,
                decoration: InputDecoration(
                  labelText: isZh ? '端口' : 'Port',
                  isDense: true,
                ),
                style: const TextStyle(fontFamily: AppTheme.monoFont, fontSize: 13),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (_protocol == ProxyProtocol.vless) ...[
          TextField(
            controller: _uuidCtrl,
            decoration: const InputDecoration(labelText: 'UUID', isDense: true),
            style: const TextStyle(fontFamily: AppTheme.monoFont, fontSize: 12),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _flowCtrl,
            decoration: const InputDecoration(
              labelText: 'Flow (e.g. xtls-rprx-vision)',
              isDense: true,
            ),
            style: const TextStyle(fontFamily: AppTheme.monoFont, fontSize: 12),
          ),
        ] else if (_protocol == ProxyProtocol.vmess) ...[
          TextField(
            controller: _uuidCtrl,
            decoration: const InputDecoration(labelText: 'UUID', isDense: true),
            style: const TextStyle(fontFamily: AppTheme.monoFont, fontSize: 12),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _methodCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Security (auto / aes-128-gcm)',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _alterIdCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Alter ID', isDense: true),
                ),
              ),
            ],
          ),
        ] else if (_protocol == ProxyProtocol.trojan) ...[
          TextField(
            controller: _passwordCtrl,
            decoration: const InputDecoration(labelText: 'Password', isDense: true),
            style: const TextStyle(fontFamily: AppTheme.monoFont, fontSize: 12),
          ),
        ] else if (_protocol == ProxyProtocol.shadowsocks) ...[
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _methodCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Method (e.g. aes-256-gcm)',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _passwordCtrl,
                  decoration: const InputDecoration(labelText: 'Password', isDense: true),
                ),
              ),
            ],
          ),
        ] else if (_protocol == ProxyProtocol.hysteria2) ...[
          TextField(
            controller: _passwordCtrl,
            decoration: const InputDecoration(labelText: 'Password', isDense: true),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _obfsTypeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Obfs Type (salamander / none)',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _obfsPwdCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Obfs Password',
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
        ] else if (_protocol == ProxyProtocol.tuic) ...[
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _uuidCtrl,
                  decoration: const InputDecoration(labelText: 'UUID', isDense: true),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _passwordCtrl,
                  decoration: const InputDecoration(labelText: 'Password', isDense: true),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _ccCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Congestion Control',
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _udpModeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'UDP Relay Mode',
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
        ],
        if (supportsTransport) ...[
          const SizedBox(height: 14),
          Text(
            isZh ? '传输层 (Transport)' : 'Transport',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          DropdownButtonFormField<String>(
            initialValue: _transportType,
            decoration: const InputDecoration(labelText: 'Type', isDense: true),
            items: const [
              DropdownMenuItem(value: 'none', child: Text('TCP / None')),
              DropdownMenuItem(value: 'ws', child: Text('WebSocket (ws)')),
              DropdownMenuItem(value: 'grpc', child: Text('gRPC')),
              DropdownMenuItem(value: 'http', child: Text('HTTP/2')),
              DropdownMenuItem(value: 'httpupgrade', child: Text('HTTPUpgrade')),
            ],
            onChanged: (v) {
              if (v != null) setState(() => _transportType = v);
            },
          ),
          if (_transportType != 'none') ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _trPathCtrl,
                    decoration: InputDecoration(
                      labelText: _transportType == 'grpc' ? 'service_name' : 'Path',
                      isDense: true,
                    ),
                    style: const TextStyle(fontFamily: AppTheme.monoFont, fontSize: 12),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _trHostCtrl,
                    decoration: const InputDecoration(labelText: 'Host', isDense: true),
                    style: const TextStyle(fontFamily: AppTheme.monoFont, fontSize: 12),
                  ),
                ),
              ],
            ),
          ],
        ],
        if (supportsTls) ...[
          const SizedBox(height: 14),
          Text(
            'TLS / Reality',
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  initialValue: _security,
                  decoration: const InputDecoration(labelText: 'Security', isDense: true),
                  items: const [
                    DropdownMenuItem(value: 'none', child: Text('None')),
                    DropdownMenuItem(value: 'tls', child: Text('TLS')),
                    DropdownMenuItem(value: 'reality', child: Text('Reality')),
                  ],
                  onChanged: (v) {
                    if (v != null) setState(() => _security = v);
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _sniCtrl,
                  decoration: const InputDecoration(
                    labelText: 'SNI (server_name)',
                    isDense: true,
                  ),
                  style: const TextStyle(fontFamily: AppTheme.monoFont, fontSize: 12),
                ),
              ),
            ],
          ),
          if (_security != 'none') ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _fpCtrl,
                    decoration: const InputDecoration(
                      labelText: 'Fingerprint (utls)',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _alpnCtrl,
                    decoration: const InputDecoration(
                      labelText: 'ALPN (h2,http/1.1)',
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            if (_security == 'reality') ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: TextField(
                      controller: _pbkCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Public Key (pbk)',
                        isDense: true,
                      ),
                      style: const TextStyle(fontFamily: AppTheme.monoFont, fontSize: 12),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TextField(
                      controller: _sidCtrl,
                      decoration: const InputDecoration(
                        labelText: 'Short ID (sid)',
                        isDense: true,
                      ),
                      style: const TextStyle(fontFamily: AppTheme.monoFont, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text(
                isZh ? '跳过证书验证 (insecure)' : 'Allow Insecure Cert',
                style: const TextStyle(fontSize: 12),
              ),
              value: _insecure,
              onChanged: (v) => setState(() => _insecure = v),
            ),
          ],
        ],
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, style: const TextStyle(color: AppTheme.accentRed, fontSize: 12)),
        ],
      ],
    );
  }
}
