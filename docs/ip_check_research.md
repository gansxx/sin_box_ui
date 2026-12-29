# IP 检测功能调研报告（实现参考与数据源说明）

本文档记录 **SingBox UI** 在设计与实现 **IP 质量与连通性检测** 功能前的开源项目调研、免费数据源实测结果、综合风险分算法以及隐私与限流注意事项。

---

## 1. 调研背景与目标

在代理客户端场景下，仅依赖单一 IP 查询接口（如 `api.ipify.org`）无法准确评估出口 IP 质量。常见痛点包括：

1. **地理定位偏差**：同一 IP 在不同 GeoIP 库中的城市、ISP 甚至国家可能不一致，需要多源交叉校验。
2. **住宅 IP vs 机房/托管 IP 混淆**：云服务器/VPS（如 AWS、Oracle、Alibaba Cloud）常被误标为普通 ISP，影响流媒体、AI 服务与风控敏感站点体验。
3. **原生 IP vs 广播 IP 识别**：广播 IP（ASN 注册国家与 Geo 归属国家不一致，或被 `IPPure` 标记为 `isBroadcast: true`）更容易触发区域限制或风控。
4. **缺少风险评分与匿名度标志**：需要识别 `proxy`、`vpn`、`tor`、`hosting` 与欺诈/风险分（0–100）。
5. **缺少代理对比与真实服务可达性**：用户需要直观看到 **直连 IP vs 代理出口 IP**、双栈 **IPv4 / IPv6** 以及 Google / Cloudflare / GitHub / OpenAI / Claude / YouTube 的真实连通性与延迟。

设计约束：
- **零 API Key 开箱即用**：桌面与移动端普通用户无需注册商用账号即可完成多源检测。
- **单源失败不阻断整体结果**：任意接口限流或超时时，自动降级并展示成功源的共识结果与各源状态。
- **尽量优先 HTTPS**：兼容 Android 默认禁用明文 HTTP 的安全策略（对仅提供 HTTP 免费版的 `ip-api.com` 做容错处理）。

---

## 2. 参考的开源项目与已有实现方式

| 项目 | 形态 | 核心特点与借鉴点 | 局限性 |
| :--- | :--- | :--- | :--- |
| **[jason5ng32/MyIP](https://github.com/jason5ng32/MyIP)** (`ipcheck.ing`) | Web 工具箱 (Vue + Node) | 多源 GeoIP 并排对比、Cloudflare PoP 节点 (`colo`) 展示、出口连通性探针、IPv4/IPv6 双栈检测。本客户端借鉴了其 **多源对比卡片 + 连通性探针 + Cloudflare Trace** 设计。 | 完整 Web 版依赖服务端代理和多个商用 Key。 |
| **[xykt/IPQuality](https://github.com/xykt/IPQuality)** (`IP.Check.Place`) | Linux Shell 脚本 | 业内常用的 VPS IP 体检脚本：涵盖基础信息、住宅/机房类型、风险评分、原生/广播判定、多源交叉验证。本客户端借鉴了其 **分段维度展示（基础/类型/风险/解锁）**。 | 主要面向命令行与 VPS 本机，含部分网页抓取逻辑，不适合直接嵌入移动客户端。 |
| **[ecoreal/ipure](https://github.com/ecoreal/ipure)** | CLI 工具 | 面向代理节点的批量纯净度检测，采用 **确定性扣分/加分模型**（结合机房/托管、Proxy/VPN 标志与第三方风险分）。本客户端借鉴了其 **透明的风险分聚合逻辑**。 | 完整欺诈分依赖 `ipqs` / `ipinfo` 付费 Token。 |
| **[yt1988/ip-quality-test](https://github.com/yt1988/ip-quality-test)** | Cloudflare Worker 聚合 | 并发查询多源 IP 情报并输出统一 0–100 分值，区分住宅/机房与原生/广播 IP。本客户端借鉴了其 **并发多源 + 统一 0–100 风险分仪表盘**。 | 需自建 Worker 后端。 |
| **[stormzhang/ipcheck](https://github.com/stormzhang/ipcheck)** | 桌面/CLI 诊断工具 | 面向开发者（OpenAI / Claude / Cursor 等场景），强调 **直连与代理对比**、IPv6 泄露检测与本地代理状态标注。本客户端借鉴了其 **直连 vs 代理出口 IP 对比** 与 **AI 服务探针**。 | 无 GUI 订阅/路由管理。 |

### 未直接采用的商用/强鉴权方案（原因说明）

- **IPQualityScore (IPQS)**、**Scamalytics API**、**Ipregistry**：风险评分与欺诈库准确度高，但均需要注册 API Key 或付费套餐，不适合作为默认免 Key 客户端方案（后续可扩展为「设置」中的可选自填 Key 数据源）。
- **`ipapi.is` 免费匿名层**：经 2026-12 实测，未带 Key 访问 `https://api.ipapi.is/` 仅返回基础地理/ASN 信息，已不再返回 `is_datacenter` / `is_vpn` / `is_abuser` 字段。
- **`ipinfo.io` 免费匿名层**：经实测，未带 Token 访问 `https://ipinfo.io/json` 仅返回基础 Geo 与 `org`，不返回 `privacy` / `is_hosting` 等风控标志。
- **`freeipapi.com`**：经实测直接返回 `307 Temporary Redirect`，稳定性不足，未纳入默认源。

---

## 3. 本客户端实际采用的数据源清单

以下数据源均在 **2026-12-29** 使用本机网络进行过实测验证（全部免 API Key），并已在 [ip_check_service.dart](file:///g:/Project/web_mix_project/sin_box_ui/lib/features/ip_check/services/ip_check_service.dart) 中并发接入：

### 3.1 出口发现与边缘诊断层

| 数据源 | 接口地址 | 协议 | 免 Key | 返回关键字段 | 用途 |
| :--- | :--- | :--- | :--- | :--- | :--- |
| **Cloudflare Trace** | `https://1.1.1.1/cdn-cgi/trace` | HTTPS (纯文本 `k=v`) | 是 | `ip`, `loc`, `colo`, `tls`, `warp`, `kex` | 极速获取出口 IPv4、Cloudflare 接入点机场码 (`colo`)、TLS 版本与 WARP 状态 |
| **ipify (IPv4)** | `https://api.ipify.org?format=json` | HTTPS (JSON) | 是 | `ip` | IPv4 出口兜底，并在代理模式下额外发起一次直连请求用于 **直连 vs 代理对比** |
| **ipify (Dual-Stack)** | `https://api64.ipify.org?format=json` | HTTPS (JSON) | 是 | `ip` | 检测 IPv6 出口与双栈泄露情况 |

### 3.2 多源 IP 情报与风险评估层

| 数据源 | 接口地址 | 协议 | 免 Key | 关键返回字段 | 在 SingBox UI 中的职责 | 免费限制 / 备注 |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **IPPure** | `https://my.ippure.com/v1/info` | HTTPS (JSON) | 是 | `ip`, `asn`, `asOrganization`, `country`, `countryCode`, `region`, `city`, `timezone`, `fraudScore`, `isResidential`, `isBroadcast` | **核心源**：提供 **欺诈风险分 (`fraudScore`)**、**住宅 vs 机房 (`isResidential`)** 与 **原生 vs 广播 (`isBroadcast`)** | 仅检测当前出口（不支持指定任意 IP 查询） |
| **proxycheck.io v2** | `https://proxycheck.io/v2/{ip}?vpn=1&asn=1&risk=1` | HTTPS (JSON) | 是 | `status`, `risk`, `proxy`, `type`, `asn`, `range`, `provider`, `organisation`, `country`, `isocode`, `region`, `city`, `timezone` | **核心风险源**：提供 **0–100 `risk` 分值**、代理/托管/类型判断及子网 `range` | 匿名约 100 次/天；免费注册 Key 可升至 1,000 次/天 |
| **ipquery.io** | `https://api.ipquery.io/{ip}` | HTTPS (JSON) | 是 | `isp` (`asn`/`org`/`isp`), `location`, `risk` (`is_datacenter`, `is_vpn`, `is_proxy`, `is_tor`, `is_mobile`, `risk_score`) | **匿名度标志源**：提供最全面的 `vpn`/`proxy`/`tor`/`datacenter`/`mobile` 布尔标志 | 免费、免 Key、支持 HTTPS 与任意 IP 查询 |
| **ipwho.is** | `https://ipwho.is/{ip}` | HTTPS (JSON) | 是 | `success`, `flag.emoji`, `country`, `city`, `connection` (`asn`/`org`/`isp`/`type`/`rir`), `timezone.id`, `security` (若存在) | **Geo 与 RIR 源**：提供国旗 Emoji、RIR（如 APNIC/RIPE/ARIN）与连接类型 | 免费约 1,000 次/天（免 Key） |
| **ip.guide** | `https://ip.guide/{ip}` | HTTPS (JSON) | 是 | `network.cidr`, `network.autonomous_system` (`asn`/`name`/`organization`/`country`), `location` | **原生/广播交叉验证源**：提供 CIDR 网段与 **ASN 注册国家**，当 `IPPure` 不可用时用于对比 `ASN 国家 == Geo 国家` | 免费、免 Key、HTTPS |
| **ip-api.com** | `http://ip-api.com/json/{ip}?fields=status,message,country,countryCode,regionName,city,isp,org,as,proxy,hosting,mobile,query` | **HTTP** (JSON) | 是 | `status`, `country`, `countryCode`, `regionName`, `city`, `isp`, `org`, `as`, `proxy`, `hosting`, `mobile`, `query` | **经典辅助源**：补充 `proxy` / `hosting` / `mobile` 判定 | 免费版仅支持 HTTP 且限非商业用途（约 45 次/分钟）；Android 若限制明文 HTTP，该源会自动标为失败而不影响其余 5 个 HTTPS 源 |

> [!NOTE]
> 以上 `my.ippure.com`、`proxycheck.io`、`api.ipquery.io`、`ipwho.is`、`ip.guide`、`ip-api.com` 在 2026-12-29 实测中均返回完整有效数据。例如在实测 IP（`AS45102` 阿里云东京机房）上：
> - `IPPure` 返回 `fraudScore: 65`, `isResidential: false`, `isBroadcast: true`
> - `proxycheck.io` 返回 `risk: 33`, `proxy: "no"`, `type: "Hosting"`
> - `ipquery.io` 返回 `is_datacenter: true`, `is_vpn: false`, `is_proxy: false`, `risk_score: 0`
> - `ipwho.is` 返回 `connection.type: "hosting"`, `rir: "apnic"`, `flag.emoji: "🇯🇵"`
> - `ip.guide` 返回 `cidr: "8.209.192.0/19"`, `autonomous_system.country: "CN"`（与地理归属 `JP` 不一致，验证了广播 IP 结论）
> - `ip-api.com` 返回 `hosting: true`, `proxy: false`, `mobile: false`

### 3.3 真实服务连通性探针

并发发起轻量级请求（7 秒超时），仅测试网络可达性与首包延迟（**不发送任何用户凭据**）：

| 服务 | 探针 URL | 说明 |
| :--- | :--- | :--- |
| **Google** | `https://www.gstatic.com/generate_204` | 通用 204 连通性基准 |
| **Cloudflare** | `https://1.1.1.1/cdn-cgi/trace` | 同时回显接入地区与 `colo` 机房码 |
| **GitHub** | `https://github.com` | 开发者常用服务可达性 |
| **OpenAI** | `https://chatgpt.com/cdn-cgi/trace` | 检测 Cloudflare 边缘是否可达及落点地区 |
| **Claude** | `https://claude.ai/cdn-cgi/trace` | 检测 Cloudflare 边缘是否可达及落点地区 |
| **YouTube** | `https://www.youtube.com/generate_204` | 视频服务 204 连通性基准 |

---

## 4. 综合判定与风险分计算规则

对应实现函数：`IpCheckService.aggregateReport(...)`（位于 [ip_check_service.dart](file:///g:/Project/web_mix_project/sin_box_ui/lib/features/ip_check/services/ip_check_service.dart)）。

1. **IP 类型多数投票（Datacenter / Residential / Mobile）**
   - 汇总各成功源的 `ipType` 票数；`datacenter` 票数 ≥ `residential` 与 `mobile` 时判定为 **机房 / 托管**，否则依次判断 **移动蜂窝**、**住宅 / 宽带**。
2. **原生 IP vs 广播 IP 双重交叉验证**
   - 优先使用 **IPPure** 显式返回的 `isBroadcast`（`false` → 原生 IP，`true` → 广播 IP）。
   - 若 IPPure 不可用（例如用户选择了「指定 IP」模式或 IPPure 超时），则自动比较 **`ip.guide` 的 `autonomous_system.country` 与 Geo 国家码 `countryCode`**：一致为原生 IP，不一致为广播 IP。
3. **综合风险分（0–100，透明可解释）**
   - 基础分：取所有返回数值风险分的源（`IPPure.fraudScore`、`proxycheck.io.risk`、`ipquery.io.risk_score`）的算术平均值；若均无数值分则从 `0` 开始。
   - 共识修正项：
     - 任一源标记 `isProxy == true` 或 `isVpn == true` → **`+20`**
     - 判定为 `hosting/datacenter` 且无任何数值分 → **`+30`**；若有数值分且当前分 `< 30` → **`+15`**
     - 判定为广播 IP（`isNativeIp == false`） → **`+10`**
     - 任一源标记 `isTor == true` → 最低 **`80`**
   - 最终分值截断至 `[0, 100]`：
     - **`0–29`**：低风险 · 较纯净（绿色）
     - **`30–64`**：中风险 · 一般（橙色）
     - **`65–100`**：高风险 · 易风控（红色）

---

## 5. 隐私、限流与后续可扩展方向

- **隐私保护**：检测仅由用户手动点击「开始检测」触发，不会在后台定期上报出口 IP；查询直连/代理 IP 时直接请求第三方公开 API，不经过任何自建中转服务器。
- **限流保护**：采用单次并发请求（无自动轮询），避免触发 `proxycheck.io`（匿名 ~100 次/天）或 `ip-api.com`（~45 次/分钟）配额上限。
- **可选增强方向**：
  - 允许用户在设置中填入自有的 `IPinfo`、`proxycheck.io`、`IPQualityScore` API Key。
  - 增加 DNS 泄露检测（通过 `dnsleaktest` 或随机子域解析器对比出口 DNS 归属）。
  - 在路由或节点测速中缓存最近一次 IP 检测风险分标签，辅助用户手动筛选纯净节点。
