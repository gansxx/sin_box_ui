import 'package:flutter_test/flutter_test.dart';
import 'package:sin_box_ui/features/ip_check/models/ip_check_models.dart';
import 'package:sin_box_ui/features/ip_check/services/ip_check_service.dart';

void main() {
  group('IpCheckService parsers & aggregation', () {
    test('parses Cloudflare trace plain text', () {
      const trace = 'fl=1411f79\nh=1.1.1.1\nip=203.0.113.10\ncolo=NRT\nloc=JP\ntls=TLSv1.3\nwarp=off\n';
      final map = IpCheckService.parseCloudflareTrace(trace);
      expect(map['ip'], '203.0.113.10');
      expect(map['colo'], 'NRT');
      expect(map['loc'], 'JP');
      expect(map['warp'], 'off');
    });

    test('parses all 6 provider JSON schemas and computes consensus report', () {
      final ipPure = IpCheckService.parseIpPure({
        'ip': '203.0.113.10',
        'asn': 64500,
        'asOrganization': 'Example Cloud',
        'country': 'Japan',
        'countryCode': 'JP',
        'region': 'Tokyo',
        'city': 'Tokyo',
        'timezone': 'Asia/Tokyo',
        'fraudScore': 65,
        'isResidential': false,
        'isBroadcast': true,
      }, latencyMs: 120);

      final proxyCheck = IpCheckService.parseProxyCheck(
        '203.0.113.10',
        {
          'status': 'ok',
          '203.0.113.10': {
            'asn': 'AS64500',
            'range': '203.0.113.0/24',
            'provider': 'Example Cloud',
            'organisation': 'Example Cloud Ltd.',
            'country': 'Japan',
            'isocode': 'JP',
            'region': 'Tokyo',
            'city': 'Shibuya City',
            'timezone': 'Asia/Tokyo',
            'risk': 33,
            'proxy': 'no',
            'type': 'Hosting',
          },
        },
        latencyMs: 180,
        endpoint: 'https://proxycheck.io/v2/203.0.113.10',
      );

      final ipQuery = IpCheckService.parseIpQuery({
        'ip': '203.0.113.10',
        'isp': {'asn': 'AS64500', 'org': 'Example Cloud', 'isp': 'Example Cloud'},
        'location': {'country': 'Japan', 'country_code': 'JP', 'city': 'Tokyo', 'state': 'Tokyo', 'timezone': 'Asia/Tokyo'},
        'risk': {'is_mobile': false, 'is_vpn': false, 'is_tor': false, 'is_proxy': false, 'is_datacenter': true, 'risk_score': 0},
      }, latencyMs: 90, endpoint: 'https://api.ipquery.io/203.0.113.10');

      final ipWho = IpCheckService.parseIpWhoIs({
        'ip': '203.0.113.10',
        'success': true,
        'country': 'Japan',
        'country_code': 'JP',
        'region': 'Tokyo',
        'city': 'Tokyo',
        'flag': {'emoji': '🇯🇵'},
        'connection': {'asn': 64500, 'org': 'Example Cloud', 'isp': 'Example Cloud', 'type': 'hosting', 'rir': 'apnic'},
        'timezone': {'id': 'Asia/Tokyo'},
      }, latencyMs: 110, endpoint: 'https://ipwho.is/203.0.113.10');

      final ipGuide = IpCheckService.parseIpGuide({
        'ip': '203.0.113.10',
        'network': {
          'cidr': '203.0.113.0/24',
          'autonomous_system': {
            'asn': 64500,
            'name': 'EXAMPLE-NET',
            'organization': 'Example Cloud',
            'country': 'CN',
          },
        },
        'location': {'city': 'Tokyo', 'country': 'Japan', 'timezone': 'Asia/Tokyo'},
      }, latencyMs: 140, endpoint: 'https://ip.guide/203.0.113.10');

      final ipApi = IpCheckService.parseIpApiCom({
        'status': 'success',
        'country': 'Japan',
        'countryCode': 'JP',
        'regionName': 'Tokyo',
        'city': 'Tokyo',
        'isp': 'Example Cloud',
        'org': 'Example Cloud',
        'as': 'AS64500 Example Cloud',
        'mobile': false,
        'proxy': false,
        'hosting': true,
        'query': '203.0.113.10',
      }, latencyMs: 130, endpoint: 'http://ip-api.com/json/203.0.113.10');

      final report = IpCheckService.aggregateReport(
        viaProxy: true,
        isCustomIp: false,
        proxyPort: 10808,
        ipv4: '203.0.113.10',
        cfTrace: const {'colo': 'NRT', 'loc': 'JP', 'warp': 'off'},
        sources: [ipPure, proxyCheck, ipQuery, ipWho, ipGuide, ipApi],
        reachability: const [],
      );

      expect(report.successSourceCount, 6);
      expect(report.ipType, IpKind.datacenter);
      expect(report.isNativeIp, isFalse);
      expect(report.isHosting, isTrue);
      expect(report.cidr, '203.0.113.0/24');
      expect(report.flagEmoji, '🇯🇵');
      // Avg(65, 33, 0) = 32.67 + 10 (broadcast) = 43
      expect(report.compositeRiskScore, 43);
      expect(report.riskLevel, IpRiskLevel.medium);
    });

    test('falls back to ip.guide ASN country for native/broadcast check', () {
      final ipGuide = IpCheckService.parseIpGuide({
        'ip': '198.51.100.1',
        'network': {
          'cidr': '198.51.100.0/24',
          'autonomous_system': {
            'asn': 64501,
            'name': 'HOME-ISP',
            'organization': 'Home Broadband',
            'country': 'JP',
          },
        },
        'location': {'city': 'Osaka', 'country': 'Japan', 'timezone': 'Asia/Tokyo'},
      }, latencyMs: 80, endpoint: 'https://ip.guide/198.51.100.1');

      final ipWho = IpCheckService.parseIpWhoIs({
        'ip': '198.51.100.1',
        'success': true,
        'country': 'Japan',
        'country_code': 'JP',
        'connection': {'asn': 64501, 'type': 'isp'},
      }, latencyMs: 80, endpoint: 'https://ipwho.is/198.51.100.1');

      final report = IpCheckService.aggregateReport(
        viaProxy: false,
        isCustomIp: true,
        ipv4: '198.51.100.1',
        sources: [ipGuide, ipWho],
        reachability: const [],
      );
      expect(report.isNativeIp, isTrue);
      expect(report.ipType, IpKind.residential);
      expect(report.riskLevel, IpRiskLevel.low);
    });
  });
}
