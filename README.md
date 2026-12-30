# SingBox UI

参照 **Hiddify** 设计的跨平台 `sing-box` Flutter 客户端（当前聚焦 **Windows** 与 **Android**）。

A Hiddify-inspired cross-platform `sing-box` client built with **Flutter** for **Windows** and **Android**.

## 特性 / Features

- **现代 UI（Hiddify 风格）**：Material 3 深浅色主题、中英文切换、桌面端 `NavigationRail` / 移动端 `NavigationBar` 自适应布局、带呼吸灯动效的一键连接按钮与实时速率/流量/延迟/出口 IP 仪表盘。
- **多协议链接与订阅解析**：支持 `VLESS`（含 `XTLS-Reality` / `uTLS` / `xtls-rprx-vision`）、`VMess`、`Trojan`、`Shadowsocks (SIP002 & Legacy)`、`Hysteria2`、`TUIC`、Base64 订阅链接以及原生 `sing-box` JSON。
- **原生 `sing-box 1.14.x` 内核配置生成**：采用新版类型化 DNS (`type: udp` / `type: https`)、`route.default_domain_resolver` 和规则动作 (`sniff` / `hijack-dns` / `reject`)，无已废弃字段。
- **Windows 三模式（系统代理 / TUN / 仅代理）**：
  - **系统代理**：自动备份并写入 Windows 注册表，调用 `wininet.dll` `InternetSetOptionW` 即时生效，断开/退出时自动恢复。
  - **TUN 模式（Wintun）**：随包自动分发 `wintun.dll`（`scripts/fetch_cores.ps1` / CI 自动拉取），支持 `mixed` / `system` / `gvisor` 协议栈、`strict_route`、`auto_route`、`endpoint_independent_nat` 与自定义 MTU；非管理员身份启动 TUN 时自动通过 UAC 提权拉起独立监管进程，设置页也提供一键「以管理员重启」。
  - **仅代理模式**：本地监听 `127.0.0.1:10808` (mixed)。
- **Android 原生 TUN / VPN 隧道**：
  - 内置 `SingBoxVpnService`（`FOREGROUND_SERVICE_SPECIAL_USE` 前台服务 + `addDisallowedApplication` 防回环），拉起 `libsingbox.so` 并通过 `hev-socks5-tunnel.aar` (`2.21.0`) 将 TUN 流量与 DNS 转发至本地 `sing-box`。
- **Clash API 诊断**：节点延迟测速、节点热切换、路由模式热切换（规则/全局/直连）、实时日志筛选与导出、活跃连接监控、配置 JSON 预览。
- **订阅组与组内手动切换节点 + 自动故障转移 (`urltest`)**：每个配置均作为独立订阅组管理，支持在组内展开列表**直接手动切换节点**、向组内追加/删除节点；连接成功及手动切换节点后**自动并发检测延迟与出口连通性**（`generate_204` 双源回退 + 出口 IP + 组内批量测速）。内置 **默认关闭、需手动开启** 的自动故障转移开关（基于 `sing-box` 原生 `urltest`）。
- **原生 `sing-box 1.14` 分离式 Route / DNS 规则与共享 Rule-Sets**：路由页升级为 3-Tab（`Route 路由` / `DNS 解析` / `Rule-Sets 规则集`），支持 7 种类型化 DNS 服务器（`https`/`udp`/`tcp`/`tls`/`quic`/`h3`/`local`）、独立 `dns.rules`（防止大陆域名误用海外 DNS 返回海外 IP）、完整 `route.rules`（含 `domain_regex`/`source_ip_cidr`/`port_range`/`network`/`process_path`/`clash_mode`/`invert`/`reject(method)`/`resolve`）以及共享 `.srs` 规则集，严格零废弃警告通过 `sing-box.exe check`。
- **独立网络诊断工具 `debug.exe` 与 HTML 手动测试 Dashboard**：原生 C++17 编写（`windows/debugger/`），内置 10 项真实诊断探针（大陆域名误用海外 DNS、海外地址误走 direct/DNS 污染、多虚拟网卡与路由抢占、RFC 9000 QUIC UDP:443 握手拦截、SNTP/HTTPS 时钟偏移、ICMP DF PMTUD 黑洞、IPv6 黑洞、注册表系统代理残留劫持与端口冲突、TLS SNI RST DPI、内核/Wintun/Clash API 健康检查）。支持 `--cli` / `--json` / `--serve --port 17890 --open`，随 Windows Release 自动打包；工作成果展示与手动测试控制台见 [docs/work_showcase_and_debug_dashboard.html](docs/work_showcase_and_debug_dashboard.html)。
- **多源 IP 质量与连通性检测**：免 API Key 并发查询 `Cloudflare Trace`、`IPPure`、`proxycheck.io v2`、`ipquery.io`、`ipwho.is`、`ip.guide`、`ip-api.com` 与 6 大常用服务探针，输出直连 vs 代理对比、住宅/机房与原生/广播判定及 0–100 综合风险分。详见调研报告 [docs/ip_check_research.md](docs/ip_check_research.md)。
- **GitHub 自更新（独立原生更新器 `sin_box_updater.exe` + 源码 Git + Android 安装器）**：
  - **Windows 独立更新器 (`sin_box_updater.exe`)**：原生 C++ Win32 GUI + WinHTTP + BCrypt SHA-256 独立更新可执行程序（`windows/updater/`），支持自迁移至 `%TEMP%` 实现无锁整目录替换（包括更新自身）、每一跳重定向域名白名单校验、SHA-256 校验、备份与失败回滚、完成后自动重启主程序；也可独立运行进行检查与安装（`--check-only` / `--apply-zip` / `--silent`）。
  - **Android 原生自动下载安装**：通过 `FileProvider` 下载并校验 SHA-256 后直接唤起系统安装器（与 CI 共用统一签名 keystore 支持无缝覆盖安装）。
  - **源码/Git 仓库模式**：自动检查 `origin/<branch>` 提交差异并展示待更新 commits；若存在未提交修改会阻止覆盖，支持安全的 `git pull --ff-only` 后重启，同时保留「检查 GitHub Release」与「启动独立更新器」入口。
  - **首页快捷更新**：检测到新版本后，首页横幅可直接点击「立即更新」执行下载安装，而非仅复制下载链接。
- **专属应用图标**：提供独立生成的 512×512 PNG（Flutter 界面）、多尺寸 Windows `.ico`（16–256px）及 Android Legacy / Adaptive 图标（`scripts/render_app_icon.ps1` / `scripts/build_icons.ps1`）。
- **Analyze PostHog 统计与 Survey 反馈 SDK（零密钥架构）**：
  - 内置无密钥 Flutter SDK（`lib/features/analytics/`），通过独立 Cloudflare Worker S2S 代理 `https://sin-box-ui-analytics.tesssuunmao.workers.dev` 转发 `/api/capture`、`/api/surveys/active`、`/api/surveys/responses`（可在「设置」中随时关闭匿名统计）。
  - 首页右上角与设置页均可打开 PostHog 风格 Survey 反馈弹窗；若远端存在针对 `app_id = sin-box-ui` 的激活问卷，会自动在首页展示可关闭的反馈卡片。
  - 一键创建远端 PostHog 项目并绑定项目级 `phk_...` 密钥到 Worker Secret（密钥永不写入仓库）：
    ```powershell
    $env:POSTHOG_MCP_KEY = "<YOUR_CONTROL_PLANE_MCP_API_KEY>"
    powershell -ExecutionPolicy Bypass -File .\scripts\provision_posthog.ps1
    ```

## 架构 / Architecture

```text
lib/
  core/
    config/app_build_info.dart          # 版本、GitHub 仓库信息
    l10n/app_strings.dart               # 中英文文案
    theme/app_theme.dart                # Hiddify 风格 Material 3 主题
    utils/formatters.dart               # 速率/流量/时长格式化
  features/
    config/services/singbox_config_generator.dart
    core/services/
      clash_api_client.dart             # Clash API 客户端 + 代理出口 IP 验证
      core_engine.dart                  # WindowsCoreEngine / AndroidCoreEngine
      windows_proxy_service.dart        # 注册表系统代理 + wininet.dll 刷新
      windows_tun_helper.dart           # Windows TUN 提权与 Wintun 校验
    home/home_screen.dart
    logs/logs_screen.dart
    profile/
      models/proxy_node.dart
      services/uri_parser.dart
      profiles_screen.dart
    proxies/proxies_screen.dart
    settings/
      models/app_settings.dart
      settings_screen.dart
    state/app_providers.dart            # Riverpod 状态管理
    update/services/self_update_service.dart
windows/updater/
  CMakeLists.txt                        # 独立原生更新器 sin_box_updater.exe 构建配置
  main.cpp                              # Win32 GUI + WinHTTP + BCrypt SHA-256 + 回滚替换
  updater.rc                            # 图标与版本信息资源
android/app/src/main/kotlin/com/gansxx/sin_box_ui/
  MainActivity.kt                       # MethodChannel / EventChannel + VPN 授权
  SingBoxVpnService.kt                  # VpnService + libsingbox.so + hev-socks5-tunnel
  VpnEventBus.kt                        # 线程安全事件总线
scripts/
  fetch_cores.ps1                       # Windows 一键下载核心二进制
  fetch_cores.sh                        # CI/Linux/macOS 一键下载 Android 核心二进制
```

## 快速开始 / Getting Started

仓库本身不提交大型二进制文件（`sing-box.exe`、`libsingbox.so`、`hev-socks5-tunnel.aar` 已加入 `.gitignore`）。

### 1. 下载内核依赖 / Fetch Core Binaries

Windows (PowerShell):
```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\fetch_cores.ps1
```

Linux / macOS (Android binaries):
```bash
bash scripts/fetch_cores.sh
```

### 2. 安装依赖并测试 / Install & Test

```bash
flutter pub get
flutter analyze
flutter test
```

### 3. 构建 / Build

Windows:
```powershell
flutter build windows --release
# 输出位于 build/windows/x64/runner/Release/ (已自动打包 sing-box.exe、wintun.dll 与 sin_box_updater.exe)
```

Android:
```bash
flutter build apk --release
# 或按架构拆分：
flutter build apk --release --split-per-abi
```

## GitHub Actions

- **`.github/workflows/ci.yml`**：每次 push / PR 到 `main` 时自动执行 `flutter analyze`、`flutter test`、Windows x64 构建与 Android APK 构建并上传 artifacts。
- **`.github/workflows/release.yml`**：推送 `v*` 标签或手动触发 `workflow_dispatch` 时，自动构建 Windows 便携压缩包与 Android APKs（universal / arm64-v8a / x86_64）并发布到 GitHub Releases。
