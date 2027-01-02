#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <winhttp.h>
#include <bcrypt.h>
#include <commctrl.h>
#include <shellapi.h>
#include <shlwapi.h>
#include <tlhelp32.h>

#include <algorithm>
#include <atomic>
#include <cctype>
#include <cstdint>
#include <cstdio>
#include <filesystem>
#include <fstream>
#include <map>
#include <sstream>
#include <string>
#include <thread>
#include <variant>
#include <vector>

namespace fs = std::filesystem;

namespace {

constexpr UINT kMsgProgress = WM_APP + 1;
constexpr UINT kMsgFinished = WM_APP + 2;
constexpr int kCtrlCancel = 2001;
constexpr int kMaxRedirects = 5;
constexpr DWORD kExitUpToDate = 0;
constexpr DWORD kExitUpdateAvailable = 10;
constexpr DWORD kExitError = 1;
constexpr DWORD kExitCancelled = 2;

struct Config {
  std::wstring repo = L"gansxx/sin_box_ui";
  std::wstring currentVersion;
  std::wstring targetDir;
  std::wstring exeName = L"sin_box_ui.exe";
  DWORD waitPid = 0;
  std::wstring assetUrl;
  std::wstring remoteVersion;
  std::wstring proxyUrl;
  std::wstring sha256;
  std::wstring applyZip;
  std::wstring logFile;
  bool checkOnly = false;
  bool silent = false;
  bool noRelaunch = false;
  bool force = false;
  bool relocated = false;
};

struct ReleaseAsset {
  std::wstring name;
  std::wstring downloadUrl;
  std::wstring sha256;
  std::uint64_t sizeBytes = 0;
};

struct ReleaseInfo {
  std::wstring tagName;
  std::wstring htmlUrl;
  ReleaseAsset windowsAsset;
  bool hasAsset = false;
};

struct ProgressPayload {
  std::wstring status;
  int percent = -1;  // -1 => marquee
  std::wstring detail;
};

struct FinishPayload {
  DWORD exitCode = kExitError;
  std::wstring message;
};

struct AppUiState {
  HWND hwnd = nullptr;
  HWND statusLabel = nullptr;
  HWND detailLabel = nullptr;
  HWND progressBar = nullptr;
  HWND cancelBtn = nullptr;
  HFONT font = nullptr;
  HICON icon = nullptr;
  std::atomic<bool> cancelRequested{false};
  std::atomic<bool> done{false};
  DWORD exitCode = kExitError;
  bool showMessageOnError = true;
};

// ---------------------------------------------------------------------------
// String / UTF-8 / Logging Helpers
// ---------------------------------------------------------------------------
std::wstring Utf8ToWide(const std::string& input) {
  if (input.empty()) return {};
  const int needed = MultiByteToWideChar(
      CP_UTF8, 0, input.data(), static_cast<int>(input.size()), nullptr, 0);
  if (needed <= 0) return {};
  std::wstring out(static_cast<size_t>(needed), L'\0');
  MultiByteToWideChar(
      CP_UTF8, 0, input.data(), static_cast<int>(input.size()), out.data(), needed);
  return out;
}

std::string WideToUtf8(const std::wstring& input) {
  if (input.empty()) return {};
  const int needed = WideCharToMultiByte(
      CP_UTF8, 0, input.data(), static_cast<int>(input.size()), nullptr, 0, nullptr, nullptr);
  if (needed <= 0) return {};
  std::string out(static_cast<size_t>(needed), '\0');
  WideCharToMultiByte(
      CP_UTF8, 0, input.data(), static_cast<int>(input.size()), out.data(), needed, nullptr, nullptr);
  return out;
}

std::wstring ToLower(std::wstring s) {
  std::transform(s.begin(), s.end(), s.begin(), [](wchar_t c) {
    return static_cast<wchar_t>(::towlower(c));
  });
  return s;
}

std::wstring Trim(const std::wstring& s) {
  size_t start = 0;
  while (start < s.size() && iswspace(s[start])) start++;
  size_t end = s.size();
  while (end > start && iswspace(s[end - 1])) end--;
  return s.substr(start, end - start);
}

std::wstring GetTempUpdaterRoot() {
  wchar_t buf[MAX_PATH] = {};
  const DWORD n = GetTempPathW(MAX_PATH, buf);
  fs::path p = (n > 0) ? fs::path(buf) : fs::temp_directory_path();
  p /= L"sin_box_ui_updater";
  std::error_code ec;
  fs::create_directories(p, ec);
  return p.wstring();
}

std::wstring GetSelfExePath() {
  std::wstring buf(MAX_PATH, L'\0');
  for (;;) {
    const DWORD len = GetModuleFileNameW(nullptr, buf.data(), static_cast<DWORD>(buf.size()));
    if (len == 0) return {};
    if (len < buf.size() - 1) {
      buf.resize(len);
      return buf;
    }
    buf.resize(buf.size() * 2);
  }
}

void WriteStdoutLine(const std::string& line) {
  HANDLE h = GetStdHandle(STD_OUTPUT_HANDLE);
  if (h == INVALID_HANDLE_VALUE || h == nullptr) return;
  std::string msg = line + "\n";
  DWORD written = 0;
  WriteFile(h, msg.data(), static_cast<DWORD>(msg.size()), &written, nullptr);
}

class Logger {
 public:
  explicit Logger(const std::wstring& path) : path_(path) {}

  void Log(const std::wstring& msg) const {
    if (path_.empty()) return;
    std::ofstream out(fs::path(path_), std::ios::app | std::ios::binary);
    if (!out) return;
    SYSTEMTIME st = {};
    GetLocalTime(&st);
    char ts[64] = {};
    wsprintfA(ts, "%04u-%02u-%02u %02u:%02u:%02u ",
              st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond);
    out << ts << WideToUtf8(msg) << "\r\n";
  }

 private:
  std::wstring path_;
};

// ---------------------------------------------------------------------------
// Semver & Security Policy Helpers
// ---------------------------------------------------------------------------
struct Semver {
  int major = 0;
  int minor = 0;
  int patch = 0;
};

bool ParseSemver(const std::wstring& raw, Semver& out) {
  std::wstring s = Trim(raw);
  if (s.empty()) return false;
  if (s[0] == L'v' || s[0] == L'V') s.erase(0, 1);
  const size_t plus = s.find(L'+');
  if (plus != std::wstring::npos) s.resize(plus);
  const size_t dash = s.find(L'-');
  if (dash != std::wstring::npos) s.resize(dash);

  std::vector<int> parts;
  size_t pos = 0;
  while (pos < s.size()) {
    size_t dot = s.find(L'.', pos);
    std::wstring seg = (dot == std::wstring::npos) ? s.substr(pos) : s.substr(pos, dot - pos);
    if (seg.empty()) return false;
    for (wchar_t c : seg) {
      if (!iswdigit(c)) return false;
    }
    parts.push_back(std::stoi(seg));
    if (dot == std::wstring::npos) break;
    pos = dot + 1;
  }
  if (parts.size() != 3) return false;
  out.major = parts[0];
  out.minor = parts[1];
  out.patch = parts[2];
  return true;
}

bool IsNewerVersion(const std::wstring& remoteTag, const std::wstring& currentVer) {
  Semver r{};
  Semver c{};
  if (!ParseSemver(remoteTag, r)) return false;
  if (!ParseSemver(currentVer, c)) return true;
  if (r.major != c.major) return r.major > c.major;
  if (r.minor != c.minor) return r.minor > c.minor;
  return r.patch > c.patch;
}

std::wstring NormalizeSha256(const std::wstring& raw) {
  std::wstring s = ToLower(Trim(raw));
  if (s.rfind(L"sha256:", 0) == 0) {
    s.erase(0, 7);
  }
  if (s.size() != 64) return {};
  for (wchar_t c : s) {
    if (!iswxdigit(c)) return {};
  }
  return s;
}

bool ParseUrlComponents(const std::wstring& url,
                        std::wstring& hostOut,
                        std::wstring& pathOut,
                        INTERNET_PORT& portOut,
                        bool& isHttpsOut) {
  URL_COMPONENTS comps = {};
  comps.dwStructSize = sizeof(comps);
  comps.dwSchemeLength = static_cast<DWORD>(-1);
  comps.dwHostNameLength = static_cast<DWORD>(-1);
  comps.dwUrlPathLength = static_cast<DWORD>(-1);
  comps.dwExtraInfoLength = static_cast<DWORD>(-1);
  if (!WinHttpCrackUrl(url.c_str(), static_cast<DWORD>(url.size()), 0, &comps)) {
    return false;
  }
  std::wstring scheme(comps.lpszScheme, comps.dwSchemeLength);
  isHttpsOut = (ToLower(scheme) == L"https");
  hostOut.assign(comps.lpszHostName, comps.dwHostNameLength);
  pathOut.assign(comps.lpszUrlPath, comps.dwUrlPathLength);
  if (comps.dwExtraInfoLength > 0) {
    pathOut.append(comps.lpszExtraInfo, comps.dwExtraInfoLength);
  }
  if (pathOut.empty()) pathOut = L"/";
  portOut = comps.nPort;
  return true;
}

bool IsTrustedGitHubUrl(const std::wstring& url) {
  std::wstring host;
  std::wstring path;
  INTERNET_PORT port = 0;
  bool isHttps = false;
  if (!ParseUrlComponents(url, host, path, port, isHttps)) return false;
  if (!isHttps) return false;
  const std::wstring h = ToLower(host);
  if (h == L"github.com" ||
      h == L"api.github.com" ||
      h == L"objects.githubusercontent.com" ||
      h == L"release-assets.githubusercontent.com") {
    return true;
  }
  const std::wstring suffix = L".githubusercontent.com";
  if (h.size() > suffix.size() &&
      h.compare(h.size() - suffix.size(), suffix.size(), suffix) == 0) {
    return true;
  }
  return false;
}

std::wstring ResolveRedirectUrl(const std::wstring& baseUrl, const std::wstring& location) {
  if (location.find(L"://") != std::wstring::npos) {
    return location;
  }
  DWORD len = static_cast<DWORD>(baseUrl.size() + location.size() + 64);
  std::wstring combined(len, L'\0');
  if (SUCCEEDED(UrlCombineW(baseUrl.c_str(), location.c_str(), combined.data(), &len, 0))) {
    combined.resize(len);
    return combined;
  }
  return location;
}

// ---------------------------------------------------------------------------
// Minimal Spec-Compliant JSON Parser (for GitHub Releases API)
// ---------------------------------------------------------------------------
struct JsonValue;
using JsonObject = std::map<std::wstring, JsonValue>;
using JsonArray = std::vector<JsonValue>;

struct JsonValue {
  std::variant<std::nullptr_t, bool, double, std::wstring, JsonArray, JsonObject> data = nullptr;

  bool IsObject() const { return std::holds_alternative<JsonObject>(data); }
  bool IsArray() const { return std::holds_alternative<JsonArray>(data); }
  bool IsString() const { return std::holds_alternative<std::wstring>(data); }
  bool IsNumber() const { return std::holds_alternative<double>(data); }

  const JsonObject* AsObject() const { return std::get_if<JsonObject>(&data); }
  const JsonArray* AsArray() const { return std::get_if<JsonArray>(&data); }
  const std::wstring* AsString() const { return std::get_if<std::wstring>(&data); }
  double AsNumber(double def = 0.0) const {
    const auto* p = std::get_if<double>(&data);
    return p ? *p : def;
  }

  const JsonValue* Get(const std::wstring& key) const {
    const auto* obj = AsObject();
    if (!obj) return nullptr;
    const auto it = obj->find(key);
    return (it == obj->end()) ? nullptr : &it->second;
  }
};

class JsonParser {
 public:
  explicit JsonParser(const std::string& src) : s_(src) {}

  bool Parse(JsonValue& out) {
    SkipWs();
    if (!ParseValue(out)) return false;
    SkipWs();
    return pos_ == s_.size();
  }

 private:
  void SkipWs() {
    while (pos_ < s_.size() &&
           (s_[pos_] == ' ' || s_[pos_] == '\t' || s_[pos_] == '\r' || s_[pos_] == '\n')) {
      pos_++;
    }
  }

  bool ParseValue(JsonValue& out) {
    if (pos_ >= s_.size()) return false;
    const char c = s_[pos_];
    if (c == '{') return ParseObject(out);
    if (c == '[') return ParseArray(out);
    if (c == '"') {
      std::wstring str;
      if (!ParseString(str)) return false;
      out.data = std::move(str);
      return true;
    }
    if (c == 't' && s_.compare(pos_, 4, "true") == 0) {
      pos_ += 4;
      out.data = true;
      return true;
    }
    if (c == 'f' && s_.compare(pos_, 5, "false") == 0) {
      pos_ += 5;
      out.data = false;
      return true;
    }
    if (c == 'n' && s_.compare(pos_, 4, "null") == 0) {
      pos_ += 4;
      out.data = nullptr;
      return true;
    }
    if (c == '-' || (c >= '0' && c <= '9')) return ParseNumber(out);
    return false;
  }

  bool ParseObject(JsonValue& out) {
    pos_++;  // '{'
    JsonObject obj;
    SkipWs();
    if (pos_ < s_.size() && s_[pos_] == '}') {
      pos_++;
      out.data = std::move(obj);
      return true;
    }
    for (;;) {
      SkipWs();
      if (pos_ >= s_.size() || s_[pos_] != '"') return false;
      std::wstring key;
      if (!ParseString(key)) return false;
      SkipWs();
      if (pos_ >= s_.size() || s_[pos_] != ':') return false;
      pos_++;
      SkipWs();
      JsonValue val;
      if (!ParseValue(val)) return false;
      obj[std::move(key)] = std::move(val);
      SkipWs();
      if (pos_ >= s_.size()) return false;
      if (s_[pos_] == '}') {
        pos_++;
        out.data = std::move(obj);
        return true;
      }
      if (s_[pos_] != ',') return false;
      pos_++;
    }
  }

  bool ParseArray(JsonValue& out) {
    pos_++;  // '['
    JsonArray arr;
    SkipWs();
    if (pos_ < s_.size() && s_[pos_] == ']') {
      pos_++;
      out.data = std::move(arr);
      return true;
    }
    for (;;) {
      SkipWs();
      JsonValue val;
      if (!ParseValue(val)) return false;
      arr.push_back(std::move(val));
      SkipWs();
      if (pos_ >= s_.size()) return false;
      if (s_[pos_] == ']') {
        pos_++;
        out.data = std::move(arr);
        return true;
      }
      if (s_[pos_] != ',') return false;
      pos_++;
    }
  }

  static void AppendUtf8CodePoint(std::string& dst, uint32_t cp) {
    if (cp <= 0x7F) {
      dst.push_back(static_cast<char>(cp));
    } else if (cp <= 0x7FF) {
      dst.push_back(static_cast<char>(0xC0 | (cp >> 6)));
      dst.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else if (cp <= 0xFFFF) {
      dst.push_back(static_cast<char>(0xE0 | (cp >> 12)));
      dst.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
      dst.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    } else {
      dst.push_back(static_cast<char>(0xF0 | (cp >> 18)));
      dst.push_back(static_cast<char>(0x80 | ((cp >> 12) & 0x3F)));
      dst.push_back(static_cast<char>(0x80 | ((cp >> 6) & 0x3F)));
      dst.push_back(static_cast<char>(0x80 | (cp & 0x3F)));
    }
  }

  bool ParseHex4(uint32_t& out) {
    if (pos_ + 4 > s_.size()) return false;
    uint32_t val = 0;
    for (int i = 0; i < 4; ++i) {
      const char ch = s_[pos_++];
      val <<= 4;
      if (ch >= '0' && ch <= '9') val |= static_cast<uint32_t>(ch - '0');
      else if (ch >= 'a' && ch <= 'f') val |= static_cast<uint32_t>(10 + ch - 'a');
      else if (ch >= 'A' && ch <= 'F') val |= static_cast<uint32_t>(10 + ch - 'A');
      else return false;
    }
    out = val;
    return true;
  }

  bool ParseString(std::wstring& out) {
    pos_++;  // '"'
    std::string utf8;
    while (pos_ < s_.size()) {
      const char ch = s_[pos_++];
      if (ch == '"') {
        out = Utf8ToWide(utf8);
        return true;
      }
      if (ch == '\\') {
        if (pos_ >= s_.size()) return false;
        const char esc = s_[pos_++];
        switch (esc) {
          case '"': utf8.push_back('"'); break;
          case '\\': utf8.push_back('\\'); break;
          case '/': utf8.push_back('/'); break;
          case 'b': utf8.push_back('\b'); break;
          case 'f': utf8.push_back('\f'); break;
          case 'n': utf8.push_back('\n'); break;
          case 'r': utf8.push_back('\r'); break;
          case 't': utf8.push_back('\t'); break;
          case 'u': {
            uint32_t cp = 0;
            if (!ParseHex4(cp)) return false;
            if (cp >= 0xD800 && cp <= 0xDBFF && pos_ + 2 <= s_.size() &&
                s_[pos_] == '\\' && s_[pos_ + 1] == 'u') {
              pos_ += 2;
              uint32_t low = 0;
              if (!ParseHex4(low)) return false;
              if (low >= 0xDC00 && low <= 0xDFFF) {
                cp = 0x10000 + (((cp - 0xD800) << 10) | (low - 0xDC00));
              }
            }
            AppendUtf8CodePoint(utf8, cp);
            break;
          }
          default:
            return false;
        }
      } else {
        utf8.push_back(ch);
      }
    }
    return false;
  }

  bool ParseNumber(JsonValue& out) {
    const size_t start = pos_;
    if (s_[pos_] == '-') pos_++;
    while (pos_ < s_.size() && s_[pos_] >= '0' && s_[pos_] <= '9') pos_++;
    if (pos_ < s_.size() && s_[pos_] == '.') {
      pos_++;
      while (pos_ < s_.size() && s_[pos_] >= '0' && s_[pos_] <= '9') pos_++;
    }
    if (pos_ < s_.size() && (s_[pos_] == 'e' || s_[pos_] == 'E')) {
      pos_++;
      if (pos_ < s_.size() && (s_[pos_] == '+' || s_[pos_] == '-')) pos_++;
      while (pos_ < s_.size() && s_[pos_] >= '0' && s_[pos_] <= '9') pos_++;
    }
    const std::string sub = s_.substr(start, pos_ - start);
    try {
      out.data = std::stod(sub);
      return true;
    } catch (...) {
      return false;
    }
  }

  const std::string& s_;
  size_t pos_ = 0;
};

// ---------------------------------------------------------------------------
// WinHTTP Client with Strict Trusted-Host Redirect Validation
// ---------------------------------------------------------------------------
struct HttpResult {
  DWORD status = 0;
  std::string body;
  std::wstring error;
};

class WinHttpHandle {
 public:
  explicit WinHttpHandle(HINTERNET h = nullptr) : h_(h) {}
  ~WinHttpHandle() {
    if (h_) WinHttpCloseHandle(h_);
  }
  WinHttpHandle(const WinHttpHandle&) = delete;
  WinHttpHandle& operator=(const WinHttpHandle&) = delete;
  operator HINTERNET() const { return h_; }
  bool valid() const { return h_ != nullptr; }
  void reset(HINTERNET h = nullptr) {
    if (h_) WinHttpCloseHandle(h_);
    h_ = h;
  }

 private:
  HINTERNET h_;
};

std::wstring QueryHeaderString(HINTERNET hReq, DWORD query) {
  DWORD size = 0;
  WinHttpQueryHeaders(hReq, query, WINHTTP_HEADER_NAME_BY_INDEX, nullptr, &size, WINHTTP_NO_HEADER_INDEX);
  if (GetLastError() != ERROR_INSUFFICIENT_BUFFER || size == 0) return {};
  std::wstring buf(size / sizeof(wchar_t), L'\0');
  if (!WinHttpQueryHeaders(hReq, query, WINHTTP_HEADER_NAME_BY_INDEX, buf.data(), &size, WINHTTP_NO_HEADER_INDEX)) {
    return {};
  }
  while (!buf.empty() && buf.back() == L'\0') buf.pop_back();
  return buf;
}

std::wstring NormalizeWinHttpProxy(const std::wstring& raw) {
  std::wstring s = Trim(raw);
  if (s.empty()) return {};
  const std::wstring lower = ToLower(s);
  if (lower.rfind(L"https://", 0) == 0) {
    s.erase(0, 8);
  } else if (lower.rfind(L"http://", 0) == 0) {
    s.erase(0, 7);
  } else if (lower.rfind(L"socks5://", 0) == 0) {
    s.erase(0, 9);
  } else if (lower.rfind(L"socks://", 0) == 0) {
    s.erase(0, 8);
  }
  while (!s.empty() && s.back() == L'/') s.pop_back();
  return Trim(s);
}

std::wstring ExtractVersionFromAssetUrl(const std::wstring& url) {
  const std::wstring marker = L"/releases/download/";
  const size_t pos = ToLower(url).find(marker);
  if (pos == std::wstring::npos) return {};
  const size_t start = pos + marker.size();
  const size_t end = url.find(L'/', start);
  if (end == std::wstring::npos || end <= start) return {};
  return Trim(url.substr(start, end - start));
}

std::wstring DetectLocalLoopbackProxy() {
  WSADATA wsa = {};
  if (WSAStartup(MAKEWORD(2, 2), &wsa) != 0) return {};

  std::wstring found;
  const unsigned short ports[] = {10808, 7890, 7897, 10809, 10800};
  for (unsigned short port : ports) {
    SOCKET sock = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    if (sock == INVALID_SOCKET) continue;

    u_long nonBlocking = 1;
    ioctlsocket(sock, FIONBIO, &nonBlocking);

    sockaddr_in addr = {};
    addr.sin_family = AF_INET;
    addr.sin_port = htons(port);
    InetPtonW(AF_INET, L"127.0.0.1", &addr.sin_addr);

    const int rc = connect(sock, reinterpret_cast<sockaddr*>(&addr), sizeof(addr));
    bool open = false;
    if (rc == 0) {
      open = true;
    } else if (WSAGetLastError() == WSAEWOULDBLOCK) {
      fd_set writeSet;
      FD_ZERO(&writeSet);
      FD_SET(sock, &writeSet);
      timeval tv = {};
      tv.tv_sec = 0;
      tv.tv_usec = 150000;  // 150ms
      const int sel = select(0, nullptr, &writeSet, nullptr, &tv);
      if (sel > 0) {
        int soErr = 0;
        int soLen = sizeof(soErr);
        if (getsockopt(sock, SOL_SOCKET, SO_ERROR, reinterpret_cast<char*>(&soErr), &soLen) == 0 &&
            soErr == 0) {
          open = true;
        }
      }
    }
    closesocket(sock);
    if (open) {
      found = L"127.0.0.1:" + std::to_wstring(port);
      break;
    }
  }

  WSACleanup();
  return found;
}

struct ProxyCandidate {
  DWORD accessType = WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY;
  std::wstring proxySpec;
  std::wstring label;
};

std::vector<ProxyCandidate> BuildProxyCandidates(const std::wstring& explicitProxy) {
  std::vector<ProxyCandidate> list;
  const std::wstring normExplicit = NormalizeWinHttpProxy(explicitProxy);
  if (!normExplicit.empty()) {
    list.push_back({WINHTTP_ACCESS_TYPE_NAMED_PROXY, normExplicit, L"Proxy " + normExplicit});
  }
  list.push_back({WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY, L"", L"Auto"});
  const std::wstring loopback = DetectLocalLoopbackProxy();
  if (!loopback.empty() && ToLower(loopback) != ToLower(normExplicit)) {
    list.push_back({WINHTTP_ACCESS_TYPE_NAMED_PROXY, loopback, L"Proxy " + loopback});
  }
  list.push_back({WINHTTP_ACCESS_TYPE_NO_PROXY, L"", L"Direct"});
  return list;
}

bool IsTransientWinHttpError(DWORD err) {
  return err == ERROR_WINHTTP_CANNOT_CONNECT ||
         err == ERROR_WINHTTP_TIMEOUT ||
         err == ERROR_WINHTTP_CONNECTION_ERROR ||
         err == ERROR_WINHTTP_INVALID_SERVER_RESPONSE ||
         err == ERROR_WINHTTP_NAME_NOT_RESOLVED;
}

HttpResult HttpGetStringOnce(const std::wstring& initialUrl,
                             const std::wstring& headers,
                             const ProxyCandidate& candidate,
                             const std::atomic<bool>* cancelFlag,
                             DWORD& lastWinErrOut) {
  HttpResult res;
  lastWinErrOut = 0;
  std::wstring currentUrl = initialUrl;

  const wchar_t* proxyArg =
      candidate.proxySpec.empty() ? WINHTTP_NO_PROXY_NAME : candidate.proxySpec.c_str();
  WinHttpHandle session(WinHttpOpen(L"SingBoxUI-Updater/1.3.0",
                                    candidate.accessType,
                                    proxyArg,
                                    WINHTTP_NO_PROXY_BYPASS, 0));
  if (!session.valid()) {
    lastWinErrOut = GetLastError();
    res.error = L"WinHttpOpen failed";
    return res;
  }
  WinHttpSetTimeouts(session, 15000, 15000, 20000, 30000);

  for (int hop = 0; hop < kMaxRedirects; ++hop) {
    if (cancelFlag && cancelFlag->load()) {
      res.error = L"Cancelled";
      return res;
    }
    if (!IsTrustedGitHubUrl(currentUrl)) {
      res.error = L"Untrusted URL blocked: " + currentUrl;
      return res;
    }

    std::wstring host;
    std::wstring path;
    INTERNET_PORT port = 0;
    bool isHttps = false;
    if (!ParseUrlComponents(currentUrl, host, path, port, isHttps)) {
      res.error = L"Invalid URL: " + currentUrl;
      return res;
    }

    WinHttpHandle conn(WinHttpConnect(session, host.c_str(), port, 0));
    if (!conn.valid()) {
      lastWinErrOut = GetLastError();
      res.error = L"WinHttpConnect failed for " + host;
      return res;
    }

    const DWORD flags = isHttps ? WINHTTP_FLAG_SECURE : 0;
    WinHttpHandle req(WinHttpOpenRequest(conn, L"GET", path.c_str(), nullptr,
                                         WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, flags));
    if (!req.valid()) {
      lastWinErrOut = GetLastError();
      res.error = L"WinHttpOpenRequest failed";
      return res;
    }

    DWORD disableFlags = WINHTTP_DISABLE_REDIRECTS;
    WinHttpSetOption(req, WINHTTP_OPTION_DISABLE_FEATURE, &disableFlags, sizeof(disableFlags));

    if (!WinHttpSendRequest(req, headers.empty() ? WINHTTP_NO_ADDITIONAL_HEADERS : headers.c_str(),
                            headers.empty() ? 0 : static_cast<DWORD>(headers.size()),
                            WINHTTP_NO_REQUEST_DATA, 0, 0, 0) ||
        !WinHttpReceiveResponse(req, nullptr)) {
      lastWinErrOut = GetLastError();
      res.error = L"Network request failed (err=" + std::to_wstring(lastWinErrOut) +
                  L", route=" + candidate.label + L")";
      return res;
    }

    DWORD statusCode = 0;
    DWORD statusSize = sizeof(statusCode);
    WinHttpQueryHeaders(req, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                        WINHTTP_HEADER_NAME_BY_INDEX, &statusCode, &statusSize, WINHTTP_NO_HEADER_INDEX);
    res.status = statusCode;

    if (statusCode >= 300 && statusCode < 400) {
      const std::wstring loc = QueryHeaderString(req, WINHTTP_QUERY_LOCATION);
      if (loc.empty()) {
        res.error = L"Redirect missing Location header";
        return res;
      }
      currentUrl = ResolveRedirectUrl(currentUrl, loc);
      continue;
    }

    std::string body;
    DWORD avail = 0;
    do {
      if (cancelFlag && cancelFlag->load()) {
        res.error = L"Cancelled";
        return res;
      }
      avail = 0;
      if (!WinHttpQueryDataAvailable(req, &avail)) break;
      if (avail == 0) break;
      std::string chunk(avail, '\0');
      DWORD read = 0;
      if (!WinHttpReadData(req, chunk.data(), avail, &read)) break;
      chunk.resize(read);
      body.append(chunk);
    } while (avail > 0);

    res.body = std::move(body);
    return res;
  }

  res.error = L"Too many redirects";
  return res;
}

HttpResult HttpGetString(const std::wstring& initialUrl,
                         const std::wstring& headers,
                         const std::wstring& explicitProxy,
                         std::wstring& usedRouteOut,
                         const std::atomic<bool>* cancelFlag = nullptr) {
  const auto candidates = BuildProxyCandidates(explicitProxy);
  HttpResult lastRes;
  for (const auto& candidate : candidates) {
    for (int attempt = 0; attempt < 2; ++attempt) {
      if (cancelFlag && cancelFlag->load()) {
        lastRes.error = L"Cancelled";
        return lastRes;
      }
      DWORD winErr = 0;
      lastRes = HttpGetStringOnce(initialUrl, headers, candidate, cancelFlag, winErr);
      if (lastRes.error.empty()) {
        usedRouteOut = candidate.label;
        return lastRes;
      }
      if (cancelFlag && cancelFlag->load()) return lastRes;
      if (!IsTransientWinHttpError(winErr)) break;
      Sleep(250);
    }
  }
  return lastRes;
}

template <typename ProgressFn>
bool HttpDownloadFileOnce(const std::wstring& initialUrl,
                          const fs::path& destFile,
                          std::uint64_t hintTotalBytes,
                          const ProxyCandidate& candidate,
                          std::wstring& errorOut,
                          DWORD& lastWinErrOut,
                          const std::atomic<bool>* cancelFlag,
                          ProgressFn&& onProgress) {
  lastWinErrOut = 0;
  std::wstring currentUrl = initialUrl;

  const wchar_t* proxyArg =
      candidate.proxySpec.empty() ? WINHTTP_NO_PROXY_NAME : candidate.proxySpec.c_str();
  WinHttpHandle session(WinHttpOpen(L"SingBoxUI-Updater/1.3.0",
                                    candidate.accessType,
                                    proxyArg,
                                    WINHTTP_NO_PROXY_BYPASS, 0));
  if (!session.valid()) {
    lastWinErrOut = GetLastError();
    errorOut = L"WinHttpOpen failed";
    return false;
  }
  WinHttpSetTimeouts(session, 15000, 15000, 30000, 60000);

  for (int hop = 0; hop < kMaxRedirects; ++hop) {
    if (cancelFlag && cancelFlag->load()) {
      errorOut = L"Cancelled";
      return false;
    }
    if (!IsTrustedGitHubUrl(currentUrl)) {
      errorOut = L"Untrusted download URL blocked: " + currentUrl;
      return false;
    }

    std::wstring host;
    std::wstring path;
    INTERNET_PORT port = 0;
    bool isHttps = false;
    if (!ParseUrlComponents(currentUrl, host, path, port, isHttps)) {
      errorOut = L"Invalid download URL";
      return false;
    }

    WinHttpHandle conn(WinHttpConnect(session, host.c_str(), port, 0));
    if (!conn.valid()) {
      lastWinErrOut = GetLastError();
      errorOut = L"Failed to connect to " + host;
      return false;
    }

    const DWORD flags = isHttps ? WINHTTP_FLAG_SECURE : 0;
    WinHttpHandle req(WinHttpOpenRequest(conn, L"GET", path.c_str(), nullptr,
                                         WINHTTP_NO_REFERER, WINHTTP_DEFAULT_ACCEPT_TYPES, flags));
    if (!req.valid()) {
      lastWinErrOut = GetLastError();
      errorOut = L"Failed to open HTTP request";
      return false;
    }

    DWORD disableFlags = WINHTTP_DISABLE_REDIRECTS;
    WinHttpSetOption(req, WINHTTP_OPTION_DISABLE_FEATURE, &disableFlags, sizeof(disableFlags));

    if (!WinHttpSendRequest(req, WINHTTP_NO_ADDITIONAL_HEADERS, 0,
                            WINHTTP_NO_REQUEST_DATA, 0, 0, 0) ||
        !WinHttpReceiveResponse(req, nullptr)) {
      lastWinErrOut = GetLastError();
      errorOut = L"Download request failed (err=" + std::to_wstring(lastWinErrOut) +
                 L", route=" + candidate.label + L")";
      return false;
    }

    DWORD statusCode = 0;
    DWORD statusSize = sizeof(statusCode);
    WinHttpQueryHeaders(req, WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                        WINHTTP_HEADER_NAME_BY_INDEX, &statusCode, &statusSize, WINHTTP_NO_HEADER_INDEX);

    if (statusCode >= 300 && statusCode < 400) {
      const std::wstring loc = QueryHeaderString(req, WINHTTP_QUERY_LOCATION);
      if (loc.empty()) {
        errorOut = L"Redirect missing Location header";
        return false;
      }
      currentUrl = ResolveRedirectUrl(currentUrl, loc);
      continue;
    }

    if (statusCode < 200 || statusCode >= 300) {
      errorOut = L"Download failed (HTTP " + std::to_wstring(statusCode) + L")";
      return false;
    }

    std::uint64_t totalBytes = hintTotalBytes;
    const std::wstring cl = QueryHeaderString(req, WINHTTP_QUERY_CONTENT_LENGTH);
    if (!cl.empty()) {
      try {
        const auto parsed = std::stoull(cl);
        if (parsed > 0) totalBytes = parsed;
      } catch (...) {
      }
    }

    std::ofstream out(destFile, std::ios::binary | std::ios::trunc);
    if (!out) {
      errorOut = L"Failed to create temp download file";
      return false;
    }

    std::uint64_t downloaded = 0;
    const ULONGLONG startTick = GetTickCount64();
    std::vector<char> buf(256 * 1024);
    for (;;) {
      if (cancelFlag && cancelFlag->load()) {
        out.close();
        std::error_code ec;
        fs::remove(destFile, ec);
        errorOut = L"Cancelled";
        return false;
      }
      DWORD read = 0;
      if (!WinHttpReadData(req, buf.data(), static_cast<DWORD>(buf.size()), &read)) {
        lastWinErrOut = GetLastError();
        out.close();
        errorOut = L"Network read error (err=" + std::to_wstring(lastWinErrOut) +
                   L", route=" + candidate.label + L")";
        return false;
      }
      if (read == 0) break;
      out.write(buf.data(), static_cast<std::streamsize>(read));
      downloaded += read;
      const ULONGLONG elapsedMs = GetTickCount64() - startTick;
      const double bytesPerSec =
          (elapsedMs > 0) ? (static_cast<double>(downloaded) * 1000.0) / static_cast<double>(elapsedMs) : 0.0;
      onProgress(downloaded, totalBytes, bytesPerSec, candidate.label);
    }
    out.flush();
    out.close();
    if (!out) {
      errorOut = L"Disk write error while saving update package";
      return false;
    }
    return true;
  }

  errorOut = L"Too many redirects while downloading update";
  return false;
}

template <typename ProgressFn>
bool HttpDownloadFile(const std::wstring& initialUrl,
                      const fs::path& destFile,
                      std::uint64_t hintTotalBytes,
                      const std::wstring& explicitProxy,
                      std::wstring& usedRouteOut,
                      std::wstring& errorOut,
                      const std::atomic<bool>* cancelFlag,
                      ProgressFn&& onProgress) {
  const auto candidates = BuildProxyCandidates(explicitProxy);
  for (const auto& candidate : candidates) {
    for (int attempt = 0; attempt < 2; ++attempt) {
      if (cancelFlag && cancelFlag->load()) {
        errorOut = L"Cancelled";
        return false;
      }
      DWORD winErr = 0;
      const bool ok = HttpDownloadFileOnce(
          initialUrl, destFile, hintTotalBytes, candidate, errorOut, winErr, cancelFlag, onProgress);
      if (ok) {
        usedRouteOut = candidate.label;
        return true;
      }
      std::error_code ec;
      fs::remove(destFile, ec);
      if (cancelFlag && cancelFlag->load()) return false;
      if (!IsTransientWinHttpError(winErr)) break;
      Sleep(300);
    }
  }
  return false;
}

// ---------------------------------------------------------------------------
// BCrypt SHA-256 Verification
// ---------------------------------------------------------------------------
bool ComputeFileSha256(const fs::path& filePath, std::wstring& hexOut, std::wstring& errorOut) {
  BCRYPT_ALG_HANDLE hAlg = nullptr;
  BCRYPT_HASH_HANDLE hHash = nullptr;
  NTSTATUS status = BCryptOpenAlgorithmProvider(&hAlg, BCRYPT_SHA256_ALGORITHM, nullptr, 0);
  if (status < 0) {
    errorOut = L"BCryptOpenAlgorithmProvider failed";
    return false;
  }

  DWORD hashObjSize = 0;
  DWORD cbData = 0;
  status = BCryptGetProperty(hAlg, BCRYPT_OBJECT_LENGTH,
                             reinterpret_cast<PUCHAR>(&hashObjSize), sizeof(DWORD), &cbData, 0);
  if (status < 0) {
    BCryptCloseAlgorithmProvider(hAlg, 0);
    errorOut = L"BCryptGetProperty failed";
    return false;
  }

  std::vector<UCHAR> hashObj(hashObjSize);
  status = BCryptCreateHash(hAlg, &hHash, hashObj.data(), hashObjSize, nullptr, 0, 0);
  if (status < 0) {
    BCryptCloseAlgorithmProvider(hAlg, 0);
    errorOut = L"BCryptCreateHash failed";
    return false;
  }

  std::ifstream in(filePath, std::ios::binary);
  if (!in) {
    BCryptDestroyHash(hHash);
    BCryptCloseAlgorithmProvider(hAlg, 0);
    errorOut = L"Cannot open file for SHA-256 verification";
    return false;
  }

  std::vector<char> buf(64 * 1024);
  while (in) {
    in.read(buf.data(), static_cast<std::streamsize>(buf.size()));
    const std::streamsize got = in.gcount();
    if (got > 0) {
      status = BCryptHashData(hHash, reinterpret_cast<PUCHAR>(buf.data()),
                              static_cast<ULONG>(got), 0);
      if (status < 0) {
        BCryptDestroyHash(hHash);
        BCryptCloseAlgorithmProvider(hAlg, 0);
        errorOut = L"BCryptHashData failed";
        return false;
      }
    }
  }

  UCHAR digest[32] = {};
  status = BCryptFinishHash(hHash, digest, sizeof(digest), 0);
  BCryptDestroyHash(hHash);
  BCryptCloseAlgorithmProvider(hAlg, 0);
  if (status < 0) {
    errorOut = L"BCryptFinishHash failed";
    return false;
  }

  static constexpr wchar_t kHex[] = L"0123456789abcdef";
  hexOut.clear();
  hexOut.reserve(64);
  for (UCHAR b : digest) {
    hexOut.push_back(kHex[(b >> 4) & 0x0F]);
    hexOut.push_back(kHex[b & 0x0F]);
  }
  return true;
}

// ---------------------------------------------------------------------------
// Process Management & Archive Extraction
// ---------------------------------------------------------------------------
bool WaitForProcessExit(DWORD pid, DWORD timeoutMs) {
  if (pid == 0) return true;
  HANDLE h = OpenProcess(SYNCHRONIZE, FALSE, pid);
  if (!h) return true;
  const DWORD waitRes = WaitForSingleObject(h, timeoutMs);
  CloseHandle(h);
  return waitRes == WAIT_OBJECT_0;
}

void TerminateProcessesInsideDir(const fs::path& dirPath, const std::wstring& matchExeNameLower) {
  std::error_code ec;
  const std::wstring targetPrefix = ToLower(fs::weakly_canonical(dirPath, ec).wstring());
  HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snap == INVALID_HANDLE_VALUE) return;

  PROCESSENTRY32W pe = {};
  pe.dwSize = sizeof(pe);
  const DWORD selfPid = GetCurrentProcessId();
  if (Process32FirstW(snap, &pe)) {
    do {
      if (pe.th32ProcessID == selfPid) continue;
      if (ToLower(pe.szExeFile) != matchExeNameLower) continue;
      HANDLE hProc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION | PROCESS_TERMINATE | SYNCHRONIZE,
                                 FALSE, pe.th32ProcessID);
      if (!hProc) continue;
      wchar_t imgPath[MAX_PATH * 2] = {};
      DWORD size = static_cast<DWORD>(std::size(imgPath));
      if (QueryFullProcessImageNameW(hProc, 0, imgPath, &size)) {
        const std::wstring imgLower = ToLower(imgPath);
        if (!targetPrefix.empty() && imgLower.rfind(targetPrefix, 0) == 0) {
          TerminateProcess(hProc, 0);
          WaitForSingleObject(hProc, 3000);
        }
      }
      CloseHandle(hProc);
    } while (Process32NextW(snap, &pe));
  }
  CloseHandle(snap);
}

bool RunHiddenCommand(const std::wstring& cmdLine, DWORD timeoutMs, DWORD& exitCodeOut) {
  std::wstring mutableCmd = cmdLine;
  STARTUPINFOW si = {};
  si.cb = sizeof(si);
  si.dwFlags = STARTF_USESHOWWINDOW;
  si.wShowWindow = SW_HIDE;
  PROCESS_INFORMATION pi = {};

  if (!CreateProcessW(nullptr, mutableCmd.data(), nullptr, nullptr, FALSE,
                      CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) {
    return false;
  }
  const DWORD waitRes = WaitForSingleObject(pi.hProcess, timeoutMs);
  if (waitRes != WAIT_OBJECT_0) {
    TerminateProcess(pi.hProcess, 1);
    CloseHandle(pi.hThread);
    CloseHandle(pi.hProcess);
    exitCodeOut = 1;
    return false;
  }
  GetExitCodeProcess(pi.hProcess, &exitCodeOut);
  CloseHandle(pi.hThread);
  CloseHandle(pi.hProcess);
  return true;
}

bool ExtractZipArchive(const fs::path& zipFile, const fs::path& destDir, std::wstring& errorOut) {
  std::error_code ec;
  fs::remove_all(destDir, ec);
  fs::create_directories(destDir, ec);

  DWORD exitCode = 1;
  const std::wstring tarCmd =
      L"tar.exe -xf \"" + zipFile.wstring() + L"\" -C \"" + destDir.wstring() + L"\"";
  if (RunHiddenCommand(tarCmd, 120000, exitCode) && exitCode == 0) {
    return true;
  }

  auto psEscape = [](std::wstring v) {
    size_t pos = 0;
    while ((pos = v.find(L"'", pos)) != std::wstring::npos) {
      v.replace(pos, 1, L"''");
      pos += 2;
    }
    return v;
  };
  fs::remove_all(destDir, ec);
  fs::create_directories(destDir, ec);
  const std::wstring psCmd =
      L"powershell.exe -NoProfile -ExecutionPolicy Bypass -Command \""
      L"Expand-Archive -LiteralPath '" + psEscape(zipFile.wstring()) +
      L"' -DestinationPath '" + psEscape(destDir.wstring()) + L"' -Force\"";
  if (RunHiddenCommand(psCmd, 180000, exitCode) && exitCode == 0) {
    return true;
  }

  errorOut = L"Failed to extract update archive (exit=" + std::to_wstring(exitCode) + L")";
  return false;
}

fs::path ResolvePayloadRoot(const fs::path& extractDir) {
  std::error_code ec;
  std::vector<fs::directory_entry> entries;
  for (const auto& entry : fs::directory_iterator(extractDir, ec)) {
    entries.push_back(entry);
  }
  if (entries.size() == 1 && entries[0].is_directory(ec)) {
    return entries[0].path();
  }
  return extractDir;
}

bool CopyDirectoryWithRetry(const fs::path& srcRoot,
                            const fs::path& dstRoot,
                            const fs::path& backupRoot,
                            const Logger& logger,
                            size_t& updatedCountOut,
                            std::wstring& errorOut) {
  std::error_code ec;
  fs::create_directories(dstRoot, ec);
  fs::create_directories(backupRoot, ec);
  updatedCountOut = 0;

  std::vector<fs::path> copiedRelPaths;
  std::vector<fs::path> backedUpRelPaths;
  std::vector<std::wstring> updatedBinaries;

  for (auto it = fs::recursive_directory_iterator(srcRoot, ec);
       it != fs::recursive_directory_iterator(); ++it) {
    const fs::path rel = fs::relative(it->path(), srcRoot, ec);
    const fs::path dst = dstRoot / rel;
    if (it->is_directory(ec)) {
      fs::create_directories(dst, ec);
      continue;
    }
    if (!it->is_regular_file(ec)) continue;

    fs::create_directories(dst.parent_path(), ec);
    const fs::path backupDst = backupRoot / rel;
    const bool dstExisted = fs::exists(dst, ec);
    if (dstExisted) {
      fs::create_directories(backupDst.parent_path(), ec);
      fs::copy_file(dst, backupDst, fs::copy_options::overwrite_existing, ec);
      if (!ec) {
        backedUpRelPaths.push_back(rel);
      }
    }

    bool ok = false;
    for (int attempt = 0; attempt < 10; ++attempt) {
      ec.clear();
      fs::copy_file(it->path(), dst, fs::copy_options::overwrite_existing, ec);
      if (!ec) {
        ok = true;
        break;
      }
      Sleep(300);
    }

    // Rename-aside fallback when an executable or DLL is still temporarily locked.
    if (!ok && dstExisted) {
      const std::wstring oldPath = dst.wstring() + L".old_update";
      if (MoveFileExW(dst.c_str(), oldPath.c_str(), MOVEFILE_REPLACE_EXISTING)) {
        ec.clear();
        fs::copy_file(it->path(), dst, fs::copy_options::overwrite_existing, ec);
        if (!ec) {
          ok = true;
          MoveFileExW(oldPath.c_str(), nullptr, MOVEFILE_DELAY_UNTIL_REBOOT);
          logger.Log(L"Replaced locked file via rename-aside: " + rel.wstring());
        } else {
          MoveFileExW(oldPath.c_str(), dst.c_str(), MOVEFILE_REPLACE_EXISTING);
        }
      }
    }

    if (!ok) {
      errorOut = L"Failed to update file " + rel.wstring() +
                 L" (" + Utf8ToWide(ec.message()) + L")";
      // Best-effort rollback of already-overwritten files.
      for (const auto& bRel : backedUpRelPaths) {
        std::error_code rec;
        fs::copy_file(backupRoot / bRel, dstRoot / bRel,
                      fs::copy_options::overwrite_existing, rec);
      }
      for (const auto& cRel : copiedRelPaths) {
        if (std::find(backedUpRelPaths.begin(), backedUpRelPaths.end(), cRel) ==
            backedUpRelPaths.end()) {
          std::error_code rec;
          fs::remove(dstRoot / cRel, rec);
        }
      }
      return false;
    }

    copiedRelPaths.push_back(rel);
    updatedCountOut++;
    const std::wstring extLower = ToLower(rel.extension().wstring());
    if (extLower == L".exe" || extLower == L".dll") {
      updatedBinaries.push_back(rel.wstring());
    }
  }

  std::wstring binList;
  for (size_t i = 0; i < updatedBinaries.size(); ++i) {
    if (i > 0) binList += L", ";
    binList += updatedBinaries[i];
  }
  logger.Log(L"Installed " + std::to_wstring(updatedCountOut) + L" files" +
             (binList.empty() ? L"" : (L" (binaries: " + binList + L")")));
  return true;
}

// ---------------------------------------------------------------------------
// GitHub Release Lookup
// ---------------------------------------------------------------------------
bool FetchLatestRelease(const std::wstring& repo,
                        const std::wstring& explicitProxy,
                        std::wstring& usedRouteOut,
                        ReleaseInfo& out,
                        std::wstring& errorOut,
                        const std::atomic<bool>* cancelFlag = nullptr) {
  const std::wstring apiUrl = L"https://api.github.com/repos/" + repo + L"/releases/latest";
  const std::wstring headers =
      L"Accept: application/vnd.github+json\r\n"
      L"X-GitHub-Api-Version: 2022-11-28\r\n";

  const HttpResult http = HttpGetString(apiUrl, headers, explicitProxy, usedRouteOut, cancelFlag);
  if (!http.error.empty()) {
    errorOut = http.error;
    return false;
  }
  if (http.status != 200) {
    errorOut = L"GitHub Releases API returned HTTP " + std::to_wstring(http.status);
    return false;
  }

  JsonValue root;
  JsonParser parser(http.body);
  if (!parser.Parse(root) || !root.IsObject()) {
    errorOut = L"Invalid JSON from GitHub Releases API";
    return false;
  }

  if (const auto* tag = root.Get(L"tag_name"); tag && tag->AsString()) {
    out.tagName = *tag->AsString();
  }
  if (const auto* html = root.Get(L"html_url"); html && html->AsString()) {
    out.htmlUrl = *html->AsString();
  }

  if (const auto* assets = root.Get(L"assets"); assets && assets->AsArray()) {
    for (const auto& item : *assets->AsArray()) {
      const auto* nameV = item.Get(L"name");
      const auto* urlV = item.Get(L"browser_download_url");
      if (!nameV || !nameV->AsString() || !urlV || !urlV->AsString()) continue;

      const std::wstring lower = ToLower(*nameV->AsString());
      if (lower.find(L"windows") != std::wstring::npos &&
          lower.size() > 4 &&
          lower.compare(lower.size() - 4, 4, L".zip") == 0 &&
          IsTrustedGitHubUrl(*urlV->AsString())) {
        out.windowsAsset.name = *nameV->AsString();
        out.windowsAsset.downloadUrl = *urlV->AsString();
        if (const auto* sz = item.Get(L"size"); sz && sz->IsNumber()) {
          out.windowsAsset.sizeBytes = static_cast<std::uint64_t>(sz->AsNumber());
        }
        if (const auto* dg = item.Get(L"digest"); dg && dg->AsString()) {
          out.windowsAsset.sha256 = NormalizeSha256(*dg->AsString());
        }
        out.hasAsset = true;
        break;
      }
    }
  }
  return true;
}

std::wstring ReadLocalVersion(const Config& cfg) {
  if (!cfg.currentVersion.empty()) return cfg.currentVersion;
  const fs::path vf = fs::path(cfg.targetDir) / L"version.txt";
  std::ifstream in(vf);
  if (in) {
    std::string line;
    std::getline(in, line);
    const std::wstring ver = Trim(Utf8ToWide(line));
    if (!ver.empty()) return ver;
  }
  return L"0.0.0";
}

void WriteLocalVersion(const fs::path& targetDir, const std::wstring& versionTag) {
  if (versionTag.empty()) return;
  std::wstring clean = versionTag;
  if (clean[0] == L'v' || clean[0] == L'V') clean.erase(0, 1);
  std::ofstream out(targetDir / L"version.txt", std::ios::binary | std::ios::trunc);
  if (out) out << WideToUtf8(clean);
}

// ---------------------------------------------------------------------------
// CLI Parsing & Self-Relocation
// ---------------------------------------------------------------------------
Config ParseCommandLine() {
  Config cfg;
  int argc = 0;
  LPWSTR* argv = CommandLineToArgvW(GetCommandLineW(), &argc);
  if (!argv) return cfg;

  for (int i = 1; i < argc; ++i) {
    const std::wstring arg = argv[i];
    auto nextVal = [&]() -> std::wstring {
      return (i + 1 < argc) ? argv[++i] : L"";
    };

    if (arg == L"--repo") cfg.repo = nextVal();
    else if (arg == L"--current-version") cfg.currentVersion = nextVal();
    else if (arg == L"--target-dir") cfg.targetDir = nextVal();
    else if (arg == L"--exe") cfg.exeName = nextVal();
    else if (arg == L"--wait-pid") {
      try { cfg.waitPid = static_cast<DWORD>(std::stoul(nextVal())); } catch (...) {}
    } else if (arg == L"--asset-url") cfg.assetUrl = nextVal();
    else if (arg == L"--remote-version") cfg.remoteVersion = nextVal();
    else if (arg == L"--proxy") cfg.proxyUrl = nextVal();
    else if (arg == L"--sha256") cfg.sha256 = NormalizeSha256(nextVal());
    else if (arg == L"--apply-zip") cfg.applyZip = nextVal();
    else if (arg == L"--log-file") cfg.logFile = nextVal();
    else if (arg == L"--check-only") cfg.checkOnly = true;
    else if (arg == L"--silent") cfg.silent = true;
    else if (arg == L"--no-relaunch") cfg.noRelaunch = true;
    else if (arg == L"--force") cfg.force = true;
    else if (arg == L"--relocated") cfg.relocated = true;
  }
  LocalFree(argv);

  if (cfg.targetDir.empty()) {
    const fs::path selfPath = GetSelfExePath();
    cfg.targetDir = selfPath.parent_path().wstring();
  }
  return cfg;
}

std::wstring QuoteArg(const std::wstring& s) {
  if (s.find_first_of(L" \t\"") == std::wstring::npos) return s;
  std::wstring out = L"\"";
  for (wchar_t c : s) {
    if (c == L'"') out += L"\\\"";
    else out.push_back(c);
  }
  out.push_back(L'"');
  return out;
}

bool MaybeRelocateAndRelaunch(const Config& cfg) {
  if (cfg.checkOnly || cfg.relocated) return false;
  const fs::path selfPath = GetSelfExePath();
  std::error_code ec;
  const std::wstring selfNorm = ToLower(fs::weakly_canonical(selfPath, ec).wstring());
  const std::wstring targetNorm = ToLower(fs::weakly_canonical(fs::path(cfg.targetDir), ec).wstring());
  if (targetNorm.empty() || selfNorm.rfind(targetNorm, 0) != 0) {
    return false;
  }

  const fs::path tempDir = GetTempUpdaterRoot();
  const fs::path relocatedExe = tempDir / L"sin_box_updater.exe";
  fs::copy_file(selfPath, relocatedExe, fs::copy_options::overwrite_existing, ec);
  if (ec) return false;

  std::wstring cmd = QuoteArg(relocatedExe.wstring()) + L" --relocated"
                   + L" --target-dir " + QuoteArg(cfg.targetDir)
                   + L" --repo " + QuoteArg(cfg.repo)
                   + L" --exe " + QuoteArg(cfg.exeName);
  if (!cfg.currentVersion.empty()) cmd += L" --current-version " + QuoteArg(cfg.currentVersion);
  if (cfg.waitPid != 0) cmd += L" --wait-pid " + std::to_wstring(cfg.waitPid);
  if (!cfg.assetUrl.empty()) cmd += L" --asset-url " + QuoteArg(cfg.assetUrl);
  if (!cfg.remoteVersion.empty()) cmd += L" --remote-version " + QuoteArg(cfg.remoteVersion);
  if (!cfg.proxyUrl.empty()) cmd += L" --proxy " + QuoteArg(cfg.proxyUrl);
  if (!cfg.sha256.empty()) cmd += L" --sha256 " + QuoteArg(cfg.sha256);
  if (!cfg.applyZip.empty()) cmd += L" --apply-zip " + QuoteArg(cfg.applyZip);
  if (!cfg.logFile.empty()) cmd += L" --log-file " + QuoteArg(cfg.logFile);
  if (cfg.silent) cmd += L" --silent";
  if (cfg.noRelaunch) cmd += L" --no-relaunch";
  if (cfg.force) cmd += L" --force";

  STARTUPINFOW si = {};
  si.cb = sizeof(si);
  PROCESS_INFORMATION pi = {};
  if (!CreateProcessW(nullptr, cmd.data(), nullptr, nullptr, FALSE,
                      0, nullptr, tempDir.c_str(), &si, &pi)) {
    return false;
  }
  CloseHandle(pi.hThread);
  CloseHandle(pi.hProcess);
  return true;
}

// ---------------------------------------------------------------------------
// Core Update Workflow
// ---------------------------------------------------------------------------
void PostProgress(AppUiState* ui, const std::wstring& status, int percent, const std::wstring& detail = L"") {
  if (!ui || !ui->hwnd) return;
  auto* payload = new ProgressPayload{status, percent, detail};
  PostMessageW(ui->hwnd, kMsgProgress, 0, reinterpret_cast<LPARAM>(payload));
}

void PostFinish(AppUiState* ui, DWORD code, const std::wstring& msg) {
  if (!ui || !ui->hwnd) return;
  auto* payload = new FinishPayload{code, msg};
  PostMessageW(ui->hwnd, kMsgFinished, 0, reinterpret_cast<LPARAM>(payload));
}

DWORD ExecuteUpdate(const Config& cfg, AppUiState* ui, const Logger& logger) {
  const std::atomic<bool>* cancelFlag = ui ? &ui->cancelRequested : nullptr;
  const std::wstring localVer = ReadLocalVersion(cfg);
  const fs::path tempRoot = GetTempUpdaterRoot();
  const DWORD tick = GetTickCount();

  std::wstring remoteTag = Trim(cfg.remoteVersion);
  std::wstring downloadUrl = cfg.assetUrl;
  if (remoteTag.empty() && !downloadUrl.empty()) {
    remoteTag = ExtractVersionFromAssetUrl(downloadUrl);
  }
  std::wstring expectedSha256 = cfg.sha256;
  std::uint64_t expectedSize = 0;

  logger.Log(L"Updater started: target=" + cfg.targetDir + L" current=" + localVer +
             (remoteTag.empty() ? L"" : (L" remote=" + remoteTag)) +
             (cfg.proxyUrl.empty() ? L"" : (L" proxy=" + cfg.proxyUrl)) +
             L" repo=" + cfg.repo);

  if (cfg.applyZip.empty()) {
    if (downloadUrl.empty()) {
      PostProgress(ui, L"Checking GitHub Releases...", -1, cfg.repo);
      ReleaseInfo rel;
      std::wstring err;
      std::wstring routeUsed;
      if (!FetchLatestRelease(cfg.repo, cfg.proxyUrl, routeUsed, rel, err, cancelFlag)) {
        logger.Log(L"Release check failed: " + err);
        PostFinish(ui, kExitError, err);
        return kExitError;
      }
      logger.Log(L"Release lookup succeeded via " + routeUsed + L": tag=" + rel.tagName);
      remoteTag = rel.tagName;
      if (!cfg.force && !IsNewerVersion(rel.tagName, localVer)) {
        logger.Log(L"Already up to date: local=" + localVer + L" remote=" + rel.tagName);
        PostFinish(ui, kExitUpToDate, L"Already up to date (" + localVer + L").");
        return kExitUpToDate;
      }
      if (!rel.hasAsset) {
        const std::wstring msg = L"No Windows release ZIP asset found for " + rel.tagName;
        logger.Log(msg);
        PostFinish(ui, kExitError, msg);
        return kExitError;
      }
      downloadUrl = rel.windowsAsset.downloadUrl;
      if (expectedSha256.empty()) expectedSha256 = rel.windowsAsset.sha256;
      expectedSize = rel.windowsAsset.sizeBytes;
    }

    if (!IsTrustedGitHubUrl(downloadUrl)) {
      const std::wstring msg = L"Refusing untrusted download URL: " + downloadUrl;
      logger.Log(msg);
      PostFinish(ui, kExitError, msg);
      return kExitError;
    }
  }

  fs::path zipPath;
  bool deleteZipAfter = false;
  if (!cfg.applyZip.empty()) {
    zipPath = fs::path(cfg.applyZip);
    std::error_code ec;
    if (!fs::exists(zipPath, ec)) {
      const std::wstring msg = L"Local update package not found: " + zipPath.wstring();
      logger.Log(msg);
      PostFinish(ui, kExitError, msg);
      return kExitError;
    }
  } else {
    zipPath = tempRoot / (L"update_" + std::to_wstring(tick) + L".zip");
    deleteZipAfter = true;
    PostProgress(ui,
                 remoteTag.empty() ? L"Downloading update..." : (L"Downloading " + remoteTag + L"..."),
                 0, L"0%");
    std::wstring err;
    std::wstring routeUsed;
    int lastPct = -1;
    ULONGLONG lastUiTick = 0;
    const bool ok = HttpDownloadFile(
        downloadUrl, zipPath, expectedSize, cfg.proxyUrl, routeUsed, err, cancelFlag,
        [&](std::uint64_t done, std::uint64_t total, double bytesPerSec, const std::wstring& route) {
          const ULONGLONG nowTick = GetTickCount64();
          if (total > 0) {
            const int pct = static_cast<int>(std::min<std::uint64_t>(100, (done * 100) / total));
            if (pct != lastPct || (nowTick - lastUiTick) >= 500) {
              lastPct = pct;
              lastUiTick = nowTick;
              const double mbDone = static_cast<double>(done) / (1024.0 * 1024.0);
              const double mbTotal = static_cast<double>(total) / (1024.0 * 1024.0);
              wchar_t detail[192] = {};
              if (bytesPerSec >= 1024.0 * 1024.0) {
                swprintf_s(detail, L"%d%% (%.1f / %.1f MB) · %.1f MB/s [%s]",
                           pct, mbDone, mbTotal, bytesPerSec / (1024.0 * 1024.0), route.c_str());
              } else {
                swprintf_s(detail, L"%d%% (%.1f / %.1f MB) · %.0f KB/s [%s]",
                           pct, mbDone, mbTotal, bytesPerSec / 1024.0, route.c_str());
              }
              PostProgress(ui,
                           remoteTag.empty() ? L"Downloading update..." : (L"Downloading " + remoteTag + L"..."),
                           pct, detail);
            }
          }
        });
    if (!ok) {
      std::error_code ec;
      fs::remove(zipPath, ec);
      const DWORD code = (cancelFlag && cancelFlag->load()) ? kExitCancelled : kExitError;
      logger.Log(L"Download failed: " + err);
      PostFinish(ui, code, err);
      return code;
    }
    logger.Log(L"Download completed via " + routeUsed);
  }

  if (!expectedSha256.empty()) {
    PostProgress(ui, L"Verifying SHA-256 checksum...", -1);
    std::wstring actual;
    std::wstring err;
    if (!ComputeFileSha256(zipPath, actual, err)) {
      logger.Log(L"SHA-256 compute failed: " + err);
      PostFinish(ui, kExitError, err);
      return kExitError;
    }
    if (ToLower(actual) != ToLower(expectedSha256)) {
      const std::wstring msg = L"SHA-256 verification failed!\nExpected: " +
                               expectedSha256 + L"\nActual: " + actual;
      logger.Log(msg);
      if (deleteZipAfter) {
        std::error_code ec;
        fs::remove(zipPath, ec);
      }
      PostFinish(ui, kExitError, msg);
      return kExitError;
    }
    logger.Log(L"SHA-256 verified: " + actual);
  }

  if (cancelFlag && cancelFlag->load()) {
    PostFinish(ui, kExitCancelled, L"Update cancelled.");
    return kExitCancelled;
  }

  const fs::path stageDir = tempRoot / (L"stage_" + std::to_wstring(tick));
  const fs::path backupDir = tempRoot / (L"backup_" + std::to_wstring(tick));
  PostProgress(ui, L"Extracting update package...", -1);
  std::wstring extractErr;
  if (!ExtractZipArchive(zipPath, stageDir, extractErr)) {
    logger.Log(extractErr);
    if (deleteZipAfter) {
      std::error_code ec;
      fs::remove(zipPath, ec);
    }
    PostFinish(ui, kExitError, extractErr);
    return kExitError;
  }

  const fs::path payloadRoot = ResolvePayloadRoot(stageDir);
  if (cfg.waitPid != 0) {
    PostProgress(ui, L"Waiting for application to exit...", -1);
    WaitForProcessExit(cfg.waitPid, 20000);
  }
  TerminateProcessesInsideDir(fs::path(cfg.targetDir), L"sing-box.exe");
  TerminateProcessesInsideDir(fs::path(cfg.targetDir), L"debug.exe");
  TerminateProcessesInsideDir(fs::path(cfg.targetDir), L"sin_box_updater.exe");

  PostProgress(ui, L"Installing update files...", -1);
  std::wstring copyErr;
  size_t updatedFiles = 0;
  if (!CopyDirectoryWithRetry(payloadRoot, fs::path(cfg.targetDir), backupDir, logger, updatedFiles, copyErr)) {
    logger.Log(copyErr);
    std::error_code ec;
    fs::remove_all(stageDir, ec);
    fs::remove_all(backupDir, ec);
    if (deleteZipAfter) fs::remove(zipPath, ec);
    PostFinish(ui, kExitError, copyErr);
    return kExitError;
  }

  if (!remoteTag.empty()) {
    WriteLocalVersion(fs::path(cfg.targetDir), remoteTag);
  }

  std::error_code ec;
  fs::remove_all(stageDir, ec);
  fs::remove_all(backupDir, ec);
  if (deleteZipAfter) fs::remove(zipPath, ec);

  if (!cfg.noRelaunch) {
    const fs::path appExe = fs::path(cfg.targetDir) / cfg.exeName;
    if (fs::exists(appExe, ec)) {
      PostProgress(ui, L"Restarting SingBox UI...", 100);
      ShellExecuteW(nullptr, L"open", appExe.c_str(), nullptr, cfg.targetDir.c_str(), SW_SHOWNORMAL);
    }
  }

  logger.Log(L"Update installed successfully.");
  PostFinish(ui, kExitUpToDate, L"Update completed successfully.");
  return kExitUpToDate;
}

// ---------------------------------------------------------------------------
// Native Win32 Progress Window
// ---------------------------------------------------------------------------
AppUiState* g_ui = nullptr;

LRESULT CALLBACK WndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
  switch (msg) {
    case WM_CREATE: {
      auto* ui = g_ui;
      ui->hwnd = hwnd;

      NONCLIENTMETRICSW ncm = {};
      ncm.cbSize = sizeof(ncm);
      if (SystemParametersInfoW(SPI_GETNONCLIENTMETRICS, sizeof(ncm), &ncm, 0)) {
        ui->font = CreateFontIndirectW(&ncm.lfMessageFont);
      } else {
        ui->font = CreateFontW(-14, 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
                               DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
                               CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
      }

      HWND iconCtrl = CreateWindowW(L"STATIC", nullptr, WS_CHILD | WS_VISIBLE | SS_ICON,
                                    20, 18, 32, 32, hwnd, nullptr, nullptr, nullptr);
      if (ui->icon) {
        SendMessageW(iconCtrl, STM_SETICON, reinterpret_cast<WPARAM>(ui->icon), 0);
      }

      ui->statusLabel = CreateWindowW(L"STATIC", L"Preparing updater...",
                                      WS_CHILD | WS_VISIBLE | SS_LEFT | SS_NOPREFIX,
                                      64, 20, 350, 22, hwnd, nullptr, nullptr, nullptr);
      ui->detailLabel = CreateWindowW(L"STATIC", L"",
                                      WS_CHILD | WS_VISIBLE | SS_LEFT | SS_NOPREFIX,
                                      64, 42, 350, 18, hwnd, nullptr, nullptr, nullptr);
      ui->progressBar = CreateWindowExW(0, PROGRESS_CLASSW, nullptr,
                                        WS_CHILD | WS_VISIBLE | PBS_MARQUEE,
                                        20, 72, 394, 20, hwnd, nullptr, nullptr, nullptr);
      SendMessageW(ui->progressBar, PBM_SETMARQUEE, TRUE, 30);

      ui->cancelBtn = CreateWindowW(L"BUTTON", L"Cancel",
                                    WS_CHILD | WS_VISIBLE | BS_PUSHBUTTON,
                                    326, 102, 88, 28, hwnd,
                                    reinterpret_cast<HMENU>(static_cast<INT_PTR>(kCtrlCancel)),
                                    nullptr, nullptr);

      for (HWND child : {ui->statusLabel, ui->detailLabel, ui->cancelBtn}) {
        SendMessageW(child, WM_SETFONT, reinterpret_cast<WPARAM>(ui->font), TRUE);
      }
      return 0;
    }

    case WM_COMMAND:
      if (LOWORD(wParam) == kCtrlCancel && g_ui && !g_ui->done.load()) {
        g_ui->cancelRequested.store(true);
        EnableWindow(g_ui->cancelBtn, FALSE);
        SetWindowTextW(g_ui->statusLabel, L"Cancelling...");
      }
      return 0;

    case kMsgProgress: {
      auto* p = reinterpret_cast<ProgressPayload*>(lParam);
      if (p && g_ui) {
        SetWindowTextW(g_ui->statusLabel, p->status.c_str());
        SetWindowTextW(g_ui->detailLabel, p->detail.c_str());
        const LONG_PTR style = GetWindowLongPtrW(g_ui->progressBar, GWL_STYLE);
        if (p->percent < 0) {
          if ((style & PBS_MARQUEE) == 0) {
            SetWindowLongPtrW(g_ui->progressBar, GWL_STYLE, style | PBS_MARQUEE);
            SendMessageW(g_ui->progressBar, PBM_SETMARQUEE, TRUE, 30);
          }
        } else {
          if ((style & PBS_MARQUEE) != 0) {
            SendMessageW(g_ui->progressBar, PBM_SETMARQUEE, FALSE, 0);
            SetWindowLongPtrW(g_ui->progressBar, GWL_STYLE, style & ~PBS_MARQUEE);
            SendMessageW(g_ui->progressBar, PBM_SETRANGE, 0, MAKELPARAM(0, 100));
          }
          SendMessageW(g_ui->progressBar, PBM_SETPOS, p->percent, 0);
        }
      }
      delete p;
      return 0;
    }

    case kMsgFinished: {
      auto* f = reinterpret_cast<FinishPayload*>(lParam);
      if (f && g_ui) {
        g_ui->done.store(true);
        g_ui->exitCode = f->exitCode;
        if (f->exitCode == kExitError && g_ui->showMessageOnError && !f->message.empty()) {
          MessageBoxW(hwnd, f->message.c_str(), L"SingBox UI Updater", MB_ICONERROR | MB_OK);
        } else if (f->exitCode == kExitUpToDate &&
                   f->message.find(L"Already up to date") == 0) {
          MessageBoxW(hwnd, f->message.c_str(), L"SingBox UI Updater", MB_ICONINFORMATION | MB_OK);
        }
      }
      delete f;
      DestroyWindow(hwnd);
      return 0;
    }

    case WM_CLOSE:
      if (g_ui && !g_ui->done.load()) {
        g_ui->cancelRequested.store(true);
        return 0;
      }
      DestroyWindow(hwnd);
      return 0;

    case WM_DESTROY:
      if (g_ui && g_ui->font) {
        DeleteObject(g_ui->font);
        g_ui->font = nullptr;
      }
      PostQuitMessage(0);
      return 0;

    default:
      return DefWindowProcW(hwnd, msg, wParam, lParam);
  }
}

}  // namespace

int WINAPI wWinMain(HINSTANCE hInstance, HINSTANCE, LPWSTR, int) {
  const Config cfg = ParseCommandLine();
  const Logger logger(cfg.logFile);

  if (cfg.checkOnly) {
    ReleaseInfo rel;
    std::wstring err;
    std::wstring routeUsed;
    const std::wstring localVer = ReadLocalVersion(cfg);
    if (!FetchLatestRelease(cfg.repo, cfg.proxyUrl, routeUsed, rel, err)) {
      WriteStdoutLine("status=error");
      WriteStdoutLine("error=" + WideToUtf8(err));
      return static_cast<int>(kExitError);
    }
    const bool hasUpdate = IsNewerVersion(rel.tagName, localVer);
    WriteStdoutLine(std::string("status=") + (hasUpdate ? "update_available" : "up_to_date"));
    WriteStdoutLine("current=" + WideToUtf8(localVer));
    WriteStdoutLine("version=" + WideToUtf8(rel.tagName));
    WriteStdoutLine("route=" + WideToUtf8(routeUsed));
    if (rel.hasAsset) {
      WriteStdoutLine("asset=" + WideToUtf8(rel.windowsAsset.name));
      WriteStdoutLine("url=" + WideToUtf8(rel.windowsAsset.downloadUrl));
      if (!rel.windowsAsset.sha256.empty()) {
        WriteStdoutLine("sha256=" + WideToUtf8(rel.windowsAsset.sha256));
      }
    }
    return static_cast<int>(hasUpdate ? kExitUpdateAvailable : kExitUpToDate);
  }

  if (MaybeRelocateAndRelaunch(cfg)) {
    return 0;
  }

  if (cfg.silent) {
    return static_cast<int>(ExecuteUpdate(cfg, nullptr, logger));
  }

  INITCOMMONCONTROLSEX icc = {};
  icc.dwSize = sizeof(icc);
  icc.dwICC = ICC_PROGRESS_CLASS;
  InitCommonControlsEx(&icc);

  AppUiState ui;
  ui.icon = LoadIconW(hInstance, MAKEINTRESOURCEW(101));
  g_ui = &ui;

  WNDCLASSW wc = {};
  wc.lpfnWndProc = WndProc;
  wc.hInstance = hInstance;
  wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
  wc.hbrBackground = reinterpret_cast<HBRUSH>(COLOR_WINDOW + 1);
  wc.hIcon = ui.icon;
  wc.lpszClassName = L"SinBoxUpdaterWndClass";
  RegisterClassW(&wc);

  const int width = 446;
  const int height = 176;
  const int x = (GetSystemMetrics(SM_CXSCREEN) - width) / 2;
  const int y = (GetSystemMetrics(SM_CYSCREEN) - height) / 2;

  HWND hwnd = CreateWindowExW(
      WS_EX_APPWINDOW,
      wc.lpszClassName,
      L"SingBox UI Auto Updater",
      WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX,
      x, y, width, height,
      nullptr, nullptr, hInstance, nullptr);

  if (!hwnd) {
    return static_cast<int>(ExecuteUpdate(cfg, nullptr, logger));
  }

  ShowWindow(hwnd, SW_SHOW);
  UpdateWindow(hwnd);

  std::thread worker([&cfg, &ui, &logger]() {
    ExecuteUpdate(cfg, &ui, logger);
  });

  MSG msg = {};
  while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
    TranslateMessage(&msg);
    DispatchMessageW(&msg);
  }

  if (worker.joinable()) worker.join();
  g_ui = nullptr;
  return static_cast<int>(ui.exitCode);
}
