#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <netioapi.h>
#include <tlhelp32.h>

#include "diagnostics.h"

#include <algorithm>
#include <cctype>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <map>
#include <set>
#include <sstream>

namespace fs = std::filesystem;

namespace dbg {

namespace {

int ElapsedMs(const std::chrono::steady_clock::time_point& start) {
  return static_cast<int>(
      std::chrono::duration_cast<std::chrono::milliseconds>(
          std::chrono::steady_clock::now() - start)
          .count());
}

std::string ToLower(std::string s) {
  std::transform(s.begin(), s.end(), s.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  return s;
}

bool ContainsAny(const std::string& hay, const std::vector<std::string>& needles) {
  std::string low = ToLower(hay);
  for (const auto& n : needles) {
    if (low.find(n) != std::string::npos) return true;
  }
  return false;
}

bool FileExistsUtf8(const std::string& path) {
  if (path.empty()) return false;
  std::error_code ec;
  return fs::exists(fs::path(WideFromUtf8(path)), ec);
}

std::string ReadFileUtf8(const std::string& path) {
  if (!FileExistsUtf8(path)) return "";
  std::ifstream ifs(fs::path(WideFromUtf8(path)), std::ios::binary);
  if (!ifs) return "";
  std::ostringstream oss;
  oss << ifs.rdbuf();
  return oss.str();
}

std::string GetEnvUtf8(const wchar_t* name) {
  DWORD n = GetEnvironmentVariableW(name, nullptr, 0);
  if (n == 0) return "";
  std::wstring buf(n, L'\0');
  DWORD got = GetEnvironmentVariableW(name, buf.data(), n);
  if (got == 0) return "";
  buf.resize(got);
  return Utf8FromWide(buf);
}

std::string GetExecutableDir() {
  wchar_t path[MAX_PATH] = {};
  GetModuleFileNameW(nullptr, path, MAX_PATH);
  fs::path p(path);
  return Utf8FromWide(p.parent_path().wstring());
}

bool CheckIsAdmin() {
  BOOL isMember = FALSE;
  SID_IDENTIFIER_AUTHORITY ntAuth = SECURITY_NT_AUTHORITY;
  PSID adminGroup = nullptr;
  if (AllocateAndInitializeSid(&ntAuth, 2, SECURITY_BUILTIN_DOMAIN_RID,
                               DOMAIN_ALIAS_RID_ADMINS, 0, 0, 0, 0, 0, 0,
                               &adminGroup)) {
    CheckTokenMembership(nullptr, adminGroup, &isMember);
    FreeSid(adminGroup);
  }
  return isMember == TRUE;
}

std::string SockAddrToIp(const SOCKADDR* sa) {
  if (!sa) return "";
  char buf[INET6_ADDRSTRLEN] = {};
  if (sa->sa_family == AF_INET) {
    auto* sin = reinterpret_cast<const sockaddr_in*>(sa);
    InetNtopA(AF_INET, &sin->sin_addr, buf, sizeof(buf));
    return buf;
  }
  if (sa->sa_family == AF_INET6) {
    auto* sin6 = reinterpret_cast<const sockaddr_in6*>(sa);
    InetNtopA(AF_INET6, &sin6->sin6_addr, buf, sizeof(buf));
    return buf;
  }
  return "";
}

std::string Prefix16(const std::string& ipv4) {
  size_t d1 = ipv4.find('.');
  if (d1 == std::string::npos) return ipv4;
  size_t d2 = ipv4.find('.', d1 + 1);
  if (d2 == std::string::npos) return ipv4;
  return ipv4.substr(0, d2);
}

bool IsOverseasPublicDns(const std::string& ip) {
  static const char* kOverseas[] = {
      "1.1.1.1", "1.0.0.1", "8.8.8.8", "8.8.4.4", "9.9.9.9",
      "149.112.112.112", "208.67.222.222", "208.67.220.220", "94.140.14.14"};
  for (const char* o : kOverseas) {
    if (ip == o) return true;
  }
  return false;
}

bool IsCnPublicDns(const std::string& ip) {
  static const char* kCn[] = {
      "223.5.5.5", "223.6.6.6", "119.29.29.29", "182.254.116.116",
      "114.114.114.114", "114.114.115.115", "180.76.76.76", "1.2.4.8"};
  for (const char* c : kCn) {
    if (ip == c) return true;
  }
  return false;
}

bool IsLikelyPoisonedOrBogon(const std::string& ip) {
  if (ip == "0.0.0.0" || ip == "127.0.0.1") return true;
  if (ip.rfind("198.18.", 0) == 0 || ip.rfind("198.19.", 0) == 0) return false;  // FakeIP handled separately
  // Commonly observed GFW sinkhole / poisoned IPs for major overseas domains
  static const char* kKnownSinkholes[] = {
      "46.82.174.68", "8.7.198.45", "59.24.3.173", "93.46.8.89",
      "159.106.121.75", "37.61.54.158", "78.16.49.15", "243.185.187.39",
      "103.246.200.0", "199.16.156.102", "199.59.148.209"};
  for (const char* s : kKnownSinkholes) {
    if (ip == s) return true;
  }
  return false;
}

std::string JsonStringArray(const std::vector<std::string>& items) {
  std::ostringstream oss;
  oss << "[";
  for (size_t i = 0; i < items.size(); ++i) {
    if (i > 0) oss << ",";
    oss << QuoteJson(items[i]);
  }
  oss << "]";
  return oss.str();
}

std::string ReadRegString(HKEY root, const wchar_t* subKey, const wchar_t* valueName) {
  HKEY hKey = nullptr;
  if (RegOpenKeyExW(root, subKey, 0, KEY_READ, &hKey) != ERROR_SUCCESS) return "";
  DWORD type = 0;
  DWORD size = 0;
  LONG q = RegQueryValueExW(hKey, valueName, nullptr, &type, nullptr, &size);
  if (q != ERROR_SUCCESS || (type != REG_SZ && type != REG_EXPAND_SZ) || size == 0) {
    RegCloseKey(hKey);
    return "";
  }
  std::wstring buf(size / sizeof(wchar_t), L'\0');
  if (RegQueryValueExW(hKey, valueName, nullptr, &type,
                       reinterpret_cast<LPBYTE>(buf.data()), &size) != ERROR_SUCCESS) {
    RegCloseKey(hKey);
    return "";
  }
  RegCloseKey(hKey);
  while (!buf.empty() && buf.back() == L'\0') buf.pop_back();
  return Utf8FromWide(buf);
}

DWORD ReadRegDword(HKEY root, const wchar_t* subKey, const wchar_t* valueName) {
  HKEY hKey = nullptr;
  if (RegOpenKeyExW(root, subKey, 0, KEY_READ, &hKey) != ERROR_SUCCESS) return 0;
  DWORD val = 0;
  DWORD size = sizeof(val);
  DWORD type = 0;
  if (RegQueryValueExW(hKey, valueName, nullptr, &type,
                       reinterpret_cast<LPBYTE>(&val), &size) != ERROR_SUCCESS) {
    val = 0;
  }
  RegCloseKey(hKey);
  return val;
}

std::map<uint32_t, std::string> SnapshotProcesses() {
  std::map<uint32_t, std::string> map;
  HANDLE hSnap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (hSnap == INVALID_HANDLE_VALUE) return map;
  PROCESSENTRY32W pe{};
  pe.dwSize = sizeof(pe);
  if (Process32FirstW(hSnap, &pe)) {
    do {
      map[pe.th32ProcessID] = Utf8FromWide(pe.szExeFile);
    } while (Process32NextW(hSnap, &pe));
  }
  CloseHandle(hSnap);
  return map;
}

int ParseIntAfterKey(const std::string& json, const std::string& key, int fallback) {
  std::string needle = "\"" + key + "\"";
  size_t pos = json.find(needle);
  if (pos == std::string::npos) return fallback;
  pos = json.find(':', pos + needle.size());
  if (pos == std::string::npos) return fallback;
  ++pos;
  while (pos < json.size() && (json[pos] == ' ' || json[pos] == '\t' || json[pos] == '\r' || json[pos] == '\n')) ++pos;
  if (pos < json.size() && std::isdigit(static_cast<unsigned char>(json[pos]))) {
    return std::atoi(json.c_str() + pos);
  }
  return fallback;
}

bool ShouldRunCheck(const DebugOptions& opts, const std::string& id) {
  if (opts.checks.empty()) return true;
  for (const auto& c : opts.checks) {
    std::string low = ToLower(c);
    if (low == "all" || low == ToLower(id)) return true;
  }
  return false;
}

// ===========================================================================
// 10 Diagnostic Implementations
// ===========================================================================

CheckResult CheckDnsCnOverseasMismatch(const DebugOptions& opts, const EnvSnapshot& env) {
  auto start = std::chrono::steady_clock::now();
  CheckResult r;
  r.id = "dns_cn_overseas_mismatch";
  r.title = "大陆域名误用海外 DNS 导致返回海外 IP";
  r.category = "DNS";

  std::string domain = opts.cnDomain.empty() ? "www.baidu.com" : opts.cnDomain;
  auto sysIps = QuerySystemDnsA(domain);
  auto cnDns = QueryDnsUdpA(domain, "223.5.5.5", 2000);
  auto osDns = QueryDnsUdpA(domain, "1.1.1.1", 2000);

  std::vector<std::string> activeDns;
  bool systemUsesOverseas = false;
  bool systemUsesCn = false;
  for (const auto& ad : env.adapters) {
    if (!ad.isUp) continue;
    for (const auto& d : ad.dnsServers) {
      if (std::find(activeDns.begin(), activeDns.end(), d) == activeDns.end()) {
        activeDns.push_back(d);
      }
      if (IsOverseasPublicDns(d)) systemUsesOverseas = true;
      if (IsCnPublicDns(d)) systemUsesCn = true;
    }
  }

  std::string cfg = ReadFileUtf8(env.discoveredConfigPath);
  bool cfgHasCnDnsSplit = !cfg.empty() &&
      (cfg.find("geosite-cn") != std::string::npos ||
       cfg.find("dns_direct") != std::string::npos) &&
      cfg.find("\"rules\"") != std::string::npos;
  bool cfgFinalOverseas = !cfg.empty() &&
      (cfg.find("\"final\": \"dns_remote\"") != std::string::npos ||
       cfg.find("\"final\":\"dns_remote\"") != std::string::npos);

  bool prefixMismatchWithCn = false;
  bool matchesOverseas = false;
  if (!sysIps.empty() && !cnDns.ips.empty()) {
    std::set<std::string> cnPrefixes;
    for (const auto& ip : cnDns.ips) cnPrefixes.insert(Prefix16(ip));
    bool anyMatch = false;
    for (const auto& sip : sysIps) {
      if (cnPrefixes.count(Prefix16(sip)) > 0) anyMatch = true;
    }
    prefixMismatchWithCn = !anyMatch;
  }
  if (!sysIps.empty() && !osDns.ips.empty()) {
    std::set<std::string> osPrefixes;
    for (const auto& ip : osDns.ips) osPrefixes.insert(Prefix16(ip));
    for (const auto& sip : sysIps) {
      if (osPrefixes.count(Prefix16(sip)) > 0) matchesOverseas = true;
    }
  }

  if (prefixMismatchWithCn && matchesOverseas) {
    r.severity = "FAIL";
    r.summary = "检测到大陆域名 " + domain + " 的系统解析 IP 与海外 DNS (1.1.1.1) 相同，且偏离阿里 DNS (223.5.5.5) 的 /16 网段，可能导致国内服务不可用或走海外 CDN。";
    r.recommendations.push_back("在 SingBox UI → 路由与 DNS 规则 → DNS 解析 中添加国内域名 / geosite-cn 指向 dns_direct (223.5.5.5)。");
    r.recommendations.push_back("检查本地网卡 DNS 设置，避免仅配置 1.1.1.1/8.8.8.8 且未开启 DNS 分流。");
  } else if (systemUsesOverseas && !systemUsesCn && !cfgHasCnDnsSplit) {
    r.severity = "WARN";
    r.summary = "本地活动网卡配置了海外 DNS 且未在 sing-box 配置中检测到国内 DNS 分流规则，国内服务存在被解析到海外 IP 的风险。";
    r.recommendations.push_back("在 DNS 解析页签点击“预设模板”导入“国内域名走国内 DNS”或 geosite-cn -> dns_direct。");
  } else if (!cfg.empty() && cfgFinalOverseas && !cfgHasCnDnsSplit) {
    r.severity = "WARN";
    r.summary = "sing-box dns.final 指向 dns_remote，但未找到 CN 域名分流至 dns_direct 的 dns.rules。";
    r.recommendations.push_back("建议补充 dns.rules: domain_suffix [cn, baidu.com, qq.com...] -> dns_direct。");
  } else {
    r.severity = "PASS";
    r.summary = "大陆域名 " + domain + " 解析正常，未检测到明显海外 DNS 错配。";
  }

  std::ostringstream ev;
  ev << "{"
     << "\"testDomain\":" << QuoteJson(domain) << ","
     << "\"systemIps\":" << JsonStringArray(sysIps) << ","
     << "\"aliDns223Ips\":" << JsonStringArray(cnDns.ips) << ","
     << "\"aliDnsLatencyMs\":" << cnDns.latencyMs << ","
     << "\"cloudflareDns1111Ips\":" << JsonStringArray(osDns.ips) << ","
     << "\"cloudflareDnsLatencyMs\":" << osDns.latencyMs << ","
     << "\"adapterDnsServers\":" << JsonStringArray(activeDns) << ","
     << "\"configHasCnDnsSplit\":" << (cfgHasCnDnsSplit ? "true" : "false") << ","
     << "\"configFinalOverseas\":" << (cfgFinalOverseas ? "true" : "false") << ","
     << "\"prefixMismatchWithCn\":" << (prefixMismatchWithCn ? "true" : "false")
     << "}";
  r.evidenceJson = ev.str();
  r.durationMs = ElapsedMs(start);
  return r;
}

CheckResult CheckOverseasMisroutedDirect(const DebugOptions& opts, const EnvSnapshot& env) {
  auto start = std::chrono::steady_clock::now();
  CheckResult r;
  r.id = "overseas_misrouted_direct";
  r.title = "海外地址误走 Direct 链 / DNS 污染诊断";
  r.category = "Routing";

  std::string domain = opts.overseasDomain.empty() ? "github.com" : opts.overseasDomain;
  auto sysIps = QuerySystemDnsA(domain);
  auto osDns = QueryDnsUdpA(domain, "1.1.1.1", 2000);
  auto directTcp = ProbeTcpConnect(domain, 443, 2500);
  auto proxyConn = ProbeHttpConnectViaProxy("127.0.0.1", opts.mixedPort, domain, 443, 3500);

  bool hasPoisoned = false;
  bool hasFakeIp = false;
  for (const auto& ip : sysIps) {
    if (IsLikelyPoisonedOrBogon(ip)) hasPoisoned = true;
    if (ip.rfind("198.18.", 0) == 0 || ip.rfind("198.19.", 0) == 0) hasFakeIp = true;
  }

  std::string cfg = ReadFileUtf8(env.discoveredConfigPath);
  bool routeFinalDirect = cfg.find("\"final\": \"direct\"") != std::string::npos ||
                          cfg.find("\"final\":\"direct\"") != std::string::npos;
  bool modeDirect = cfg.find("\"default_mode\": \"direct\"") != std::string::npos ||
                    cfg.find("\"default_mode\":\"direct\"") != std::string::npos;

  // Check live Clash API /connections for overseas domains routed to direct
  auto clashRes = HttpGetLocal("127.0.0.1", opts.clashPort, "/connections", 1500);
  std::vector<std::string> directHits;
  if (clashRes.ok && !clashRes.body.empty()) {
    const char* kOverseasKeys[] = {"google.com", "youtube.com", "openai.com", "chatgpt.com",
                                   "claude.ai", "anthropic.com", "github.com", "twitter.com", "x.com"};
    for (const char* k : kOverseasKeys) {
      size_t p = clashRes.body.find(k);
      if (p != std::string::npos) {
        size_t windowStart = (p > 120) ? p - 120 : 0;
        std::string chunk = clashRes.body.substr(windowStart, std::min<size_t>(600, clashRes.body.size() - windowStart));
        if (chunk.find("\"direct\"") != std::string::npos) {
          directHits.emplace_back(k);
        }
      }
    }
  }

  if (routeFinalDirect || modeDirect) {
    r.severity = "FAIL";
    r.summary = "sing-box 当前默认路由出口或模式为 direct，所有未命中规则的海外流量都会直接走本地直连！";
    r.recommendations.push_back("在首页将路由模式切回“规则 (Rule)”，并在路由设置中将 route.final 设为 proxy。");
  } else if (!directHits.empty()) {
    r.severity = "FAIL";
    r.summary = "活跃连接中检测到海外域名被路由到了 direct 出站链。";
    r.recommendations.push_back("检查 Route 规则顺序：确认没有过宽的 direct 规则或错误的规则集命中海外站点。");
  } else if (hasPoisoned) {
    r.severity = "WARN";
    r.summary = "系统 DNS 解析 " + domain + " 返回了疑似污染/黑洞 IP，若未通过代理或远程 DNS 解析会导致直连失败。";
    r.recommendations.push_back("开启系统代理或 TUN 模式，并确保海外域名使用 dns_remote (detour: proxy) 解析。");
  } else if (!proxyConn.ok && !directTcp.ok) {
    r.severity = "WARN";
    r.summary = "目标 " + domain + " 直连与本地代理 (" + std::to_string(opts.mixedPort) + ") 均不可达。";
    r.recommendations.push_back("确认 SingBox UI 已连接且节点可用，或检查本地代理端口设置。");
  } else {
    r.severity = "PASS";
    r.summary = proxyConn.ok
        ? ("通过本地代理访问 " + domain + " 正常 (" + std::to_string(proxyConn.latencyMs) + " ms)，未发现海外域名误走 direct。")
        : ("未检测到海外路由错误；当前本地代理端口 " + std::to_string(opts.mixedPort) + " 未开启（直连 TCP:443 " + (directTcp.ok ? "可达" : "不可达") + "）。");
  }

  std::ostringstream ev;
  ev << "{"
     << "\"testDomain\":" << QuoteJson(domain) << ","
     << "\"systemIps\":" << JsonStringArray(sysIps) << ","
     << "\"cloudflareDns1111Ips\":" << JsonStringArray(osDns.ips) << ","
     << "\"hasPoisonedIp\":" << (hasPoisoned ? "true" : "false") << ","
     << "\"hasFakeIp\":" << (hasFakeIp ? "true" : "false") << ","
     << "\"directTcp443Ok\":" << (directTcp.ok ? "true" : "false") << ","
     << "\"directTcpLatencyMs\":" << directTcp.latencyMs << ","
     << "\"proxyConnectOk\":" << (proxyConn.ok ? "true" : "false") << ","
     << "\"proxyConnectLatencyMs\":" << proxyConn.latencyMs << ","
     << "\"proxyError\":" << QuoteJson(proxyConn.error) << ","
     << "\"routeFinalDirect\":" << (routeFinalDirect ? "true" : "false") << ","
     << "\"clashModeDirect\":" << (modeDirect ? "true" : "false") << ","
     << "\"liveDirectOverseasHits\":" << JsonStringArray(directHits)
     << "}";
  r.evidenceJson = ev.str();
  r.durationMs = ElapsedMs(start);
  return r;
}

CheckResult CheckMultiNicRoutingConflict(const DebugOptions&, const EnvSnapshot& env) {
  auto start = std::chrono::steady_clock::now();
  CheckResult r;
  r.id = "multi_nic_routing_conflict";
  r.title = "多虚拟网卡与本地路由断链冲突诊断";
  r.category = "Routing";

  int vpnUpCount = 0;
  int virtualUpCount = 0;
  std::vector<std::string> vpnAdapters;
  std::vector<std::string> virtualAdapters;
  for (const auto& ad : env.adapters) {
    if (!ad.isUp) continue;
    if (ad.isVirtual) {
      ++virtualUpCount;
      virtualAdapters.push_back(ad.friendlyName + " (" + ad.description + ")");
    }
    if (ad.isVpn) {
      ++vpnUpCount;
      vpnAdapters.push_back(ad.friendlyName + " (" + ad.description + ")");
    }
  }

  int v4DefaultRoutes = 0;
  int vpnDefaultRoutes = 0;
  for (const auto& rt : env.defaultRoutes) {
    if (!rt.isIpv6) {
      ++v4DefaultRoutes;
      if (rt.isVpn) ++vpnDefaultRoutes;
    }
  }

  std::string cfg = ReadFileUtf8(env.discoveredConfigPath);
  bool tunConfigured = cfg.find("\"type\": \"tun\"") != std::string::npos ||
                       cfg.find("\"type\":\"tun\"") != std::string::npos;
  bool strictRouteOff = tunConfigured && cfg.find("\"strict_route\": false") != std::string::npos;
  bool autoDetectOff = !cfg.empty() && cfg.find("\"auto_detect_interface\": false") != std::string::npos;

  if (vpnDefaultRoutes > 1 || vpnUpCount > 1) {
    r.severity = "FAIL";
    r.summary = "检测到 " + std::to_string(vpnUpCount) + " 个活动的 VPN/TUN 虚拟网卡同时存在（" + std::to_string(vpnDefaultRoutes) + " 条 VPN 默认路由），极易导致本地路由抢占或断链！";
    r.recommendations.push_back("关闭其他 VPN/组网客户端（如 Clash/WireGuard/Tailscale/ZeroTier/OpenVPN）的 TUN 或接管路由功能。");
    r.recommendations.push_back("在 Route 规则中确保局域网私有网段（10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16）走 direct。");
  } else if (strictRouteOff || autoDetectOff) {
    r.severity = "WARN";
    r.summary = "当前 sing-box 配置中关闭了 strict_route 或 auto_detect_interface，在多网卡/WSL2/Docker 环境下可能产生回环或断流。";
    r.recommendations.push_back("在设置页开启 strict_route，并在路由页开启 auto_detect_interface。");
  } else if (virtualUpCount > 0 && v4DefaultRoutes > 1) {
    r.severity = "WARN";
    r.summary = "检测到多网卡及 " + std::to_string(v4DefaultRoutes) + " 条 IPv4 默认路由，请留意 WSL2/Hyper-V/VMware 虚拟网卡跃点数竞争。";
    r.recommendations.push_back("若内网设备或 WSL2 无法访问，建议在 SingBox UI 中将对应网段加入 direct 规则。");
  } else {
    r.severity = "PASS";
    r.summary = "当前活动路由表清晰（IPv4 默认路由 " + std::to_string(v4DefaultRoutes) + " 条，活动 VPN 网卡 " + std::to_string(vpnUpCount) + " 个），未检测到多网卡抢占冲突。";
  }

  std::ostringstream ev;
  ev << "{"
     << "\"vpnAdaptersUp\":" << JsonStringArray(vpnAdapters) << ","
     << "\"virtualAdaptersUp\":" << JsonStringArray(virtualAdapters) << ","
     << "\"ipv4DefaultRouteCount\":" << v4DefaultRoutes << ","
     << "\"vpnDefaultRouteCount\":" << vpnDefaultRoutes << ","
     << "\"tunConfigured\":" << (tunConfigured ? "true" : "false") << ","
     << "\"strictRouteDisabled\":" << (strictRouteOff ? "true" : "false") << ","
     << "\"autoDetectInterfaceDisabled\":" << (autoDetectOff ? "true" : "false") << ","
     << "\"routes\":[";
  for (size_t i = 0; i < env.defaultRoutes.size(); ++i) {
    const auto& rt = env.defaultRoutes[i];
    if (i > 0) ev << ",";
    ev << "{\"family\":" << QuoteJson(rt.isIpv6 ? "IPv6" : "IPv4")
       << ",\"adapter\":" << QuoteJson(rt.adapterName)
       << ",\"nextHop\":" << QuoteJson(rt.nextHop)
       << ",\"metric\":" << rt.metric
       << ",\"isVpn\":" << (rt.isVpn ? "true" : "false") << "}";
  }
  ev << "]}";
  r.evidenceJson = ev.str();
  r.durationMs = ElapsedMs(start);
  return r;
}

CheckResult CheckQuicUdp443Blocked(const DebugOptions& opts, const EnvSnapshot& env) {
  auto start = std::chrono::steady_clock::now();
  CheckResult r;
  r.id = "quic_udp443_blocked";
  r.title = "QUIC / UDP 443 握手被防火墙拦截或限速";
  r.category = "Transport";

  std::vector<std::string> targets;
  if (!opts.quicHost.empty()) targets.push_back(opts.quicHost);
  if (std::find(targets.begin(), targets.end(), "1.1.1.1") == targets.end()) targets.push_back("1.1.1.1");
  if (std::find(targets.begin(), targets.end(), "223.5.5.5") == targets.end()) targets.push_back("223.5.5.5");

  int quicOkCount = 0;
  int tcpOkCount = 0;
  bool anyIcmpReject = false;

  std::ostringstream probesJson;
  probesJson << "[";
  for (size_t i = 0; i < targets.size(); ++i) {
    if (i > 0) probesJson << ",";
    auto q = ProbeQuicInitialUdp443(targets[i], 2000);
    auto t = ProbeTcpConnect(targets[i], 443, 2000);
    if (q.responded) ++quicOkCount;
    if (t.ok) ++tcpOkCount;
    if (q.icmpUnreachable) anyIcmpReject = true;
    probesJson << "{\"host\":" << QuoteJson(targets[i])
               << ",\"quicUdp443Ok\":" << (q.responded ? "true" : "false")
               << ",\"quicLatencyMs\":" << q.latencyMs
               << ",\"quicBytes\":" << q.bytesReceived
               << ",\"icmpUnreachable\":" << (q.icmpUnreachable ? "true" : "false")
               << ",\"quicError\":" << QuoteJson(q.error)
               << ",\"tcp443Ok\":" << (t.ok ? "true" : "false")
               << ",\"tcpLatencyMs\":" << t.latencyMs << "}";
  }
  probesJson << "]";

  std::string cfg = ReadFileUtf8(env.discoveredConfigPath);
  bool hasQuicRejectRule = cfg.find("\"quic\"") != std::string::npos && cfg.find("\"reject\"") != std::string::npos;
  bool usesQuicOutbound = cfg.find("\"hysteria2\"") != std::string::npos || cfg.find("\"tuic\"") != std::string::npos;

  if (anyIcmpReject || (tcpOkCount > 0 && quicOkCount == 0)) {
    r.severity = usesQuicOutbound ? "FAIL" : "WARN";
    r.summary = "TCP 443 可达，但发送标准 RFC 9000 QUIC v1 Initial (UDP 443) 均无响应或被拒绝，防火墙/ISP 可能拦截或丢弃了 QUIC 流量。";
    r.recommendations.push_back("在 SingBox UI → Route 路由规则 中启用预设“拦截 QUIC (UDP 443)”，让浏览器立即回退至稳定的 HTTP/2 (TCP)。");
    if (usesQuicOutbound) {
      r.recommendations.push_back("检测到配置包含 Hysteria2/TUIC（强依赖 UDP/QUIC），建议切换为 VLESS-Reality/VMess/Trojan 等 TCP 节点。");
    }
  } else if (quicOkCount == 0 && tcpOkCount == 0) {
    r.severity = "WARN";
    r.summary = "UDP 443 与 TCP 443 探测均超时，请检查当前基础网络连通性。";
  } else {
    r.severity = "PASS";
    r.summary = "QUIC (UDP 443) 握手探测通过（" + std::to_string(quicOkCount) + "/" + std::to_string(targets.size()) + " 目标响应）。";
  }

  std::ostringstream ev;
  ev << "{"
     << "\"probes\":" << probesJson.str() << ","
     << "\"configHasQuicRejectRule\":" << (hasQuicRejectRule ? "true" : "false") << ","
     << "\"configUsesHysteriaOrTuic\":" << (usesQuicOutbound ? "true" : "false")
     << "}";
  r.evidenceJson = ev.str();
  r.durationMs = ElapsedMs(start);
  return r;
}

CheckResult CheckSystemClockSkew(const DebugOptions&, const EnvSnapshot&) {
  auto start = std::chrono::steady_clock::now();
  CheckResult r;
  r.id = "system_clock_skew";
  r.title = "系统时钟偏移诊断 (TLS / Reality / SS2022)";
  r.category = "System";

  auto ntp = ProbeNtpClockSkew();
  double absSkew = std::fabs(ntp.skewSeconds);
  if (!ntp.ok) {
    r.severity = "WARN";
    r.summary = "无法连接 NTP 服务器与 HTTPS Date 校准源，跳过精确偏移计算。";
    r.recommendations.push_back("检查 UDP 123 及出站 HTTPS 是否被本地防火墙拦截。");
  } else if (absSkew > 90.0) {
    r.severity = "FAIL";
    char buf[160];
    snprintf(buf, sizeof(buf), "系统时钟偏差达 %.1f 秒（>90s），TLS/Reality/Shadowsocks-2022/TUIC 握手将直接失败！", ntp.skewSeconds);
    r.summary = buf;
    r.recommendations.push_back("在 Windows 设置 → 时间和语言 → 日期和时间 中点击“立即同步”并重启 Windows Time 服务。");
  } else if (absSkew > 30.0) {
    r.severity = "WARN";
    char buf[160];
    snprintf(buf, sizeof(buf), "系统时钟偏移 %.1f 秒（建议保持在 ±30s 以内）。", ntp.skewSeconds);
    r.summary = buf;
    r.recommendations.push_back("建议同步系统时间以防对端服务器拒绝握手。");
  } else {
    char buf[160];
    snprintf(buf, sizeof(buf), "系统时钟精准（相对 %s 偏差 %.1f 秒）。", ntp.source.c_str(), ntp.skewSeconds);
    r.summary = buf;
    r.severity = "PASS";
  }

  std::ostringstream ev;
  ev << "{"
     << "\"ok\":" << (ntp.ok ? "true" : "false") << ","
     << "\"source\":" << QuoteJson(ntp.source) << ","
     << "\"skewSeconds\":" << ntp.skewSeconds << ","
     << "\"latencyMs\":" << ntp.latencyMs << ","
     << "\"error\":" << QuoteJson(ntp.error)
     << "}";
  r.evidenceJson = ev.str();
  r.durationMs = ElapsedMs(start);
  return r;
}

CheckResult CheckMtuPmtudBlackhole(const DebugOptions&, const EnvSnapshot& env) {
  auto start = std::chrono::steady_clock::now();
  CheckResult r;
  r.id = "mtu_pmtud_blackhole";
  r.title = "MTU 过大 / PMTUD 分片黑洞诊断";
  r.category = "Transport";

  auto steps = ProbePathMtuDf("223.5.5.5");
  int maxMtu = 0;
  std::ostringstream arr;
  arr << "[";
  for (size_t i = 0; i < steps.size(); ++i) {
    if (i > 0) arr << ",";
    if (steps[i].ok && steps[i].ipMtu > maxMtu) maxMtu = steps[i].ipMtu;
    arr << "{\"ipMtu\":" << steps[i].ipMtu
        << ",\"payloadSize\":" << steps[i].payloadSize
        << ",\"ok\":" << (steps[i].ok ? "true" : "false")
        << ",\"status\":" << steps[i].status
        << ",\"rttMs\":" << steps[i].rttMs << "}";
  }
  arr << "]";

  std::string cfg = ReadFileUtf8(env.discoveredConfigPath);
  int cfgMtu = ParseIntAfterKey(cfg, "mtu", 0);

  if (maxMtu == 0) {
    r.severity = "INFO";
    r.summary = "ICMP DF 探测未收到回复（可能被上游禁止 ICMP Echo），无法精确测定 Path MTU。";
    r.recommendations.push_back("若出现网页能开但大文件/视频/SSH 卡死，建议在设置中将 TUN MTU 调至 1380 或 1280。");
  } else if (maxMtu < 1400 || (cfgMtu > 1500 && maxMtu < 1500)) {
    r.severity = "WARN";
    r.summary = "探测到路径 MTU 仅 " + std::to_string(maxMtu) + " 字节" +
                (cfgMtu > 0 ? ("（当前配置 MTU=" + std::to_string(cfgMtu) + "）") : "") +
                "，封装开销可能导致大包分片丢包。";
    r.recommendations.push_back("在 SingBox UI 设置页将 TUN MTU 调整为 1350 或 1280 规避 PMTUD 黑洞。");
  } else {
    r.severity = "PASS";
    r.summary = "路径 MTU 探测正常（最大 DF 无分片通过：" + std::to_string(maxMtu) + " 字节" +
                (cfgMtu > 0 ? ("，配置 MTU=" + std::to_string(cfgMtu)) : "") + "）。";
  }

  std::ostringstream ev;
  ev << "{\"target\":\"223.5.5.5\",\"maxPassingMtu\":" << maxMtu
     << ",\"configuredTunMtu\":" << cfgMtu
     << ",\"steps\":" << arr.str() << "}";
  r.evidenceJson = ev.str();
  r.durationMs = ElapsedMs(start);
  return r;
}

CheckResult CheckIpv6BlackholeLeak(const DebugOptions&, const EnvSnapshot& env) {
  auto start = std::chrono::steady_clock::now();
  CheckResult r;
  r.id = "ipv6_blackhole_leak";
  r.title = "IPv6 黑洞与双栈超时诊断";
  r.category = "Network";

  bool hasGlobalV6 = false;
  bool hasV6Route = false;
  std::vector<std::string> v6Addrs;
  for (const auto& ad : env.adapters) {
    if (!ad.isUp) continue;
    for (const auto& ip : ad.ipv6Globals) {
      hasGlobalV6 = true;
      v6Addrs.push_back(ad.friendlyName + ": " + ip);
    }
  }
  for (const auto& rt : env.defaultRoutes) {
    if (rt.isIpv6) hasV6Route = true;
  }

  auto v6Cf = ProbeTcpConnectV6("2606:4700:4700::1111", 443, 2000);
  auto v6Ali = ProbeTcpConnectV6("2400:3200::1", 53, 2000);
  auto v4Cf = ProbeTcpConnect("1.1.1.1", 443, 2000);

  std::string cfg = ReadFileUtf8(env.discoveredConfigPath);
  bool ipv4OnlyDns = cfg.find("\"strategy\": \"ipv4_only\"") != std::string::npos ||
                     cfg.find("\"strategy\":\"ipv4_only\"") != std::string::npos;

  if (hasGlobalV6 && hasV6Route && !v6Cf.ok && !v6Ali.ok && v4Cf.ok) {
    r.severity = ipv4OnlyDns ? "WARN" : "FAIL";
    r.summary = "本机存在全局 IPv6 地址和默认路由，但 IPv6 外部连接全部超时（IPv4 正常），存在典型的 IPv6 黑洞。";
    r.recommendations.push_back("在 SingBox UI → 路由与 DNS 规则 → DNS 解析 中将 strategy 设为 ipv4_only，并添加 query_type=AAAA → reject 规则。");
    r.recommendations.push_back("确认“启用 IPv6”开关关闭（除非代理节点明确支持 IPv6）。");
  } else if (hasGlobalV6 && !v6Cf.ok && v6Ali.ok) {
    r.severity = "WARN";
    r.summary = "国内 IPv6 可达但海外 IPv6 (Cloudflare) 不通，建议在 DNS 策略中保持 prefer_ipv4 或 ipv4_only。";
  } else {
    r.severity = "PASS";
    r.summary = hasGlobalV6
        ? "IPv6 与 IPv4 连通性一致，未检测到 IPv6 黑洞。"
        : "当前无全局公网 IPv6 地址，不会触发 IPv6 双栈黑洞。";
  }

  std::ostringstream ev;
  ev << "{"
     << "\"hasGlobalIpv6\":" << (hasGlobalV6 ? "true" : "false") << ","
     << "\"hasIpv6DefaultRoute\":" << (hasV6Route ? "true" : "false") << ","
     << "\"globalIpv6Addresses\":" << JsonStringArray(v6Addrs) << ","
     << "\"ipv6Cloudflare443Ok\":" << (v6Cf.ok ? "true" : "false") << ","
     << "\"ipv6AliDns53Ok\":" << (v6Ali.ok ? "true" : "false") << ","
     << "\"ipv4Cloudflare443Ok\":" << (v4Cf.ok ? "true" : "false") << ","
     << "\"configDnsIpv4Only\":" << (ipv4OnlyDns ? "true" : "false")
     << "}";
  r.evidenceJson = ev.str();
  r.durationMs = ElapsedMs(start);
  return r;
}

CheckResult CheckProxyPortAndHijack(const DebugOptions& opts, const EnvSnapshot& env) {
  auto start = std::chrono::steady_clock::now();
  CheckResult r;
  r.id = "proxy_port_and_hijack";
  r.title = "本地端口冲突 / 系统代理残留劫持诊断";
  r.category = "System";

  auto listeners = QueryTcpListeners();
  const std::vector<int> watchPorts = {opts.mixedPort, opts.clashPort, 7890, 7897, 10809, 2080, 1080};
  std::vector<TcpListenerInfo> matched;
  bool mixedListening = false;
  std::string mixedOwner;
  std::vector<std::string> rivalOwners;

  for (const auto& l : listeners) {
    if (std::find(watchPorts.begin(), watchPorts.end(), l.port) != watchPorts.end()) {
      matched.push_back(l);
      if (l.port == opts.mixedPort) {
        mixedListening = true;
        mixedOwner = l.processName;
      } else if (l.port != opts.clashPort) {
        rivalOwners.push_back(std::to_string(l.port) + " -> " + l.processName + " (PID " + std::to_string(l.pid) + ")");
      }
    }
  }

  bool sysProxyStale = false;
  int sysProxyPort = 0;
  if (env.registryProxy.proxyEnable && !env.registryProxy.proxyServer.empty()) {
    size_t colon = env.registryProxy.proxyServer.rfind(':');
    if (colon != std::string::npos) {
      sysProxyPort = std::atoi(env.registryProxy.proxyServer.c_str() + colon + 1);
      if (sysProxyPort > 0) {
        auto probe = ProbeTcpConnect("127.0.0.1", sysProxyPort, 800);
        if (!probe.ok) sysProxyStale = true;
      }
    }
  }

  std::string cfg = ReadFileUtf8(env.discoveredConfigPath);
  bool tunMode = cfg.find("\"type\": \"tun\"") != std::string::npos ||
                 cfg.find("\"type\":\"tun\"") != std::string::npos;

  if (sysProxyStale) {
    r.severity = "FAIL";
    r.summary = "Windows 系统代理已开启并指向 " + env.registryProxy.proxyServer + "，但该端口无人监听（经典断网残留劫持）！";
    r.recommendations.push_back("在 Windows 设置 → 网络和 Internet → 代理 中关闭“使用代理服务器”，或打开 SingBox UI 连接后正常断开以自动清理。");
  } else if (tunMode && env.registryProxy.proxyEnable) {
    r.severity = "WARN";
    r.summary = "TUN 模式与系统代理同时开启，可能导致回环或部分应用异常。";
    r.recommendations.push_back("使用 TUN 模式时建议关闭系统代理开关，避免双层劫持。");
  } else if (mixedListening && !ContainsAny(mixedOwner, {"sing-box"})) {
    r.severity = "FAIL";
    r.summary = "配置的代理端口 " + std::to_string(opts.mixedPort) + " 被非 sing-box 进程占用：" + mixedOwner + "。";
    r.recommendations.push_back("关闭占用端口的程序，或在 SingBox UI 设置页修改“混合代理端口”。");
  } else if (!rivalOwners.empty()) {
    r.severity = "WARN";
    r.summary = "检测到其他代理工具端口正在监听，可能与 SingBox UI 抢占系统代理或 TUN。";
    r.recommendations.push_back("确认不同时运行 Clash/v2ray/Xray 等其他客户端。");
  } else {
    r.severity = "PASS";
    r.summary = env.registryProxy.proxyEnable
        ? ("系统代理指向 " + env.registryProxy.proxyServer + " 且端口响应正常。")
        : "系统代理状态干净，未检测到端口冲突或残留劫持。";
  }

  std::ostringstream arr;
  arr << "[";
  for (size_t i = 0; i < matched.size(); ++i) {
    if (i > 0) arr << ",";
    arr << "{\"port\":" << matched[i].port
        << ",\"addr\":" << QuoteJson(matched[i].localAddr)
        << ",\"pid\":" << matched[i].pid
        << ",\"process\":" << QuoteJson(matched[i].processName) << "}";
  }
  arr << "]";

  std::ostringstream ev;
  ev << "{"
     << "\"registryProxyEnable\":" << (env.registryProxy.proxyEnable ? "true" : "false") << ","
     << "\"registryProxyServer\":" << QuoteJson(env.registryProxy.proxyServer) << ","
     << "\"registryAutoConfigUrl\":" << QuoteJson(env.registryProxy.autoConfigUrl) << ","
     << "\"systemProxyStale\":" << (sysProxyStale ? "true" : "false") << ","
     << "\"mixedPort\":" << opts.mixedPort << ","
     << "\"mixedPortOwner\":" << QuoteJson(mixedOwner) << ","
     << "\"rivalProxyPorts\":" << JsonStringArray(rivalOwners) << ","
     << "\"listeners\":" << arr.str()
     << "}";
  r.evidenceJson = ev.str();
  r.durationMs = ElapsedMs(start);
  return r;
}

CheckResult CheckTlsSniRstDpi(const DebugOptions& opts, const EnvSnapshot&) {
  auto start = std::chrono::steady_clock::now();
  CheckResult r;
  r.id = "tls_sni_rst_dpi";
  r.title = "TLS SNI 深度包检测 / TCP RST 干扰诊断";
  r.category = "Transport";

  std::string cnBase = opts.cnDomain.empty() ? "www.baidu.com" : opts.cnDomain;
  std::string target = opts.overseasDomain.empty() ? "github.com" : opts.overseasDomain;

  auto baseRes = ProbeTlsSniClientHello(cnBase, 443, 2500);
  auto tgtRes = ProbeTlsSniClientHello(target, 443, 2500);

  if (tgtRes.rstReset && baseRes.gotServerHello) {
    r.severity = "WARN";
    r.summary = "基准站点 " + cnBase + " TLS 正常，但目标 " + target + " 在发送 SNI ClientHello 后立即收到 TCP RST，存在典型 SNI DPI 干扰。";
    r.recommendations.push_back("将受干扰域名加入 Route 规则走 proxy，确保流量经加密代理节点转发。");
    r.recommendations.push_back("若节点本身被 RST，请尝试启用 VLESS-Reality 或更换端口/传输层。");
  } else if (!tgtRes.gotServerHello && baseRes.gotServerHello) {
    r.severity = "WARN";
    r.summary = "基准站点 " + cnBase + " TLS 握手成功，但目标 " + target + " 握手失败或超时：" + tgtRes.detail;
    r.recommendations.push_back("确保目标域名通过代理出站访问。");
  } else if (!baseRes.gotServerHello && !tgtRes.gotServerHello) {
    r.severity = "WARN";
    r.summary = "基准站点与目标站点 TLS 握手均未返回 ServerHello，请检查基础网络连通性。";
  } else {
    r.severity = "PASS";
    r.summary = "TLS ClientHello/ServerHello 握手正常（" + cnBase + " " + std::to_string(baseRes.latencyMs) + "ms，" + target + " " + std::to_string(tgtRes.latencyMs) + "ms）。";
  }

  std::ostringstream ev;
  ev << "{"
     << "\"baseline\":{\"host\":" << QuoteJson(cnBase)
     << ",\"tcpOk\":" << (baseRes.tcpConnected ? "true" : "false")
     << ",\"serverHello\":" << (baseRes.gotServerHello ? "true" : "false")
     << ",\"rst\":" << (baseRes.rstReset ? "true" : "false")
     << ",\"latencyMs\":" << baseRes.latencyMs
     << ",\"detail\":" << QuoteJson(baseRes.detail) << "},"
     << "\"target\":{\"host\":" << QuoteJson(target)
     << ",\"tcpOk\":" << (tgtRes.tcpConnected ? "true" : "false")
     << ",\"serverHello\":" << (tgtRes.gotServerHello ? "true" : "false")
     << ",\"rst\":" << (tgtRes.rstReset ? "true" : "false")
     << ",\"latencyMs\":" << tgtRes.latencyMs
     << ",\"detail\":" << QuoteJson(tgtRes.detail) << "}"
     << "}";
  r.evidenceJson = ev.str();
  r.durationMs = ElapsedMs(start);
  return r;
}

CheckResult CheckCoreRuntimeHealth(const DebugOptions& opts, const EnvSnapshot& env) {
  auto start = std::chrono::steady_clock::now();
  CheckResult r;
  r.id = "core_runtime_and_tun_health";
  r.title = "sing-box 内核、Clash API、Wintun 与权限健康检查";
  r.category = "Core";

  auto procs = SnapshotProcesses();
  int singBoxPid = 0;
  for (const auto& [pid, name] : procs) {
    if (_stricmp(name.c_str(), "sing-box.exe") == 0) {
      singBoxPid = static_cast<int>(pid);
      break;
    }
  }

  auto clashVer = HttpGetLocal("127.0.0.1", opts.clashPort, "/version", 1200);
  auto clashProxy = HttpGetLocal("127.0.0.1", opts.clashPort, "/proxies/proxy", 1200);

  if (!env.hasSingBoxExe) {
    r.severity = "FAIL";
    r.summary = "未在运行目录检测到 sing-box.exe，客户端将无法启动代理内核。";
    r.recommendations.push_back("运行 scripts/fetch_cores.ps1 下载 sing-box.exe 或重新解压完整发布包。");
  } else if (!env.hasWintunDll) {
    r.severity = "WARN";
    r.summary = "未检测到 wintun.dll，系统代理可用但 Windows TUN 模式将无法启用。";
    r.recommendations.push_back("运行 scripts/fetch_cores.ps1 下载 wintun.dll。");
  } else if (singBoxPid == 0) {
    r.severity = "INFO";
    r.summary = "内核文件完整（sing-box.exe & wintun.dll 均存在），当前未运行 sing-box.exe 进程。";
    r.recommendations.push_back("如正在排查连接问题，请先在 SingBox UI 点击连接后再执行实时诊断。");
  } else if (!clashVer.ok) {
    r.severity = "WARN";
    r.summary = "sing-box.exe (PID " + std::to_string(singBoxPid) + ") 正在运行，但 Clash API (127.0.0.1:" + std::to_string(opts.clashPort) + ") 无响应。";
  } else {
    r.severity = "PASS";
    r.summary = "sing-box.exe (PID " + std::to_string(singBoxPid) + ") 与 Clash API 均正常运行" +
                (env.isAdmin ? "（已具备管理员权限，TUN 就绪）。" : "（普通权限，启用 TUN 时需 UAC 提权）。");
  }

  std::ostringstream ev;
  ev << "{"
     << "\"isAdmin\":" << (env.isAdmin ? "true" : "false") << ","
     << "\"hasSingBoxExe\":" << (env.hasSingBoxExe ? "true" : "false") << ","
     << "\"hasWintunDll\":" << (env.hasWintunDll ? "true" : "false") << ","
     << "\"configExists\":" << (env.configExists ? "true" : "false") << ","
     << "\"configPath\":" << QuoteJson(env.discoveredConfigPath) << ","
     << "\"singBoxPid\":" << singBoxPid << ","
     << "\"clashApiReachable\":" << (clashVer.ok ? "true" : "false") << ","
     << "\"clashVersionBody\":" << QuoteJson(clashVer.body.substr(0, 200)) << ","
     << "\"clashProxyBody\":" << QuoteJson(clashProxy.body.substr(0, 300))
     << "}";
  r.evidenceJson = ev.str();
  r.durationMs = ElapsedMs(start);
  return r;
}

}  // namespace

std::vector<CatalogEntry> GetDiagnosticCatalog() {
  return {
      {"dns_cn_overseas_mismatch", "大陆域名误用海外 DNS", "DNS", "需求 4.1",
       "国内 App/网站加载极慢、提示地区不支持或跳至海外站点",
       "系统或 sing-box dns.final 使用 1.1.1.1/8.8.8.8 且缺少 CN 域名分流规则",
       "并发对比系统解析器、阿里 DNS (223.5.5.5:53) 与 Cloudflare DNS (1.1.1.1:53) 对大陆域名的 RFC 1035 A 记录 /16 网段及本地配置规则",
       "PASS: 网段一致; WARN: 无分流规则或海外 DNS; FAIL: 系统解析匹配海外 DNS 且偏离国内 /16",
       "在 SingBox UI → DNS 解析添加国内域名或 geosite-cn 指向 dns_direct"},
      {"overseas_misrouted_direct", "海外地址误走 Direct / DNS 污染", "Routing", "需求 4.1",
       "海外站点超时、证书异常或 Clash 连接日志出现 direct 链",
       "route.final/clash_mode 误设为 direct、过宽规则拦截或系统 DNS 返回 GFW 污染 IP",
       "对比直连 TCP:443、本地代理 HTTP CONNECT、DNS 污染库、配置文件及 Clash API /connections 活跃链",
       "PASS: 代理可达且无误走; WARN: 发现污染 IP; FAIL: 默认出口 direct 或活跃连接命中 direct",
       "切回规则模式、将 route.final 设为 proxy 并核查 Route 规则顺序"},
      {"multi_nic_routing_conflict", "多虚拟网卡与本地路由冲突", "Routing", "需求 4.2",
       "同时开启多个 VPN/WSL2/Docker 时局域网断联、路由循环或全网瘫痪",
       "多个 Wintun/TAP/WireGuard 默认路由 0.0.0.0/0 竞争或缺失 strict_route",
       "调用 Win32 GetAdaptersAddresses 与 GetIpForwardTable2 枚举虚拟网卡、VPN 默认路由与配置文件 TUN 字段",
       "PASS: 单一主路径; WARN: 多网卡或 strict_route 关闭; FAIL: >=2 个活动 VPN 网卡或 VPN 默认路由",
       "关闭冲突 VPN 客户端的 TUN 接管，开启 strict_route 与 auto_detect_interface"},
      {"quic_udp443_blocked", "QUIC / UDP 443 被防火墙拦截", "Transport", "需求 4.3",
       "YouTube/Google 长时间白屏转圈、Hysteria2/TUIC 频繁断连",
       "ISP 或企业防火墙丢弃/限速 UDP 443 或返回 ICMP 不可达",
       "构造真实 1200 字节 RFC 9000 QUIC v1 Initial 长包发往 UDP:443 并与同目标 TCP:443 对比",
       "PASS: QUIC 有响应; WARN: TCP 通但 QUIC 不通; FAIL: Hysteria2/TUIC 下被明确拦截",
       "添加 Route 规则 protocol=quic → reject 强制回退 TCP/HTTP2，或换用 TCP 类协议节点"},
      {"system_clock_skew", "系统时钟偏移", "System", "调研 4.4",
       "TLS/Reality/SS2022/TUIC 握手立即失败且提示证书或鉴权错误",
       "Windows 时间服务异常或休眠唤醒后时钟漂移超过协议容忍窗口",
       "向 ntp.aliyun.com / time.cloudflare.com / pool.ntp.org 发送 SNTP v4 UDP:123，失败回退 HTTPS Date 响应头",
       "PASS: |skew| ≤ 30s; WARN: 30s–90s; FAIL: > 90s",
       "执行 Windows 时间“立即同步”并确保 w32time 服务运行"},
      {"mtu_pmtud_blackhole", "MTU 过大 / PMTUD 黑洞", "Transport", "调研 4.4",
       "小网页秒开但 SSH 卡死、下载/测速中途中断",
       "隧道多层封装导致报文超路径 MTU 且 ICMP 分片提示被丢弃",
       "调用 IcmpSendEcho 设置 IP_FLAG_DF 对 1500/1428/1380/1280 逐级阶梯探测",
       "PASS: DF ≥ 1400; WARN: Path MTU < 1400 或配置大于实测; INFO: ICMP 被禁",
       "在 SingBox UI 设置页将 TUN MTU 下调至 1350 或 1280"},
      {"ipv6_blackhole_leak", "IPv6 黑洞与双栈超时", "Network", "调研 4.4",
       "访问部分双栈网站随机卡顿 10–30 秒后才加载出来",
       "本地存在公网 IPv6 路由但节点/ISP 不支持 IPv6 出站导致丢包黑洞",
       "检查公网 IPv6 (2000::/3) 与 ::/0 路由，并发探测 IPv6 与 IPv4 443 端口",
       "PASS: 双栈一致或无公网 IPv6; WARN: 国内通海外不通; FAIL: 有公网 IPv6 但全超时",
       "将 DNS strategy 设为 ipv4_only 并添加 query_type=AAAA → reject"},
      {"proxy_port_and_hijack", "端口冲突 / 系统代理残留劫持", "System", "调研 4.4",
       "VPN 关闭后电脑完全上不了网，或 sing-box 提示 bind address already in use",
       "异常退出未恢复注册表 ProxyEnable，或 Clash/v2ray 占用了相同端口",
       "读取 HKCU Internet Settings 注册表，结合 GetExtendedTcpTable 与进程快照定位端口归属",
       "PASS: 状态干净; WARN: TUN+系统代理双开或发现其他代理端口; FAIL: 残留死端口或本端口被抢占",
       "清理系统代理开关、退出冲突代理进程或更换混合代理端口"},
      {"tls_sni_rst_dpi", "TLS SNI 深度包检测 / TCP RST", "Transport", "调研 4.4",
       "直连特定海外站点秒断并报 connection reset by peer",
       "中间网络设备检测明文 TLS ClientHello SNI 后注入伪造 TCP RST",
       "建立 TCP:443 后发送标准 TLS 1.2/1.3 ClientHello(含 SNI)，对比基准站点与目标是否返回 ServerHello 或 WSAECONNRESET",
       "PASS: 返回 ServerHello; WARN: 基准正常但目标遭遇 RST 或超时",
       "确认受干扰域名经代理出站或使用 VLESS-Reality 等抗审查协议"},
      {"core_runtime_and_tun_health", "sing-box 内核 / Clash API / Wintun 健康检查", "Core", "调研 4.4",
       "点击连接报错、无法测速或 TUN 启动失败",
       "缺少 sing-box.exe/wintun.dll、权限不足或 Clash API 未响应",
       "检查核心文件、管理员 Token、进程快照及 http://127.0.0.1:<clashPort>/version",
       "PASS: 内核与 API 正常; INFO: 核心就绪未连接; WARN: 缺 wintun 或 API 无响应; FAIL: 缺 sing-box.exe",
       "运行 scripts/fetch_cores.ps1 补齐文件并在客户端点击连接后重试"},
  };
}

EnvSnapshot CollectEnvSnapshot(const DebugOptions& opts) {
  EnvSnapshot env;
  env.isAdmin = CheckIsAdmin();
  char hostBuf[256] = {};
  DWORD hostLen = sizeof(hostBuf);
  if (GetComputerNameA(hostBuf, &hostLen)) env.hostName = hostBuf;
  env.exeDir = GetExecutableDir();

  // Discover sing-box binary & wintun
  env.hasSingBoxExe = FileExistsUtf8(env.exeDir + "\\sing-box.exe") ||
                      FileExistsUtf8("assets\\bin\\windows\\sing-box.exe");
  env.hasWintunDll = FileExistsUtf8(env.exeDir + "\\wintun.dll") ||
                     FileExistsUtf8("assets\\bin\\windows\\wintun.dll");

  // Discover config path
  std::vector<std::string> cfgCandidates;
  if (!opts.configPath.empty()) cfgCandidates.push_back(opts.configPath);
  std::string appData = GetEnvUtf8(L"APPDATA");
  if (!appData.empty()) {
    cfgCandidates.push_back(appData + "\\com.gansxx\\sin_box_ui\\sing-box-config.json");
    cfgCandidates.push_back(appData + "\\com.gansxx\\SingBox UI\\sing-box-config.json");
    cfgCandidates.push_back(appData + "\\sin_box_ui\\sing-box-config.json");
  }
  for (const auto& c : cfgCandidates) {
    if (FileExistsUtf8(c)) {
      env.discoveredConfigPath = c;
      env.configExists = true;
      break;
    }
  }
  if (env.discoveredConfigPath.empty() && !cfgCandidates.empty()) {
    env.discoveredConfigPath = cfgCandidates.front();
  }

  // Registry Proxy
  const wchar_t* regPath = L"Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings";
  env.registryProxy.proxyEnable = ReadRegDword(HKEY_CURRENT_USER, regPath, L"ProxyEnable") != 0;
  env.registryProxy.proxyServer = ReadRegString(HKEY_CURRENT_USER, regPath, L"ProxyServer");
  env.registryProxy.proxyOverride = ReadRegString(HKEY_CURRENT_USER, regPath, L"ProxyOverride");
  env.registryProxy.autoConfigUrl = ReadRegString(HKEY_CURRENT_USER, regPath, L"AutoConfigURL");

  // Adapters
  std::map<uint32_t, std::string> ifNameMap;
  std::map<uint32_t, bool> ifVpnMap;
  ULONG bufLen = 32 * 1024;
  std::vector<uint8_t> buf(bufLen);
  ULONG ret = GetAdaptersAddresses(AF_UNSPEC,
                                   GAA_FLAG_INCLUDE_PREFIX | GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST,
                                   nullptr,
                                   reinterpret_cast<PIP_ADAPTER_ADDRESSES>(buf.data()),
                                   &bufLen);
  if (ret == ERROR_BUFFER_OVERFLOW) {
    buf.resize(bufLen);
    ret = GetAdaptersAddresses(AF_UNSPEC,
                               GAA_FLAG_INCLUDE_PREFIX | GAA_FLAG_SKIP_ANYCAST | GAA_FLAG_SKIP_MULTICAST,
                               nullptr,
                               reinterpret_cast<PIP_ADAPTER_ADDRESSES>(buf.data()),
                               &bufLen);
  }
  if (ret == NO_ERROR) {
    for (auto* aa = reinterpret_cast<PIP_ADAPTER_ADDRESSES>(buf.data()); aa != nullptr; aa = aa->Next) {
      if (aa->IfType == IF_TYPE_SOFTWARE_LOOPBACK) continue;
      AdapterInfo info;
      info.name = aa->AdapterName ? aa->AdapterName : "";
      info.friendlyName = aa->FriendlyName ? Utf8FromWide(aa->FriendlyName) : "";
      info.description = aa->Description ? Utf8FromWide(aa->Description) : "";
      info.ifIndex = aa->IfIndex;
      info.mtu = aa->Mtu;
      info.isUp = (aa->OperStatus == IfOperStatusUp);
      std::string combined = info.friendlyName + " " + info.description;
      info.isVpn = ContainsAny(combined, {"wintun", "singbox", "sing-box", "clash", "wireguard",
                                          "tailscale", "zerotier", "tap-windows", "openvpn", "mihomo", "meta"});
      info.isVirtual = info.isVpn || ContainsAny(combined, {"hyper-v", "vethernet", "wsl", "vmware", "virtualbox", "docker", "npcap"});
      for (auto* ua = aa->FirstUnicastAddress; ua != nullptr; ua = ua->Next) {
        std::string ip = SockAddrToIp(ua->Address.lpSockaddr);
        if (ua->Address.lpSockaddr->sa_family == AF_INET) {
          info.ipv4s.push_back(ip);
        } else if (ua->Address.lpSockaddr->sa_family == AF_INET6) {
          if (ip.rfind("fe80", 0) != 0 && ip.rfind("fc", 0) != 0 && ip.rfind("fd", 0) != 0) {
            info.ipv6Globals.push_back(ip);
          }
        }
      }
      for (auto* da = aa->FirstDnsServerAddress; da != nullptr; da = da->Next) {
        std::string dip = SockAddrToIp(da->Address.lpSockaddr);
        if (!dip.empty() && dip.rfind("fec0", 0) != 0) info.dnsServers.push_back(dip);
      }
      ifNameMap[info.ifIndex] = info.friendlyName;
      ifVpnMap[info.ifIndex] = info.isVpn;
      env.adapters.push_back(info);
    }
  }

  // Default routes
  PMIB_IPFORWARD_TABLE2 table = nullptr;
  if (GetIpForwardTable2(AF_UNSPEC, &table) == NO_ERROR && table != nullptr) {
    for (ULONG i = 0; i < table->NumEntries; ++i) {
      const auto& row = table->Table[i];
      if (row.DestinationPrefix.PrefixLength != 0) continue;
      DefaultRouteInfo dr;
      dr.isIpv6 = (row.DestinationPrefix.Prefix.si_family == AF_INET6);
      dr.ifIndex = row.InterfaceIndex;
      dr.adapterName = ifNameMap.count(dr.ifIndex) ? ifNameMap[dr.ifIndex] : ("if#" + std::to_string(dr.ifIndex));
      dr.isVpn = ifVpnMap.count(dr.ifIndex) ? ifVpnMap[dr.ifIndex] : false;
      dr.nextHop = SockAddrToIp(reinterpret_cast<const SOCKADDR*>(&row.NextHop));
      dr.metric = row.Metric;
      env.defaultRoutes.push_back(dr);
    }
    FreeMibTable(table);
  }

  return env;
}

std::vector<TcpListenerInfo> QueryTcpListeners() {
  std::vector<TcpListenerInfo> out;
  auto procs = SnapshotProcesses();
  DWORD size = 0;
  GetExtendedTcpTable(nullptr, &size, FALSE, AF_INET, TCP_TABLE_OWNER_PID_LISTENER, 0);
  if (size == 0) return out;
  std::vector<uint8_t> buf(size);
  if (GetExtendedTcpTable(buf.data(), &size, FALSE, AF_INET, TCP_TABLE_OWNER_PID_LISTENER, 0) != NO_ERROR) {
    return out;
  }
  auto* tbl = reinterpret_cast<PMIB_TCPTABLE_OWNER_PID>(buf.data());
  for (DWORD i = 0; i < tbl->dwNumEntries; ++i) {
    const auto& row = tbl->table[i];
    TcpListenerInfo info;
    info.port = static_cast<int>(ntohs(static_cast<u_short>(row.dwLocalPort)));
    char ipBuf[INET_ADDRSTRLEN] = {};
    in_addr addr{};
    addr.S_un.S_addr = row.dwLocalAddr;
    InetNtopA(AF_INET, &addr, ipBuf, sizeof(ipBuf));
    info.localAddr = ipBuf;
    info.pid = row.dwOwningPid;
    info.processName = procs.count(info.pid) ? procs[info.pid] : ("PID:" + std::to_string(info.pid));
    out.push_back(info);
  }
  return out;
}

std::vector<CheckResult> RunDiagnostics(const DebugOptions& opts, const EnvSnapshot& env) {
  std::vector<CheckResult> results;
  if (ShouldRunCheck(opts, "dns_cn_overseas_mismatch")) results.push_back(CheckDnsCnOverseasMismatch(opts, env));
  if (ShouldRunCheck(opts, "overseas_misrouted_direct")) results.push_back(CheckOverseasMisroutedDirect(opts, env));
  if (ShouldRunCheck(opts, "multi_nic_routing_conflict")) results.push_back(CheckMultiNicRoutingConflict(opts, env));
  if (ShouldRunCheck(opts, "quic_udp443_blocked")) results.push_back(CheckQuicUdp443Blocked(opts, env));
  if (ShouldRunCheck(opts, "system_clock_skew")) results.push_back(CheckSystemClockSkew(opts, env));
  if (ShouldRunCheck(opts, "mtu_pmtud_blackhole")) results.push_back(CheckMtuPmtudBlackhole(opts, env));
  if (ShouldRunCheck(opts, "ipv6_blackhole_leak")) results.push_back(CheckIpv6BlackholeLeak(opts, env));
  if (ShouldRunCheck(opts, "proxy_port_and_hijack")) results.push_back(CheckProxyPortAndHijack(opts, env));
  if (ShouldRunCheck(opts, "tls_sni_rst_dpi")) results.push_back(CheckTlsSniRstDpi(opts, env));
  if (ShouldRunCheck(opts, "core_runtime_and_tun_health")) results.push_back(CheckCoreRuntimeHealth(opts, env));
  return results;
}

std::string BuildCatalogJson() {
  auto items = GetDiagnosticCatalog();
  std::ostringstream oss;
  oss << "[";
  for (size_t i = 0; i < items.size(); ++i) {
    const auto& c = items[i];
    if (i > 0) oss << ",";
    oss << "{"
        << "\"id\":" << QuoteJson(c.id) << ","
        << "\"title\":" << QuoteJson(c.title) << ","
        << "\"category\":" << QuoteJson(c.category) << ","
        << "\"reqRef\":" << QuoteJson(c.reqRef) << ","
        << "\"symptoms\":" << QuoteJson(c.symptoms) << ","
        << "\"rootCauses\":" << QuoteJson(c.rootCauses) << ","
        << "\"detectionMethod\":" << QuoteJson(c.detectionMethod) << ","
        << "\"thresholds\":" << QuoteJson(c.thresholds) << ","
        << "\"remediation\":" << QuoteJson(c.remediation)
        << "}";
  }
  oss << "]";
  return oss.str();
}

std::string BuildEnvJson(const EnvSnapshot& env) {
  std::ostringstream oss;
  oss << "{"
      << "\"hostName\":" << QuoteJson(env.hostName) << ","
      << "\"isAdmin\":" << (env.isAdmin ? "true" : "false") << ","
      << "\"exeDir\":" << QuoteJson(env.exeDir) << ","
      << "\"hasSingBoxExe\":" << (env.hasSingBoxExe ? "true" : "false") << ","
      << "\"hasWintunDll\":" << (env.hasWintunDll ? "true" : "false") << ","
      << "\"configPath\":" << QuoteJson(env.discoveredConfigPath) << ","
      << "\"configExists\":" << (env.configExists ? "true" : "false") << ","
      << "\"registryProxy\":{"
      << "\"proxyEnable\":" << (env.registryProxy.proxyEnable ? "true" : "false") << ","
      << "\"proxyServer\":" << QuoteJson(env.registryProxy.proxyServer) << ","
      << "\"autoConfigUrl\":" << QuoteJson(env.registryProxy.autoConfigUrl)
      << "},"
      << "\"adapters\":[";
  for (size_t i = 0; i < env.adapters.size(); ++i) {
    const auto& a = env.adapters[i];
    if (i > 0) oss << ",";
    oss << "{\"friendlyName\":" << QuoteJson(a.friendlyName)
        << ",\"description\":" << QuoteJson(a.description)
        << ",\"ifIndex\":" << a.ifIndex
        << ",\"mtu\":" << a.mtu
        << ",\"isUp\":" << (a.isUp ? "true" : "false")
        << ",\"isVirtual\":" << (a.isVirtual ? "true" : "false")
        << ",\"isVpn\":" << (a.isVpn ? "true" : "false")
        << ",\"ipv4s\":" << JsonStringArray(a.ipv4s)
        << ",\"ipv6Globals\":" << JsonStringArray(a.ipv6Globals)
        << ",\"dnsServers\":" << JsonStringArray(a.dnsServers) << "}";
  }
  oss << "],\"defaultRoutes\":[";
  for (size_t i = 0; i < env.defaultRoutes.size(); ++i) {
    const auto& rt = env.defaultRoutes[i];
    if (i > 0) oss << ",";
    oss << "{\"family\":" << QuoteJson(rt.isIpv6 ? "IPv6" : "IPv4")
        << ",\"adapter\":" << QuoteJson(rt.adapterName)
        << ",\"nextHop\":" << QuoteJson(rt.nextHop)
        << ",\"metric\":" << rt.metric
        << ",\"isVpn\":" << (rt.isVpn ? "true" : "false") << "}";
  }
  oss << "]}";
  return oss.str();
}

std::string BuildReportJson(const DebugOptions& opts, const EnvSnapshot& env, const std::vector<CheckResult>& results) {
  int passCnt = 0, warnCnt = 0, failCnt = 0, infoCnt = 0;
  for (const auto& r : results) {
    if (r.severity == "PASS") ++passCnt;
    else if (r.severity == "WARN") ++warnCnt;
    else if (r.severity == "FAIL") ++failCnt;
    else ++infoCnt;
  }
  std::ostringstream oss;
  oss << "{"
      << "\"tool\":\"SinBox UI debug.exe\","
      << "\"version\":\"1.3.0\","
      << "\"generatedAt\":" << QuoteJson(IsoTimestampUtc()) << ","
      << "\"options\":{"
      << "\"mixedPort\":" << opts.mixedPort << ","
      << "\"clashPort\":" << opts.clashPort << ","
      << "\"quicHost\":" << QuoteJson(opts.quicHost) << ","
      << "\"cnDomain\":" << QuoteJson(opts.cnDomain) << ","
      << "\"overseasDomain\":" << QuoteJson(opts.overseasDomain) << ","
      << "\"configPath\":" << QuoteJson(env.discoveredConfigPath)
      << "},"
      << "\"host\":" << BuildEnvJson(env) << ","
      << "\"summary\":{\"total\":" << results.size()
      << ",\"pass\":" << passCnt
      << ",\"warn\":" << warnCnt
      << ",\"fail\":" << failCnt
      << ",\"info\":" << infoCnt << "},"
      << "\"checks\":[";
  for (size_t i = 0; i < results.size(); ++i) {
    const auto& r = results[i];
    if (i > 0) oss << ",";
    oss << "{"
        << "\"id\":" << QuoteJson(r.id) << ","
        << "\"title\":" << QuoteJson(r.title) << ","
        << "\"category\":" << QuoteJson(r.category) << ","
        << "\"severity\":" << QuoteJson(r.severity) << ","
        << "\"durationMs\":" << r.durationMs << ","
        << "\"summary\":" << QuoteJson(r.summary) << ","
        << "\"evidence\":" << (r.evidenceJson.empty() ? "{}" : r.evidenceJson) << ","
        << "\"recommendations\":" << JsonStringArray(r.recommendations)
        << "}";
  }
  oss << "],\"catalog\":" << BuildCatalogJson() << "}";
  return oss.str();
}

void PrintCliReport(const EnvSnapshot& env, const std::vector<CheckResult>& results) {
  printf("\n=== SingBox UI Network Debugger (debug.exe v1.3.0) ===\n");
  printf("Host: %s | Admin: %s | Config: %s (%s)\n\n",
         env.hostName.c_str(),
         env.isAdmin ? "YES" : "NO",
         env.discoveredConfigPath.c_str(),
         env.configExists ? "found" : "missing");
  int pass = 0, warn = 0, fail = 0, info = 0;
  for (const auto& r : results) {
    if (r.severity == "PASS") ++pass;
    else if (r.severity == "WARN") ++warn;
    else if (r.severity == "FAIL") ++fail;
    else ++info;
    printf("[%-4s] %-28s (%4d ms) %s\n",
           r.severity.c_str(), r.id.c_str(), r.durationMs, r.title.c_str());
    printf("       %s\n", r.summary.c_str());
    for (const auto& rec : r.recommendations) {
      printf("       -> %s\n", rec.c_str());
    }
    printf("\n");
  }
  printf("Summary: total=%zu | PASS=%d | WARN=%d | FAIL=%d | INFO=%d\n",
         results.size(), pass, warn, fail, info);
}

}  // namespace dbg
