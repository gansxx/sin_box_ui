#pragma once

#include <cstdint>
#include <string>
#include <vector>

namespace dbg {

struct DebugOptions {
  int mixedPort = 10808;
  int clashPort = 9090;
  std::string configPath;
  std::string quicHost = "1.1.1.1";
  std::string cnDomain = "www.baidu.com";
  std::string overseasDomain = "github.com";
  std::vector<std::string> checks;  // empty or {"all"} => run all 10
};

struct CheckResult {
  std::string id;
  std::string title;
  std::string category;
  std::string severity;  // "PASS" | "WARN" | "FAIL" | "INFO"
  int durationMs = 0;
  std::string summary;
  std::string evidenceJson;  // valid JSON object/array string
  std::vector<std::string> recommendations;
};

struct CatalogEntry {
  std::string id;
  std::string title;
  std::string category;
  std::string reqRef;
  std::string symptoms;
  std::string rootCauses;
  std::string detectionMethod;
  std::string thresholds;
  std::string remediation;
};

struct AdapterInfo {
  std::string name;
  std::string friendlyName;
  std::string description;
  uint32_t ifIndex = 0;
  uint32_t mtu = 0;
  bool isUp = false;
  bool isVirtual = false;
  bool isVpn = false;
  std::vector<std::string> ipv4s;
  std::vector<std::string> ipv6Globals;
  std::vector<std::string> dnsServers;
};

struct DefaultRouteInfo {
  bool isIpv6 = false;
  uint32_t ifIndex = 0;
  std::string adapterName;
  std::string nextHop;
  uint32_t metric = 0;
  bool isVpn = false;
};

struct ProxyRegistryState {
  bool proxyEnable = false;
  std::string proxyServer;
  std::string proxyOverride;
  std::string autoConfigUrl;
};

struct TcpListenerInfo {
  int port = 0;
  std::string localAddr;
  uint32_t pid = 0;
  std::string processName;
};

struct EnvSnapshot {
  bool isAdmin = false;
  std::string hostName;
  std::string discoveredConfigPath;
  bool configExists = false;
  std::string exeDir;
  bool hasSingBoxExe = false;
  bool hasWintunDll = false;
  std::vector<AdapterInfo> adapters;
  std::vector<DefaultRouteInfo> defaultRoutes;
  ProxyRegistryState registryProxy;
};

// JSON helpers
std::string JsonEscape(const std::string& input);
std::string QuoteJson(const std::string& input);
std::string IsoTimestampUtc();
std::string Utf8FromWide(const std::wstring& w);
std::wstring WideFromUtf8(const std::string& s);

// Network probes (net_probes.cpp)
struct DnsQueryResult {
  bool ok = false;
  int latencyMs = 0;
  std::vector<std::string> ips;
  std::string error;
};

struct TcpProbeResult {
  bool ok = false;
  int latencyMs = 0;
  int wsaError = 0;
  std::string error;
};

struct QuicProbeResult {
  bool responded = false;
  bool icmpUnreachable = false;
  int latencyMs = 0;
  int bytesReceived = 0;
  int wsaError = 0;
  std::string error;
};

struct NtpResult {
  bool ok = false;
  std::string source;
  double skewSeconds = 0.0;
  int latencyMs = 0;
  std::string error;
};

struct MtuProbeStep {
  int ipMtu = 0;
  int payloadSize = 0;
  bool ok = false;
  uint32_t status = 0;
  int rttMs = 0;
};

struct TlsSniResult {
  bool tcpConnected = false;
  bool gotServerHello = false;
  bool rstReset = false;
  int latencyMs = 0;
  int wsaError = 0;
  std::string detail;
};

struct HttpResponse {
  bool ok = false;
  int statusCode = 0;
  int latencyMs = 0;
  std::string body;
  std::string dateHeader;
  std::string error;
};

DnsQueryResult QueryDnsUdpA(const std::string& domain, const std::string& dnsServerIp, int timeoutMs = 2000);
std::vector<std::string> QuerySystemDnsA(const std::string& domain);
TcpProbeResult ProbeTcpConnect(const std::string& host, int port, int timeoutMs = 2500);
TcpProbeResult ProbeTcpConnectV6(const std::string& ipv6Literal, int port, int timeoutMs = 2500);
TcpProbeResult ProbeHttpConnectViaProxy(const std::string& proxyHost, int proxyPort, const std::string& targetHost, int targetPort, int timeoutMs = 3500);
QuicProbeResult ProbeQuicInitialUdp443(const std::string& host, int timeoutMs = 2200);
NtpResult ProbeNtpClockSkew();
std::vector<MtuProbeStep> ProbePathMtuDf(const std::string& targetIpv4);
TlsSniResult ProbeTlsSniClientHello(const std::string& host, int port = 443, int timeoutMs = 3000);
HttpResponse HttpGetLocal(const std::string& host, int port, const std::string& path, int timeoutMs = 2000);
HttpResponse WinHttpGetDateHeader(const std::wstring& host, int timeoutMs = 3000);

// Environment & diagnostics (diagnostics.cpp)
std::vector<CatalogEntry> GetDiagnosticCatalog();
EnvSnapshot CollectEnvSnapshot(const DebugOptions& opts);
std::vector<TcpListenerInfo> QueryTcpListeners();
std::vector<CheckResult> RunDiagnostics(const DebugOptions& opts, const EnvSnapshot& env);
std::string BuildReportJson(const DebugOptions& opts, const EnvSnapshot& env, const std::vector<CheckResult>& results);
std::string BuildEnvJson(const EnvSnapshot& env);
std::string BuildCatalogJson();
void PrintCliReport(const EnvSnapshot& env, const std::vector<CheckResult>& results);

// HTTP server (http_server.cpp)
int RunHttpServer(int port, bool openBrowser, const DebugOptions& baseOpts);

}  // namespace dbg
