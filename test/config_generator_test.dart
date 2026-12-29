import 'package:flutter_test/flutter_test.dart';
import 'package:sin_box_ui/features/config/services/singbox_config_generator.dart';
import 'package:sin_box_ui/features/profile/models/proxy_node.dart';
import 'package:sin_box_ui/features/profile/services/uri_parser.dart';
import 'package:sin_box_ui/features/settings/models/app_settings.dart';

void main() {
  ProxyProfile buildDummyProfile() {
    final node = ProxyUriParser.parseSingle(
      'vless://00000000-0000-0000-0000-000000000000@example.com:443'
      '?security=reality&sni=www.example.org&fp=chrome&pbk=DUMMY&sid=1234&flow=xtls-rprx-vision#NodeA',
    );
    return ProxyProfile(
      id: 'p1',
      name: 'Dummy',
      nodes: [node],
      selectedNodeId: node.id,
      updatedAt: DateTime(2026, 1, 1),
    );
  }

  test('generates modern sing-box 1.14 config for Windows system proxy', () {
    final config = SingBoxConfigGenerator.generate(
      profile: buildDummyProfile(),
      settings: const AppSettings(serviceMode: ServiceMode.systemProxy),
      isAndroid: false,
    );

    final outbounds = (config['outbounds'] as List).cast<Map<String, dynamic>>();
    expect(outbounds.any((o) => o['type'] == 'block'), isFalse);
    expect(outbounds.any((o) => o['type'] == 'dns'), isFalse);

    final dnsServers = ((config['dns'] as Map)['servers'] as List)
        .cast<Map<String, dynamic>>();
    for (final s in dnsServers) {
      expect(s.containsKey('address'), isFalse);
      expect(s.containsKey('type'), isTrue);
    }

    final route = config['route'] as Map<String, dynamic>;
    expect(route['default_domain_resolver'], 'dns_direct');
    expect(route['auto_detect_interface'], isTrue);

    final inbounds = (config['inbounds'] as List).cast<Map<String, dynamic>>();
    expect(inbounds.length, 1);
    expect(inbounds.first['type'], 'mixed');
  });

  test('adds TUN inbound on Windows VPN mode only, omits auto_detect_interface on Android', () {
    final winTun = SingBoxConfigGenerator.generate(
      profile: buildDummyProfile(),
      settings: const AppSettings(serviceMode: ServiceMode.vpn),
      isAndroid: false,
    );
    final winInbounds = (winTun['inbounds'] as List).cast<Map<String, dynamic>>();
    expect(winInbounds.any((i) => i['type'] == 'tun'), isTrue);

    final androidVpn = SingBoxConfigGenerator.generate(
      profile: buildDummyProfile(),
      settings: const AppSettings(serviceMode: ServiceMode.vpn),
      isAndroid: true,
    );
    final androidInbounds = (androidVpn['inbounds'] as List).cast<Map<String, dynamic>>();
    expect(androidInbounds.any((i) => i['type'] == 'tun'), isFalse);
    final androidRoute = androidVpn['route'] as Map<String, dynamic>;
    expect(androidRoute.containsKey('auto_detect_interface'), isFalse);
  });
}
