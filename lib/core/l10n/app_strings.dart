import '../../features/settings/models/app_settings.dart';

class AppStrings {
  AppStrings._(this.isZh);

  final bool isZh;

  static AppStrings of(AppLocale locale) =>
      AppStrings._(locale == AppLocale.zh);

  // Navigation
  String get navHome => isZh ? '首页' : 'Home';
  String get navProfiles => isZh ? '配置' : 'Profiles';
  String get navProxies => isZh ? '节点' : 'Proxies';
  String get navLogs => isZh ? '日志' : 'Logs';
  String get navSettings => isZh ? '设置' : 'Settings';

  // Connection states
  String get statusDisconnected => isZh ? '未连接' : 'Disconnected';
  String get statusConnecting => isZh ? '正在连接...' : 'Connecting...';
  String get statusConnected => isZh ? '已连接' : 'Connected';
  String get statusDisconnecting => isZh ? '正在断开...' : 'Disconnecting...';
  String get statusError => isZh ? '连接失败' : 'Error';

  String get tapToConnect => isZh ? '点击连接' : 'Tap to connect';
  String get tapToDisconnect => isZh ? '点击断开' : 'Tap to disconnect';
  String get noProfileSelected => isZh ? '尚未选择配置' : 'No active profile';
  String get addProfileHint =>
      isZh ? '导入节点链接或订阅地址开始使用' : 'Import a node link or subscription URL';
  String get importNow => isZh ? '立即导入' : 'Import';
  String get switchProfile => isZh ? '切换' : 'Switch';

  // Routing & Service modes
  String get routingMode => isZh ? '路由模式' : 'Routing';
  String get modeRule => isZh ? '规则' : 'Rule';
  String get modeGlobal => isZh ? '全局' : 'Global';
  String get modeDirect => isZh ? '直连' : 'Direct';

  String get serviceMode => isZh ? '服务模式' : 'Service Mode';
  String get svcSystemProxy => isZh ? '系统代理' : 'System Proxy';
  String get svcVpn => isZh ? 'VPN / TUN' : 'VPN / TUN';
  String get svcProxyOnly => isZh ? '仅代理' : 'Proxy Only';

  // Telemetry
  String get upload => isZh ? '上传' : 'Upload';
  String get download => isZh ? '下载' : 'Download';
  String get totalTraffic => isZh ? '本次流量' : 'Session Total';
  String get latency => isZh ? '延迟' : 'Latency';
  String get exitIp => isZh ? '出口 IP' : 'Exit IP';
  String get test => isZh ? '测速' : 'Test';
  String get verifyIp => isZh ? '检测 IP' : 'Check IP';
  String get notTested => isZh ? '未测试' : '--';

  // Profiles
  String get profilesTitle => isZh ? '配置与订阅' : 'Profiles';
  String get importFromClipboard => isZh ? '剪贴板导入' : 'Clipboard';
  String get addProfile => isZh ? '添加配置' : 'Add Profile';
  String get profileName => isZh ? '配置名称（可选）' : 'Profile Name (optional)';
  String get profileInputHint => isZh
      ? '粘贴 vless:// / vmess:// / trojan:// / ss:// / hy2:// / tuic:// 链接、订阅 URL 或 sing-box JSON'
      : 'Paste proxy URI(s), subscription URL, or sing-box JSON';
  String get save => isZh ? '保存' : 'Save';
  String get cancel => isZh ? '取消' : 'Cancel';
  String get delete => isZh ? '删除' : 'Delete';
  String get refresh => isZh ? '更新订阅' : 'Update';
  String get shareQr => isZh ? '二维码' : 'QR Code';
  String get viewConfig => isZh ? '查看 JSON' : 'View JSON';
  String get copied => isZh ? '已复制' : 'Copied';
  String get nodesCount => isZh ? '个节点' : 'nodes';
  String get emptyProfiles => isZh ? '暂无配置，点击右上角导入' : 'No profiles yet. Tap + to import.';

  // Proxies
  String get proxiesTitle => isZh ? '节点列表' : 'Proxies';
  String get testAll => isZh ? '全部测速' : 'Test All';
  String get sortByLatency => isZh ? '按延迟排序' : 'Sort by Delay';
  String get activeNode => isZh ? '当前节点' : 'Active';
  String get timeout => isZh ? '超时' : 'Timeout';

  // Logs
  String get logsTitle => isZh ? '日志与诊断' : 'Logs & Diagnostics';
  String get tabLogs => isZh ? '实时日志' : 'Live Logs';
  String get tabConnections => isZh ? '活跃连接' : 'Connections';
  String get tabConfig => isZh ? '配置 JSON' : 'Config JSON';
  String get clear => isZh ? '清空' : 'Clear';
  String get copy => isZh ? '复制' : 'Copy';
  String get pause => isZh ? '暂停' : 'Pause';
  String get resume => isZh ? '继续' : 'Resume';
  String get searchHint => isZh ? '搜索...' : 'Search...';
  String get noConnections => isZh ? '暂无活跃连接' : 'No active connections';

  // Settings
  String get settingsTitle => isZh ? '设置' : 'Settings';
  String get sectionGeneral => isZh ? '通用' : 'General';
  String get sectionNetwork => isZh ? '网络与内核' : 'Network & Core';
  String get sectionUpdate => isZh ? '应用更新 (GitHub)' : 'Self-Update (GitHub)';
  String get sectionAbout => isZh ? '关于' : 'About';

  String get theme => isZh ? '主题' : 'Theme';
  String get themeSystem => isZh ? '跟随系统' : 'System';
  String get themeLight => isZh ? '浅色' : 'Light';
  String get themeDark => isZh ? '深色' : 'Dark';
  String get language => isZh ? '语言' : 'Language';
  String get mixedPort => isZh ? '混合代理端口' : 'Mixed Port';
  String get clashApiPort => isZh ? 'Clash API 端口' : 'Clash API Port';
  String get bypassLan => isZh ? '绕过局域网' : 'Bypass LAN';
  String get enableIpv6 => isZh ? '启用 IPv6' : 'Enable IPv6';
  String get remoteDns => isZh ? '远程 DNS' : 'Remote DNS';
  String get directDns => isZh ? '直连 DNS' : 'Direct DNS';
  String get mtu => isZh ? 'TUN MTU' : 'TUN MTU';
  String get logLevel => isZh ? '日志级别' : 'Log Level';
  String get autoConnect => isZh ? '启动时自动连接' : 'Auto Connect on Launch';
  String get checkUpdate => isZh ? '检查更新' : 'Check for Updates';
  String get updateAndRestart => isZh ? '更新并重启' : 'Update & Restart';
  String get upToDate => isZh ? '已是最新版本' : 'Up to date';
  String get updateAvailable => isZh ? '发现新版本' : 'Update available';
  String get dirtyWorktreeWarning => isZh
      ? '检测到本地有未提交的更改，为避免覆盖您的代码，已阻止自动 pull。请先提交或暂存更改。'
      : 'Uncommitted local changes detected. Fast-forward pull is blocked to protect your work.';
  String get openRelease => isZh ? '复制下载链接' : 'Copy Download URL';
}
