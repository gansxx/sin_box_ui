import '../../features/settings/models/app_settings.dart';

class AppStrings {
  AppStrings._(this.isZh);

  final bool isZh;

  static AppStrings of(AppLocale locale) =>
      AppStrings._(locale == AppLocale.zh);

  // Navigation
  String get navHome => isZh ? '首页' : 'Home';
  String get navProfiles => isZh ? '订阅组' : 'Groups';
  String get navProxies => isZh ? '节点' : 'Proxies';
  String get navRouting => isZh ? '路由' : 'Routing';
  String get navIpCheck => isZh ? 'IP检测' : 'IP Check';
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
  String get noProfileSelected => isZh ? '尚未选择订阅组' : 'No active group';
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
  String get svcVpn => isZh ? 'TUN 模式' : 'TUN Mode';
  String get svcProxyOnly => isZh ? '仅代理' : 'Proxy Only';
  String get tunStack => isZh ? 'TUN 协议栈' : 'TUN Stack';
  String get tunStrictRoute => isZh ? '严格路由 (strict_route)' : 'Strict Route';
  String get tunAutoRoute => isZh ? '自动路由 (auto_route)' : 'Auto Route';
  String get adminPrivilege => isZh ? '管理员权限' : 'Administrator';
  String get adminGranted => isZh ? '已提权，可直接启用 TUN' : 'Elevated — TUN ready';
  String get adminRequired =>
      isZh ? '启用 TUN 时将自动弹出 UAC 提权' : 'UAC prompt required when starting TUN';
  String get relaunchAsAdmin => isZh ? '以管理员重启' : 'Relaunch as Admin';

  // Telemetry
  String get upload => isZh ? '上传' : 'Upload';
  String get download => isZh ? '下载' : 'Download';
  String get totalTraffic => isZh ? '本次流量' : 'Session Total';
  String get latency => isZh ? '延迟' : 'Latency';
  String get exitIp => isZh ? '出口 IP' : 'Exit IP';
  String get test => isZh ? '测速' : 'Test';
  String get verifyIp => isZh ? '检测 IP' : 'Check IP';
  String get viewDetails => isZh ? '详细检测' : 'Details';
  String get notTested => isZh ? '未测试' : '--';

  // Subscription Groups (Profiles)
  String get profilesTitle => isZh ? '订阅组管理' : 'Subscription Groups';
  String get importFromClipboard => isZh ? '剪贴板导入' : 'Clipboard';
  String get addProfile => isZh ? '新建订阅组' : 'New Group';
  String get addNodeToGroup => isZh ? '添加节点' : 'Add Node';
  String get profileName => isZh ? '订阅组名称（可选）' : 'Group Name (optional)';
  String get profileInputHint => isZh
      ? '粘贴 vless:// / vmess:// / trojan:// / ss:// / hy2:// / tuic:// 链接、订阅 URL 或 sing-box JSON'
      : 'Paste proxy URI(s), subscription URL, or sing-box JSON';
  String get save => isZh ? '保存' : 'Save';
  String get cancel => isZh ? '取消' : 'Cancel';
  String get delete => isZh ? '删除' : 'Delete';
  String get edit => isZh ? '编辑' : 'Edit';
  String get refresh => isZh ? '更新订阅' : 'Update';
  String get shareQr => isZh ? '二维码' : 'QR Code';
  String get viewConfig => isZh ? '查看 JSON' : 'View JSON';
  String get copied => isZh ? '已复制' : 'Copied';
  String get nodesCount => isZh ? '个节点' : 'nodes';
  String get emptyProfiles =>
      isZh ? '暂无订阅组，点击右上角导入' : 'No subscription groups yet. Tap + to import.';
  String get autoFailoverTitle =>
      isZh ? '自动故障转移 (urltest)' : 'Auto-Failover (urltest)';
  String get autoFailoverSubtitle => isZh
      ? '手动开启：组内节点不可用时自动切换至其他健康节点'
      : 'Opt-in: auto-route to a healthy node when current node fails';
  String get failoverSettings => isZh ? '故障转移参数' : 'Failover Settings';
  String get failoverInterval => isZh ? '检测间隔 (秒)' : 'Check Interval (s)';
  String get failoverTolerance => isZh ? '切换容差 (ms)' : 'Tolerance (ms)';
  String get failoverUrl => isZh ? '测活 URL' : 'Probe URL';
  String get interruptConnections =>
      isZh ? '切换时中断旧连接' : 'Interrupt existing connections on switch';
  String get autoModeActive => isZh ? '自动故障转移运行中' : 'Auto-Failover Active';
  String get autoCurrentNode => isZh ? '当前自动选中' : 'Auto-selected';
  String get switchBackAuto => isZh ? '恢复自动' : 'Back to Auto';
  String get expandNodes => isZh ? '展开节点并手动切换' : 'Show & Switch Nodes';
  String get collapseNodes => isZh ? '收起节点列表' : 'Hide Nodes';
  String get manualOverrideHint =>
      isZh ? '当前已手动锁定节点' : 'Manually pinned node';
  String get connectivityChecking =>
      isZh ? '正在自动检测连通性与延迟...' : 'Checking connectivity & latency...';
  String get connectivityOk => isZh ? '已连通' : 'Reachable';
  String get connectivityFail =>
      isZh ? '连通性异常（点击查看诊断）' : 'Unreachable (tap to diagnose)';
  String get switchNodeSuccess => isZh ? '已切换节点并触发测速' : 'Switched node & testing';
  String get activateGroup => isZh ? '启用此订阅组' : 'Activate Group';

  // Proxies
  String get proxiesTitle => isZh ? '节点列表' : 'Proxies';
  String get testAll => isZh ? '全部测速' : 'Test All';
  String get sortByLatency => isZh ? '按延迟排序' : 'Sort by Delay';
  String get activeNode => isZh ? '当前节点' : 'Active';
  String get timeout => isZh ? '超时' : 'Timeout';

  // Route & DNS Rules (sing-box 1.14)
  String get routingTitle => isZh ? '路由与 DNS 规则' : 'Route & DNS';
  String get tabRouteRules => isZh ? 'Route 路由' : 'Route';
  String get tabDnsRules => isZh ? 'DNS 解析' : 'DNS';
  String get tabRuleSets => isZh ? 'Rule-Sets 规则集' : 'Rule-Sets';
  String get addRule => isZh ? '新增规则' : 'Add Rule';
  String get editRule => isZh ? '编辑规则' : 'Edit Rule';
  String get addDnsServer => isZh ? '新增 DNS 服务器' : 'Add DNS Server';
  String get editDnsServer => isZh ? '编辑 DNS 服务器' : 'Edit DNS Server';
  String get addDnsRule => isZh ? '新增 DNS 规则' : 'Add DNS Rule';
  String get editDnsRule => isZh ? '编辑 DNS 规则' : 'Edit DNS Rule';
  String get addRuleSet => isZh ? '新增规则集' : 'Add Rule-Set';
  String get editRuleSet => isZh ? '编辑规则集' : 'Edit Rule-Set';
  String get dnsServers => isZh ? 'DNS 服务器' : 'DNS Servers';
  String get dnsRulesLabel => isZh ? 'DNS 分流规则' : 'DNS Rules';
  String get dnsFinal => isZh ? '默认 DNS (final)' : 'Default DNS (final)';
  String get dnsStrategyLabel => isZh ? '解析策略 (strategy)' : 'Strategy';
  String get dnsDisableCache => isZh ? '禁用缓存' : 'Disable Cache';
  String get dnsReverseMapping => isZh ? '反向映射' : 'Reverse Mapping';
  String get routeFinal => isZh ? '默认路由出口 (final)' : 'Default Route (final)';
  String get defaultDomainResolver =>
      isZh ? '默认域名解析器' : 'Default Domain Resolver';
  String get autoDetectInterface =>
      isZh ? '自动探测出口网卡' : 'Auto-Detect Interface';
  String get invertMatch => isZh ? '反转匹配 (invert)' : 'Invert Match';
  String get presets => isZh ? '预设模板' : 'Presets';
  String get launchDebugger =>
      isZh ? '启动网络诊断 (debug.exe)' : 'Launch Debugger (debug.exe)';
  String get ruleName => isZh ? '规则名称' : 'Rule Name';
  String get matchType => isZh ? '匹配类型' : 'Match Type';
  String get matchValues =>
      isZh ? '匹配值（每行一个或逗号分隔）' : 'Values (one per line or comma-separated)';
  String get ruleAction => isZh ? '动作 / 出口' : 'Action / Outbound';
  String get targetGroup => isZh ? '目标订阅组' : 'Target Group';
  String get ruleSetUrl => isZh ? '远程规则集 URL (.srs)' : 'Remote Rule-Set URL (.srs)';
  String get ruleRemark => isZh ? '备注（可选）' : 'Remark (optional)';
  String get applyReload => isZh ? '应用并重载' : 'Apply & Reload';
  String get ruleAppliedBanner => isZh
      ? '当前已连接，修改规则或故障转移设置后点击右侧按钮生效'
      : 'Connected — click Apply & Reload to activate rule changes';
  String get emptyRules =>
      isZh ? '暂无自定义规则，可点击右上角新增或从预设导入' : 'No custom rules. Add one or pick a preset.';
  String get reorderHint => isZh
      ? '按顺序自上而下匹配，命中即停止。拖动左侧手柄调整优先级。'
      : 'Rules evaluate top-to-bottom (first match wins). Drag handles to reorder.';

  // IP Check
  String get ipCheckTitle => isZh ? 'IP 质量与连通性检测' : 'IP Check & Intelligence';
  String get ipModeProxy => isZh ? '通过代理' : 'Via Proxy';
  String get ipModeDirect => isZh ? '本机直连' : 'Direct';
  String get ipModeCustom => isZh ? '指定 IP' : 'Custom IP';
  String get startCheck => isZh ? '开始检测' : 'Run Check';
  String get checking => isZh ? '正在多源检测...' : 'Checking sources...';
  String get customIpHint => isZh ? '输入 IPv4 或 IPv6 地址' : 'Enter IPv4 or IPv6 address';
  String get riskScore => isZh ? '综合风险分' : 'Composite Risk';
  String get nativeIp => isZh ? '原生 IP' : 'Native IP';
  String get broadcastIp => isZh ? '广播 IP' : 'Broadcast IP';
  String get reachabilityTitle => isZh ? '常用服务连通性' : 'Service Reachability';
  String get dataSourcesTitle => isZh ? '多源检测明细' : 'Data Source Comparison';
  String get directVsProxy => isZh ? '直连 vs 代理对比' : 'Direct vs Proxy';
  String get ipCheckIdle => isZh
      ? '将并发查询 IPPure、proxycheck.io、ipquery.io、ipwho.is、ip.guide、ip-api.com 与 Cloudflare Trace'
      : 'Queries IPPure, proxycheck.io, ipquery.io, ipwho.is, ip.guide, ip-api.com & Cloudflare Trace in parallel';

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
  String get saveLogsToFile => isZh ? '保存日志到文件' : 'Save Logs to File';
  String get saveLogsToFileSubtitle => isZh
      ? '自动写入本地日志文件（单文件上限 5MB 自动轮转）'
      : 'Persist core logs to file (auto-rotates at 5 MB)';
  String get maxLogEntries => isZh ? '内存日志条数上限' : 'In-Memory Log Limit';
  String get exportLogs => isZh ? '保存日志' : 'Save Logs';
  String get logsSavedTo => isZh ? '日志已保存至' : 'Logs saved to';
  String get copyPath => isZh ? '复制路径' : 'Copy Path';
  String get refreshLogs => isZh ? '刷新日志' : 'Refresh Logs';
  String get logsRefreshed => isZh ? '日志已刷新' : 'Logs refreshed';
  String get noLogsToSave => isZh ? '暂无日志可保存' : 'No logs to save';
  String get autoSaveChip => isZh ? '自动保存' : 'Auto-Save';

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
  String get openRelease => isZh ? '浏览器打开 Release' : 'Open Release Page';
  String get launchStandaloneUpdater =>
      isZh ? '启动独立更新器' : 'Launch Auto Updater';
  String get checkReleaseBtn =>
      isZh ? '检查 GitHub Release' : 'Check Release';
  String get autoDownloadInstall =>
      isZh ? '自动下载并安装' : 'Auto Download & Install';
  String get updateNow => isZh ? '立即更新' : 'Update Now';

  // v2rayN-style tree subscription & node editor
  String get editGroup => isZh ? '编辑分组' : 'Edit Group';
  String get editNode => isZh ? '编辑节点' : 'Edit Node';
  String get addManualNode => isZh ? '手动新建' : 'New Node';
  String get duplicateNode => isZh ? '复制节点' : 'Duplicate';
  String get moveToGroup => isZh ? '移动到组' : 'Move to Group';
  String get expandAll => isZh ? '展开全部' : 'Expand All';
  String get collapseAll => isZh ? '收起全部' : 'Collapse All';
  String get refreshAllSubs => isZh ? '全部更新' : 'Update All';
  String get sortNodesByName => isZh ? '按名称排序' : 'Sort by Name';
  String get nodeUpdated => isZh ? '节点已更新' : 'Node updated';

  // Route strategy groups
  String get routeGroupsTitle => isZh ? '路由策略组' : 'Route Groups';
  String get addRouteGroup => isZh ? '新建策略组' : 'New Group';
  String get editRouteGroup => isZh ? '编辑策略组' : 'Edit Group';
  String get duplicateRouteGroup => isZh ? '复制策略组' : 'Duplicate';
  String get resetBypassCn => isZh ? '重置绕过大陆默认' : 'Reset Bypass CN';
  String get activeRouteGroupLabel => isZh ? '路由组' : 'Route Group';

  // In-app Diagnostics & Connect timeout prompt
  String get runDiagnostics => isZh ? '立即诊断' : 'Run Diagnostics';
  String get diagnosticsTitle => isZh ? '网络与连接诊断' : 'Network Diagnostics';
  String get reRunDiagnostics => isZh ? '重新诊断' : 'Re-run';
  String get openWebDebugger =>
      isZh ? '打开 Web 诊断面板 (debug.exe)' : 'Open Web Dashboard (debug.exe)';
  String get copyReportJson => isZh ? '复制报告 JSON' : 'Copy Report JSON';
  String get connectingTestingLatency =>
      isZh ? '正在连接并自动测试节点延迟...' : 'Connecting & testing node latency...';
  String get connectFailedPromptTitle =>
      isZh ? '连接失败 — 是否进行诊断？' : 'Connection Failed — Run Diagnostics?';
  String get notNow => isZh ? '暂不需要' : 'Not Now';
  String get viewLogs => isZh ? '查看日志' : 'View Logs';
}
