#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <shellapi.h>

#include "diagnostics.h"

#include <atomic>
#include <cctype>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <map>
#include <sstream>
#include <string>

namespace fs = std::filesystem;

namespace dbg {

namespace {

std::atomic<bool> g_shutdownRequested{false};

std::string UrlDecode(const std::string& s) {
  std::string out;
  out.reserve(s.size());
  for (size_t i = 0; i < s.size(); ++i) {
    if (s[i] == '+') {
      out.push_back(' ');
    } else if (s[i] == '%' && i + 2 < s.size()) {
      char hex[3] = {s[i + 1], s[i + 2], '\0'};
      out.push_back(static_cast<char>(std::strtol(hex, nullptr, 16)));
      i += 2;
    } else {
      out.push_back(s[i]);
    }
  }
  return out;
}

std::map<std::string, std::string> ParseQuery(const std::string& qs) {
  std::map<std::string, std::string> out;
  size_t pos = 0;
  while (pos < qs.size()) {
    size_t amp = qs.find('&', pos);
    if (amp == std::string::npos) amp = qs.size();
    std::string pair = qs.substr(pos, amp - pos);
    size_t eq = pair.find('=');
    if (eq != std::string::npos) {
      out[UrlDecode(pair.substr(0, eq))] = UrlDecode(pair.substr(eq + 1));
    }
    pos = amp + 1;
  }
  return out;
}

std::vector<std::string> SplitCsv(const std::string& s) {
  std::vector<std::string> out;
  size_t pos = 0;
  while (pos < s.size()) {
    size_t comma = s.find(',', pos);
    if (comma == std::string::npos) comma = s.size();
    std::string part = s.substr(pos, comma - pos);
    if (!part.empty()) out.push_back(part);
    pos = comma + 1;
  }
  return out;
}

std::string LoadDashboardHtml() {
  wchar_t exePath[MAX_PATH] = {};
  GetModuleFileNameW(nullptr, exePath, MAX_PATH);
  fs::path dir = fs::path(exePath).parent_path();
  std::vector<fs::path> candidates = {
      dir / L"debug_dashboard.html",
      dir / L"work_showcase_and_debug_dashboard.html",
      fs::current_path() / L"docs" / L"work_showcase_and_debug_dashboard.html",
      dir / L".." / L".." / L".." / L".." / L".." / L"docs" / L"work_showcase_and_debug_dashboard.html",
  };
  for (const auto& c : candidates) {
    std::error_code ec;
    if (fs::exists(c, ec)) {
      std::ifstream ifs(c, std::ios::binary);
      if (ifs) {
        std::ostringstream oss;
        oss << ifs.rdbuf();
        return oss.str();
      }
    }
  }
  return "<!doctype html><meta charset='utf-8'><title>SingBox UI debug.exe</title>"
         "<h2>SingBox UI debug.exe API Server is running</h2>"
         "<p>Endpoints: <code>/api/catalog</code>, <code>/api/env</code>, <code>/api/run</code></p>";
}

std::string ExtractJsonStringField(const std::string& json, const std::string& key) {
  std::string needle = "\"" + key + "\"";
  size_t pos = json.find(needle);
  if (pos == std::string::npos) return "";
  pos = json.find(':', pos + needle.size());
  if (pos == std::string::npos) return "";
  pos = json.find('"', pos + 1);
  if (pos == std::string::npos) return "";
  ++pos;
  std::string val;
  while (pos < json.size() && json[pos] != '"') {
    if (json[pos] == '\\' && pos + 1 < json.size()) {
      ++pos;
    }
    val.push_back(json[pos++]);
  }
  return val;
}

int ExtractJsonIntField(const std::string& json, const std::string& key, int fallback) {
  std::string needle = "\"" + key + "\"";
  size_t pos = json.find(needle);
  if (pos == std::string::npos) return fallback;
  pos = json.find(':', pos + needle.size());
  if (pos == std::string::npos) return fallback;
  ++pos;
  while (pos < json.size() && (json[pos] == ' ' || json[pos] == '\t')) ++pos;
  if (pos < json.size() && std::isdigit(static_cast<unsigned char>(json[pos]))) {
    return std::atoi(json.c_str() + pos);
  }
  return fallback;
}

void SendHttp(SOCKET client, int status, const std::string& statusText,
              const std::string& contentType, const std::string& body) {
  std::ostringstream hdr;
  hdr << "HTTP/1.1 " << status << " " << statusText << "\r\n"
      << "Content-Type: " << contentType << "\r\n"
      << "Content-Length: " << body.size() << "\r\n"
      << "Access-Control-Allow-Origin: *\r\n"
      << "Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n"
      << "Access-Control-Allow-Headers: Content-Type\r\n"
      << "Cache-Control: no-store\r\n"
      << "Connection: close\r\n\r\n";
  std::string h = hdr.str();
  send(client, h.c_str(), static_cast<int>(h.size()), 0);
  size_t sent = 0;
  while (sent < body.size()) {
    int n = send(client, body.c_str() + sent,
                 static_cast<int>(std::min<size_t>(65536, body.size() - sent)), 0);
    if (n <= 0) break;
    sent += static_cast<size_t>(n);
  }
}

void HandleClient(SOCKET client, const DebugOptions& baseOpts) {
  DWORD tv = 5000;
  setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char*>(&tv), sizeof(tv));
  std::string req;
  char buf[4096];
  size_t contentLen = 0;
  size_t hdrEnd = std::string::npos;
  while (req.size() < 256 * 1024) {
    int n = recv(client, buf, sizeof(buf), 0);
    if (n <= 0) break;
    req.append(buf, static_cast<size_t>(n));
    if (hdrEnd == std::string::npos) {
      hdrEnd = req.find("\r\n\r\n");
      if (hdrEnd != std::string::npos) {
        std::string hdrs = req.substr(0, hdrEnd);
        size_t cl = hdrs.find("Content-Length:");
        if (cl == std::string::npos) cl = hdrs.find("content-length:");
        if (cl != std::string::npos) {
          contentLen = static_cast<size_t>(std::strtoul(hdrs.c_str() + cl + 15, nullptr, 10));
        }
      }
    }
    if (hdrEnd != std::string::npos && req.size() >= hdrEnd + 4 + contentLen) break;
  }
  if (req.empty()) {
    closesocket(client);
    return;
  }

  size_t lineEnd = req.find("\r\n");
  std::string reqLine = (lineEnd != std::string::npos) ? req.substr(0, lineEnd) : req;
  std::istringstream iss(reqLine);
  std::string method, target;
  iss >> method >> target;

  std::string path = target;
  std::string qs;
  size_t qPos = target.find('?');
  if (qPos != std::string::npos) {
    path = target.substr(0, qPos);
    qs = target.substr(qPos + 1);
  }
  auto qParams = ParseQuery(qs);
  std::string body = (hdrEnd != std::string::npos && req.size() > hdrEnd + 4)
                         ? req.substr(hdrEnd + 4)
                         : "";

  if (method == "OPTIONS") {
    SendHttp(client, 204, "No Content", "text/plain", "");
    closesocket(client);
    return;
  }

  if (method == "GET" && (path == "/" || path == "/index.html" || path == "/dashboard")) {
    SendHttp(client, 200, "OK", "text/html; charset=utf-8", LoadDashboardHtml());
  } else if (method == "GET" && path == "/api/ping") {
    SendHttp(client, 200, "OK", "application/json; charset=utf-8",
             "{\"ok\":true,\"tool\":\"debug.exe\",\"version\":\"1.3.0\"}");
  } else if (method == "GET" && path == "/api/catalog") {
    SendHttp(client, 200, "OK", "application/json; charset=utf-8",
             "{\"ok\":true,\"catalog\":" + BuildCatalogJson() + "}");
  } else if (method == "GET" && path == "/api/env") {
    auto env = CollectEnvSnapshot(baseOpts);
    SendHttp(client, 200, "OK", "application/json; charset=utf-8",
             "{\"ok\":true,\"env\":" + BuildEnvJson(env) + "}");
  } else if ((method == "GET" || method == "POST") && path == "/api/run") {
    DebugOptions runOpts = baseOpts;
    if (qParams.count("mixedPort")) runOpts.mixedPort = std::atoi(qParams["mixedPort"].c_str());
    if (qParams.count("clashPort")) runOpts.clashPort = std::atoi(qParams["clashPort"].c_str());
    if (qParams.count("config") && !qParams["config"].empty()) runOpts.configPath = qParams["config"];
    if (qParams.count("quicHost") && !qParams["quicHost"].empty()) runOpts.quicHost = qParams["quicHost"];
    if (qParams.count("cnDomain") && !qParams["cnDomain"].empty()) runOpts.cnDomain = qParams["cnDomain"];
    if (qParams.count("overseasDomain") && !qParams["overseasDomain"].empty()) runOpts.overseasDomain = qParams["overseasDomain"];
    if (qParams.count("checks") && !qParams["checks"].empty()) runOpts.checks = SplitCsv(qParams["checks"]);

    if (method == "POST" && !body.empty()) {
      runOpts.mixedPort = ExtractJsonIntField(body, "mixedPort", runOpts.mixedPort);
      runOpts.clashPort = ExtractJsonIntField(body, "clashPort", runOpts.clashPort);
      std::string cfg = ExtractJsonStringField(body, "configPath");
      if (!cfg.empty()) runOpts.configPath = cfg;
      std::string qh = ExtractJsonStringField(body, "quicHost");
      if (!qh.empty()) runOpts.quicHost = qh;
      std::string cn = ExtractJsonStringField(body, "cnDomain");
      if (!cn.empty()) runOpts.cnDomain = cn;
      std::string os = ExtractJsonStringField(body, "overseasDomain");
      if (!os.empty()) runOpts.overseasDomain = os;
      std::string chk = ExtractJsonStringField(body, "checks");
      if (!chk.empty()) runOpts.checks = SplitCsv(chk);
    }

    auto env = CollectEnvSnapshot(runOpts);
    auto results = RunDiagnostics(runOpts, env);
    SendHttp(client, 200, "OK", "application/json; charset=utf-8",
             BuildReportJson(runOpts, env, results));
  } else if (method == "POST" && path == "/api/shutdown") {
    SendHttp(client, 200, "OK", "application/json; charset=utf-8", "{\"ok\":true,\"shuttingDown\":true}");
    g_shutdownRequested.store(true);
  } else {
    SendHttp(client, 404, "Not Found", "application/json; charset=utf-8", "{\"ok\":false,\"error\":\"Not found\"}");
  }
  closesocket(client);
}

}  // namespace

int RunHttpServer(int port, bool openBrowser, const DebugOptions& baseOpts) {
  g_shutdownRequested.store(false);
  SOCKET listenSock = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if (listenSock == INVALID_SOCKET) {
    fprintf(stderr, "Failed to create server socket.\n");
    return 1;
  }
  int reuse = 1;
  setsockopt(listenSock, SOL_SOCKET, SO_REUSEADDR, reinterpret_cast<const char*>(&reuse), sizeof(reuse));

  sockaddr_in addr{};
  addr.sin_family = AF_INET;
  addr.sin_port = htons(static_cast<u_short>(port));
  InetPtonA(AF_INET, "127.0.0.1", &addr.sin_addr);

  if (bind(listenSock, reinterpret_cast<sockaddr*>(&addr), sizeof(addr)) == SOCKET_ERROR ||
      listen(listenSock, 16) == SOCKET_ERROR) {
    fprintf(stderr, "Failed to listen on 127.0.0.1:%d (WSA %d)\n", port, WSAGetLastError());
    closesocket(listenSock);
    return 1;
  }

  std::string url = "http://127.0.0.1:" + std::to_string(port) + "/";
  printf("SingBox UI debug.exe dashboard server listening on %s\n", url.c_str());
  printf("Endpoints: GET /, GET /api/ping, GET /api/catalog, GET /api/env, GET/POST /api/run, POST /api/shutdown\n");
  fflush(stdout);

  if (openBrowser) {
    ShellExecuteW(nullptr, L"open", WideFromUtf8(url).c_str(), nullptr, nullptr, SW_SHOWNORMAL);
  }

  while (!g_shutdownRequested.load()) {
    fd_set rfds;
    FD_ZERO(&rfds);
    FD_SET(listenSock, &rfds);
    timeval tv{0, 250000};
    int sel = select(0, &rfds, nullptr, nullptr, &tv);
    if (sel > 0) {
      SOCKET client = accept(listenSock, nullptr, nullptr);
      if (client != INVALID_SOCKET) {
        HandleClient(client, baseOpts);
      }
    }
  }

  closesocket(listenSock);
  return 0;
}

}  // namespace dbg
