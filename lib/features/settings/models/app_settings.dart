import 'dart:io';

enum ServiceMode {
  systemProxy,
  vpn,
  proxyOnly;

  static ServiceMode defaultForPlatform() {
    if (Platform.isAndroid) return ServiceMode.vpn;
    return ServiceMode.systemProxy;
  }

  static ServiceMode fromString(String? value) {
    return ServiceMode.values.firstWhere(
      (e) => e.name == value,
      orElse: defaultForPlatform,
    );
  }
}

enum RoutingMode {
  rule,
  global,
  direct;

  static RoutingMode fromString(String? value) {
    return RoutingMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => RoutingMode.rule,
    );
  }
}

enum AppThemeMode {
  system,
  light,
  dark;

  static AppThemeMode fromString(String? value) {
    return AppThemeMode.values.firstWhere(
      (e) => e.name == value,
      orElse: () => AppThemeMode.dark,
    );
  }
}

enum AppLocale {
  zh,
  en;

  static AppLocale fromString(String? value) {
    return AppLocale.values.firstWhere(
      (e) => e.name == value,
      orElse: () => AppLocale.zh,
    );
  }
}

class AppSettings {
  const AppSettings({
    required this.serviceMode,
    this.routingMode = RoutingMode.rule,
    this.themeMode = AppThemeMode.dark,
    this.locale = AppLocale.zh,
    this.mixedPort = 10808,
    this.clashApiPort = 9090,
    this.bypassLan = true,
    this.enableIpv6 = false,
    this.strictRoute = true,
    this.mtu = 8500,
    this.remoteDns = '1.1.1.1',
    this.directDns = '223.5.5.5',
    this.logLevel = 'info',
    this.customDirectDomains = const [],
    this.customBlockDomains = const [],
    this.autoConnect = false,
  });

  factory AppSettings.defaults() => AppSettings(
        serviceMode: ServiceMode.defaultForPlatform(),
      );

  final ServiceMode serviceMode;
  final RoutingMode routingMode;
  final AppThemeMode themeMode;
  final AppLocale locale;
  final int mixedPort;
  final int clashApiPort;
  final bool bypassLan;
  final bool enableIpv6;
  final bool strictRoute;
  final int mtu;
  final String remoteDns;
  final String directDns;
  final String logLevel;
  final List<String> customDirectDomains;
  final List<String> customBlockDomains;
  final bool autoConnect;

  AppSettings copyWith({
    ServiceMode? serviceMode,
    RoutingMode? routingMode,
    AppThemeMode? themeMode,
    AppLocale? locale,
    int? mixedPort,
    int? clashApiPort,
    bool? bypassLan,
    bool? enableIpv6,
    bool? strictRoute,
    int? mtu,
    String? remoteDns,
    String? directDns,
    String? logLevel,
    List<String>? customDirectDomains,
    List<String>? customBlockDomains,
    bool? autoConnect,
  }) {
    return AppSettings(
      serviceMode: serviceMode ?? this.serviceMode,
      routingMode: routingMode ?? this.routingMode,
      themeMode: themeMode ?? this.themeMode,
      locale: locale ?? this.locale,
      mixedPort: mixedPort ?? this.mixedPort,
      clashApiPort: clashApiPort ?? this.clashApiPort,
      bypassLan: bypassLan ?? this.bypassLan,
      enableIpv6: enableIpv6 ?? this.enableIpv6,
      strictRoute: strictRoute ?? this.strictRoute,
      mtu: mtu ?? this.mtu,
      remoteDns: remoteDns ?? this.remoteDns,
      directDns: directDns ?? this.directDns,
      logLevel: logLevel ?? this.logLevel,
      customDirectDomains: customDirectDomains ?? this.customDirectDomains,
      customBlockDomains: customBlockDomains ?? this.customBlockDomains,
      autoConnect: autoConnect ?? this.autoConnect,
    );
  }

  Map<String, dynamic> toJson() => {
        'serviceMode': serviceMode.name,
        'routingMode': routingMode.name,
        'themeMode': themeMode.name,
        'locale': locale.name,
        'mixedPort': mixedPort,
        'clashApiPort': clashApiPort,
        'bypassLan': bypassLan,
        'enableIpv6': enableIpv6,
        'strictRoute': strictRoute,
        'mtu': mtu,
        'remoteDns': remoteDns,
        'directDns': directDns,
        'logLevel': logLevel,
        'customDirectDomains': customDirectDomains,
        'customBlockDomains': customBlockDomains,
        'autoConnect': autoConnect,
      };

  factory AppSettings.fromJson(Map<String, dynamic> json) => AppSettings(
        serviceMode: ServiceMode.fromString(json['serviceMode'] as String?),
        routingMode: RoutingMode.fromString(json['routingMode'] as String?),
        themeMode: AppThemeMode.fromString(json['themeMode'] as String?),
        locale: AppLocale.fromString(json['locale'] as String?),
        mixedPort: (json['mixedPort'] as num?)?.toInt() ?? 10808,
        clashApiPort: (json['clashApiPort'] as num?)?.toInt() ?? 9090,
        bypassLan: json['bypassLan'] as bool? ?? true,
        enableIpv6: json['enableIpv6'] as bool? ?? false,
        strictRoute: json['strictRoute'] as bool? ?? true,
        mtu: (json['mtu'] as num?)?.toInt() ?? 8500,
        remoteDns: json['remoteDns'] as String? ?? '1.1.1.1',
        directDns: json['directDns'] as String? ?? '223.5.5.5',
        logLevel: json['logLevel'] as String? ?? 'info',
        customDirectDomains: (json['customDirectDomains'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
        customBlockDomains: (json['customBlockDomains'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
        autoConnect: json['autoConnect'] as bool? ?? false,
      );
}
