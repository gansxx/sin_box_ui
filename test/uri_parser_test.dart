import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:sin_box_ui/features/profile/models/proxy_node.dart';
import 'package:sin_box_ui/features/profile/services/uri_parser.dart';

void main() {
  group('ProxyUriParser', () {
    test('parses VLESS + Reality URI cleanly (dummy credentials)', () {
      const uri =
          'vless://00000000-0000-0000-0000-000000000000@example.com:443'
          '?encryption=none&flow=xtls-rprx-vision&security=reality'
          '&sni=www.example.org&fp=chrome&pbk=DUMMY_PUBLIC_KEY_123456'
          '&sid=abcd1234&type=tcp&headerType=none#Dummy-Reality';

      final node = ProxyUriParser.parseSingle(uri);
      expect(node.protocol, ProxyProtocol.vless);
      expect(node.tag, 'Dummy-Reality');
      expect(node.server, 'example.com');
      expect(node.serverPort, 443);
      expect(node.securityLabel, 'reality');

      final ob = node.outboundConfig;
      expect(ob['type'], 'vless');
      expect(ob['uuid'], '00000000-0000-0000-0000-000000000000');
      expect(ob['flow'], 'xtls-rprx-vision');
      expect(ob['packet_encoding'], 'xudp');
      expect(ob.containsKey('transport'), isFalse);

      final tls = ob['tls'] as Map<String, dynamic>;
      expect(tls['enabled'], isTrue);
      expect(tls['server_name'], 'www.example.org');
      expect((tls['utls'] as Map)['fingerprint'], 'chrome');
      expect((tls['reality'] as Map)['public_key'], 'DUMMY_PUBLIC_KEY_123456');
      expect((tls['reality'] as Map)['short_id'], 'abcd1234');
    });

    test('parses VMess base64 JSON URI', () {
      final payload = base64Encode(
        utf8.encode(
          jsonEncode({
            'v': '2',
            'ps': 'VMess-WS',
            'add': 'vmess.example.com',
            'port': '443',
            'id': '11111111-1111-1111-1111-111111111111',
            'aid': '0',
            'scy': 'auto',
            'net': 'ws',
            'type': 'none',
            'host': 'cdn.example.com',
            'path': '/ws',
            'tls': 'tls',
            'sni': 'cdn.example.com',
            'fp': 'chrome',
          }),
        ),
      );
      final node = ProxyUriParser.parseSingle('vmess://$payload');
      expect(node.protocol, ProxyProtocol.vmess);
      expect(node.tag, 'VMess-WS');
      expect((node.outboundConfig['transport'] as Map)['type'], 'ws');
      expect((node.outboundConfig['tls'] as Map)['server_name'], 'cdn.example.com');
    });

    test('parses Trojan gRPC URI', () {
      const uri =
          'trojan://secret@trojan.example.com:443?security=tls&sni=trojan.example.com&type=grpc&serviceName=gun#Trojan-gRPC';
      final node = ProxyUriParser.parseSingle(uri);
      expect(node.protocol, ProxyProtocol.trojan);
      expect(node.outboundConfig['password'], 'secret');
      expect((node.outboundConfig['transport'] as Map)['service_name'], 'gun');
    });

    test('parses Shadowsocks SIP002 URI', () {
      final creds = base64Encode(utf8.encode('aes-256-gcm:dummy-pass'));
      final node = ProxyUriParser.parseSingle('ss://$creds@ss.example.com:8388#SS-Node');
      expect(node.protocol, ProxyProtocol.shadowsocks);
      expect(node.outboundConfig['method'], 'aes-256-gcm');
      expect(node.outboundConfig['password'], 'dummy-pass');
    });

    test('parses Hysteria2 and TUIC URIs', () {
      final hy2 = ProxyUriParser.parseSingle(
        'hy2://pw@hy2.example.com:443?sni=hy2.example.com&insecure=1&obfs=salamander&obfs-password=opw#Hy2',
      );
      expect(hy2.protocol, ProxyProtocol.hysteria2);
      expect((hy2.outboundConfig['obfs'] as Map)['type'], 'salamander');

      final tuic = ProxyUriParser.parseSingle(
        'tuic://22222222-2222-2222-2222-222222222222:pw@tuic.example.com:443?sni=tuic.example.com&congestion_control=bbr#TUIC',
      );
      expect(tuic.protocol, ProxyProtocol.tuic);
      expect(tuic.outboundConfig['congestion_control'], 'bbr');
    });

    test('decodes base64 multi-line subscription and deduplicates tags', () {
      const line1 = 'trojan://p1@a.example.com:443#Same';
      const line2 = 'trojan://p2@b.example.com:443#Same';
      final encoded = base64Encode(utf8.encode('$line1\n$line2'));
      final nodes = ProxyUriParser.parseInput(encoded);
      expect(nodes.length, 2);
      expect(nodes[0].tag, 'Same');
      expect(nodes[1].tag, 'Same (2)');
    });
  });
}
