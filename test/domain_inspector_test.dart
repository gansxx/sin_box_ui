import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sin_box_ui/features/connections/models/domain_detail.dart';
import 'package:sin_box_ui/features/connections/services/domain_inspector_service.dart';
import 'package:sin_box_ui/features/core/services/clash_api_client.dart';

void main() {
  group('DomainInspectorService pure helpers', () {
    test('extractRegistrableDomain handles subdomains, multi-part TLDs, ports, and IPs', () {
      expect(
        DomainInspectorService.extractRegistrableDomain('www.bilibili.com'),
        'bilibili.com',
      );
      expect(
        DomainInspectorService.extractRegistrableDomain('sub.api.example.com:443'),
        'example.com',
      );
      expect(
        DomainInspectorService.extractRegistrableDomain('a.b.gov.cn'),
        'b.gov.cn',
      );
      expect(
        DomainInspectorService.extractRegistrableDomain('shop.example.co.uk.'),
        'example.co.uk',
      );
      expect(
        DomainInspectorService.extractRegistrableDomain('www.example.com.cn'),
        'example.com.cn',
      );
      expect(DomainInspectorService.extractRegistrableDomain('1.1.1.1'), isNull);
      expect(DomainInspectorService.extractRegistrableDomain('[::1]:443'), isNull);
      expect(DomainInspectorService.extractRegistrableDomain('::1'), isNull);
      expect(DomainInspectorService.extractRegistrableDomain('localhost'), isNull);
      expect(DomainInspectorService.extractRegistrableDomain('unknown'), isNull);
    });

    test('extractIcpProvince maps Chinese licence prefixes', () {
      expect(
        DomainInspectorService.extractIcpProvince('沪ICP备13002172号-3'),
        '中国 上海',
      );
      expect(
        DomainInspectorService.extractIcpProvince('京ICP备030173号'),
        '中国 北京',
      );
      expect(
        DomainInspectorService.extractIcpProvince('粤B2-20090059'),
        '中国 广东',
      );
      expect(
        DomainInspectorService.extractIcpProvince(''),
        isNull,
      );
    });

    test('detects Fake-IP and private addresses locally', () {
      expect(DomainInspectorService.isFakeIp('198.18.0.15'), isTrue);
      expect(DomainInspectorService.isFakeIp('198.19.255.2'), isTrue);
      expect(DomainInspectorService.isFakeIp('221.178.63.10'), isFalse);

      expect(DomainInspectorService.isPrivateOrLoopbackIp('127.0.0.1'), isTrue);
      expect(DomainInspectorService.isPrivateOrLoopbackIp('192.168.1.1'), isTrue);
      expect(DomainInspectorService.isPrivateOrLoopbackIp('10.0.0.5'), isTrue);
      expect(DomainInspectorService.isPrivateOrLoopbackIp('172.16.10.2'), isTrue);
      expect(DomainInspectorService.isPrivateOrLoopbackIp('172.66.0.243'), isFalse);
    });

    test('parseUapisIcp parses registered and NOT_FOUND responses', () {
      final found = DomainInspectorService.parseUapisIcp('bilibili.com', {
        'code': '200',
        'domain': 'bilibili.com',
        'serviceLicence': '沪ICP备13002172号-3',
        'unitName': '上海宽娱数码科技有限公司',
        'natureName': '企业',
      });
      expect(found.hasIcp, isTrue);
      expect(found.licence, '沪ICP备13002172号-3');
      expect(found.unitName, '上海宽娱数码科技有限公司');
      expect(found.natureName, '企业');
      expect(found.province, '中国 上海');

      final missing = DomainInspectorService.parseUapisIcp('example.com', {
        'code': 'NOT_FOUND',
        'message': 'No ICP record found for this domain.',
      });
      expect(missing.hasIcp, isFalse);
      expect(missing.error, isNull);
    });

    test('parseUapisWhois extracts registrant region and detects redaction', () {
      final normal = DomainInspectorService.parseUapisWhois({
        'registered': true,
        'whois': {
          'registrant': {
            'organization': 'Example Corp',
            'country': 'CN',
            'province': 'Beijing',
            'city': 'Beijing',
          },
          'registrar': {
            'name': 'Alibaba Cloud Computing Ltd.',
            'country': 'CN',
          },
        },
      });
      expect(normal.organization, 'Example Corp');
      expect(normal.displayRegion, 'CN · Beijing');
      expect(normal.privacyRedacted, isFalse);
      expect(normal.registrar, 'Alibaba Cloud Computing Ltd.');

      final redacted = DomainInspectorService.parseUapisWhois({
        'registered': true,
        'whois': {
          'registrant': {
            'organization': 'REDACTED FOR PRIVACY',
            'country': 'REDACTED',
          },
          'registrar': {
            'name': 'Cloudflare, Inc.',
          },
        },
      });
      expect(redacted.organization, isNull);
      expect(redacted.displayRegion, isNull);
      expect(redacted.privacyRedacted, isTrue);
      expect(redacted.registrar, 'Cloudflare, Inc.');
    });

    test('parseRdap extracts registrant and registrar vcard info', () {
      final info = DomainInspectorService.parseRdap({
        'entities': [
          {
            'roles': ['registrant'],
            'vcardArray': [
              'vcard',
              [
                ['fn', {}, 'text', 'ACME Inc.'],
                ['org', {}, 'text', 'ACME Holdings'],
                ['adr', {}, 'text', ['', '', '', 'San Francisco', 'CA', '94107', 'US']],
              ],
            ],
          },
          {
            'roles': ['registrar'],
            'vcardArray': [
              'vcard',
              [
                ['fn', {}, 'text', 'MarkMonitor Inc.'],
              ],
            ],
          },
        ],
      });
      expect(info.organization, 'ACME Holdings');
      expect(info.displayRegion, 'US · CA · San Francisco');
      expect(info.registrar, 'MarkMonitor Inc.');
      expect(info.privacyRedacted, isFalse);
    });

    test('parseDohJson extracts CNAME chain and A/AAAA IPs', () {
      final parsed = DomainInspectorService.parseDohJson({
        'Answer': [
          {'type': 5, 'data': 'a.w.bilicdn1.com.'},
          {'type': 1, 'data': '221.178.63.10'},
          {'type': 28, 'data': '2409:8c54:100::1'},
        ],
      });
      expect(parsed.cnames, ['a.w.bilicdn1.com']);
      expect(parsed.ips, ['221.178.63.10', '2409:8c54:100::1']);
    });

    test('analyzeCdn detects CDN providers and GeoDNS split-horizon', () {
      final result = DomainInspectorService.analyzeCdn(
        directCnames: ['a.w.bilicdn1.com'],
        globalCnames: ['edge.cloudflare.net'],
        directIps: const [
          DomainIpGeoInfo(
            ip: '221.178.63.10',
            region: '中国 重庆',
            isp: 'China Mobile',
            asn: 'AS9808',
          ),
        ],
        globalIps: const [
          DomainIpGeoInfo(
            ip: '172.66.0.243',
            region: '美国 California San Francisco',
            isp: 'CLOUDFLARENET',
            asn: 'AS13335',
          ),
        ],
      );
      expect(result.isCdn, isTrue);
      expect(result.providers, containsAll(['Bilibili CDN', 'Cloudflare']));
      expect(result.note, contains('GeoDNS'));
    });
  });

  group('ActiveConnection classification', () {
    test('classifies proxy, direct, reject, and parses destinationIp/rawHost', () {
      final proxyConn = ActiveConnection.fromJson({
        'id': '1',
        'metadata': {
          'host': 'www.bilibili.com',
          'destinationIP': '221.178.63.10',
          'destinationPort': '443',
          'network': 'tcp',
          'processPath': r'C:\Program Files\chrome.exe',
        },
        'chains': ['US-Node', 'proxy'],
        'upload': 120,
        'download': 4800,
        'rule': 'final',
        'rulePayload': '',
      });
      expect(proxyConn.isProxied, isTrue);
      expect(proxyConn.isDirect, isFalse);
      expect(proxyConn.category, ConnectionCategory.proxy);
      expect(proxyConn.rawHost, 'www.bilibili.com');
      expect(proxyConn.isDomainHost, isTrue);
      expect(proxyConn.destinationIp, '221.178.63.10');
      expect(proxyConn.destinationPort, '443');
      expect(proxyConn.process, 'chrome.exe');

      final directConn = ActiveConnection.fromJson({
        'id': '2',
        'metadata': {
          'host': 'baidu.com',
          'destinationPort': '443',
          'network': 'tcp',
        },
        'chains': ['direct'],
      });
      expect(directConn.isProxied, isFalse);
      expect(directConn.isDirect, isTrue);
      expect(directConn.category, ConnectionCategory.direct);

      final rejectConn = ActiveConnection.fromJson({
        'id': '3',
        'metadata': {
          'host': 'ads.example.com',
          'destinationPort': '443',
          'network': 'udp',
        },
        'chains': ['reject'],
      });
      expect(rejectConn.isProxied, isFalse);
      expect(rejectConn.isDirect, isFalse);
      expect(rejectConn.isRejected, isTrue);
      expect(rejectConn.category, ConnectionCategory.other);

      final ipv6Conn = ActiveConnection.fromJson({
        'id': '4',
        'metadata': {
          'host': '',
          'destinationIP': '2001:4860:4860::8888',
          'destinationPort': '443',
          'network': 'tcp',
        },
        'chains': ['proxy'],
      });
      expect(ipv6Conn.isDomainHost, isFalse);
      expect(ipv6Conn.destinationIp, '2001:4860:4860::8888');
    });
  });

  group('Persistent ICP cache', () {
    test('loads valid cached ICP entries and evicts expired entries (>7 days)', () async {
      final now = DateTime.now();
      final freshMs = now.subtract(const Duration(days: 2)).millisecondsSinceEpoch;
      final expiredMs = now.subtract(const Duration(days: 9)).millisecondsSinceEpoch;
      SharedPreferences.setMockInitialValues({
        DomainInspectorService.icpPrefsKey: jsonEncode({
          'fresh.cn': {
            'hasIcp': true,
            'licence': '京ICP备123456号',
            'unitName': '测试公司',
            'natureName': '企业',
            'province': '中国 北京',
            'source': 'uapis.cn',
            'storedAtMs': freshMs,
          },
          'stale.cn': {
            'hasIcp': true,
            'licence': '沪ICP备000001号',
            'storedAtMs': expiredMs,
          },
        }),
      });

      final service = DomainInspectorService();
      await service.ensurePersistentCacheLoaded();

      final fresh = service.peekCachedIcp('www.fresh.cn');
      expect(fresh, isNotNull);
      expect(fresh!.hasIcp, isTrue);
      expect(fresh.licence, '京ICP备123456号');
      expect(fresh.unitName, '测试公司');

      expect(service.peekCachedIcp('stale.cn'), isNull);

      await service.clearCache();
      expect(service.peekCachedIcp('fresh.cn'), isNull);
    });
  });
}
