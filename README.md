# SingBox UI

参照 **Hiddify** 设计的跨平台 `sing-box` Flutter 客户端（当前聚焦 **Windows** 与 **Android**）。

A Hiddify-inspired cross-platform `sing-box` client built with **Flutter** for **Windows** and **Android**.

## 特性 / Features

- **现代 UI（Hiddify 风格）**：Material 3 深浅色主题、中英文切换、桌面端 `NavigationRail` / 移动端 `NavigationBar` 自适应布局、带呼吸灯动效的一键连接按钮与实时速率/流量/延迟/出口 IP 仪表盘。
- **多协议链接与订阅解析**：支持 `VLESS`（含 `XTLS-Reality` / `uTLS` / `xtls-rprx-vision`）、`VMess`、`Trojan`、`Shadowsocks (SIP002 & Legacy)`、`Hysteria2`、`TUIC`、Base64 订阅链接以及原生 `sing-box` JSON。
- **原生 `sing-box 1.14.x` 内核配置生成**：采用新版类型化 DNS (`type: udp` / `type: https`)、`route.default_domain_resolver` 和规则动作 (`sniff` / `hijack-dns` / `reject`)，无已废弃字段。
- **Windows 双模式**：
  - **系统代理**：自动备份并写入 Windows 注册表，调用 `wininet.dll` `InternetSetOptionW` 即时生效，断开/退出时自动恢复。
  - **TUN / VPN 模式**（需管理员权限）与 **仅代理模式**（`127.0.0.1:10808` mixed）。
- **Android 原生 VPN 隧道**：
  - 内置 `SingBoxVpnService`（`FOREGROUND_SERVICE_SPECIAL_USE` 前台服务 + `addDisallowedApplication` 防回环），拉起 `libsingbox.so` 并通过 `hev-socks5-tunnel.aar` (`2.21.0`) 将 TUN 流量与 DNS 转发至本地 `sing-box`。
- **Clash API 诊断**：节点延迟测速、节点热切换、路由模式热切换（规则/全局/直连）、实时日志筛选与导出、活跃连接监控、配置 JSON 预览。
- **订阅组与可选自动故障转移 (`urltest`)**：每个配置均作为独立订阅组管理，支持向组内追加/删除节点。内置 **默认关闭、需手动开启** 的自动故障转移开关（基于 `sing-box` 原生 `urltest`），开启后可自定义测活 URL、检测间隔、切换容差及是否中断旧连接，节点不可用时自动切换至组内其他健康节点。
- **可视化路由规则 (`Route Rules`)**：支持按顺序拖拽排序、启停开关、预设模板（绕过局域网、拦截 QUIC、常用国内域名直连、AI/开发服务代理、常见广告拦截、远程 `.srs` 规则集），支持 `domain_suffix` / `domain` / `domain_keyword` / `ip_cidr` / `port` / `protocol` / `process_name` / `ip_is_private` / `rule_set` 与 `proxy` / `direct` / `reject` / 指定订阅组出口。
- **多源 IP 质量与连通性检测**：免 API Key 并发查询 `Cloudflare Trace`、`IPPure`、`proxycheck.io v2`、`ipquery.io`、`ipwho.is`、`ip.guide`、`ip-api.com` 与 6 大常用服务探针，输出直连 vs 代理对比、住宅/机房与原生/广播判定及 0–100 综合风险分。详见调研报告 [docs/ip_check_research.md](docs/ip_check_research.md)。
- **GitHub 自更新（源码 Git + 双端 Releases）**：
  - 源码/Git 仓库运行时自动检查 `origin/<branch>` 提交差异并展示待更新 commits；若存在未提交修改会阻止覆盖，支持安全的 `git pull --ff-only` 后重启。
  - 打包发行版启动时自动检查 GitHub Releases API（12 小时冷却，`gansxx/sin_box_ui`），严格校验 `https://` 可信 GitHub 域名（每一跳重定向）与 SHA-256 摘要：**Windows** 下载 zip 后校验、解压、独立进程替换并重启；**Android** 通过原生 `FileProvider` 下载并调用系统安装器（与 CI 共用统一签名 keystore 支持无缝覆盖安装）。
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
# 输出位于 build/windows/x64/runner/Release/ (已自动打包 sing-box.exe)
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
