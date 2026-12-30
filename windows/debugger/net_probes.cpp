#include <winsock2.h>
#include <ws2tcpip.h>
#include <windows.h>
#include <iphlpapi.h>
#include <icmpapi.h>
#include <winhttp.h>

#include "diagnostics.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <ctime>
#include <random>
#include <sstream>

namespace dbg {

namespace {

int ElapsedMs(const std::chrono::steady_clock::time_point& start) {
  return static_cast<int>(
      std::chrono::duration_cast<std::chrono::milliseconds>(
          std::chrono::steady_clock::now() - start)
          .count());
}

std::vector<uint8_t> BuildDnsQueryPacket(const std::string& domain, uint16_t txId) {
  std::vector<uint8_t> pkt;
  pkt.reserve(64);
  pkt.push_back(static_cast<uint8_t>((txId >> 8) & 0xFF));
  pkt.push_back(static_cast<uint8_t>(txId & 0xFF));
  pkt.push_back(0x01);  // RD=1
  pkt.push_back(0x00);
  pkt.push_back(0x00);
  pkt.push_back(0x01);  // QDCOUNT=1
  for (int i = 0; i < 6; ++i) pkt.push_back(0x00);

  size_t pos = 0;
  while (pos < domain.size()) {
    size_t dot = domain.find('.', pos);
    if (dot == std::string::npos) dot = domain.size();
    size_t len = dot - pos;
    if (len == 0 || len > 63) break;
    pkt.push_back(static_cast<uint8_t>(len));
    for (size_t i = pos; i < dot; ++i) {
      pkt.push_back(static_cast<uint8_t>(domain[i]));
    }
    pos = dot + 1;
  }
  pkt.push_back(0x00);  // root label
  pkt.push_back(0x00);
  pkt.push_back(0x01);  // QTYPE = A
  pkt.push_back(0x00);
  pkt.push_back(0x01);  // QCLASS = IN
  return pkt;
}

size_t SkipDnsName(const uint8_t* buf, size_t bufLen, size_t offset) {
  size_t pos = offset;
  while (pos < bufLen) {
    uint8_t b = buf[pos];
    if (b == 0) return pos + 1;
    if ((b & 0xC0) == 0xC0) return pos + 2;
    pos += static_cast<size_t>(b) + 1;
  }
  return bufLen;
}

bool SetNonBlocking(SOCKET s, bool nb) {
  u_long mode = nb ? 1 : 0;
  return ioctlsocket(s, FIONBIO, &mode) == 0;
}

bool ConnectWithTimeout(SOCKET s, const sockaddr* addr, int addrLen, int timeoutMs, int& outErr) {
  outErr = 0;
  SetNonBlocking(s, true);
  int r = connect(s, addr, addrLen);
  if (r == 0) {
    SetNonBlocking(s, false);
    return true;
  }
  int err = WSAGetLastError();
  if (err != WSAEWOULDBLOCK && err != WSAEINPROGRESS) {
    outErr = err;
    return false;
  }
  fd_set wfds;
  fd_set efds;
  FD_ZERO(&wfds);
  FD_ZERO(&efds);
  FD_SET(s, &wfds);
  FD_SET(s, &efds);
  timeval tv{};
  tv.tv_sec = timeoutMs / 1000;
  tv.tv_usec = (timeoutMs % 1000) * 1000;
  int sel = select(0, nullptr, &wfds, &efds, &tv);
  if (sel <= 0) {
    outErr = (sel == 0) ? WSAETIMEDOUT : WSAGetLastError();
    return false;
  }
  int soErr = 0;
  int soLen = sizeof(soErr);
  getsockopt(s, SOL_SOCKET, SO_ERROR, reinterpret_cast<char*>(&soErr), &soLen);
  if (soErr != 0) {
    outErr = soErr;
    return false;
  }
  SetNonBlocking(s, false);
  return true;
}

std::vector<uint8_t> BuildTlsClientHello(const std::string& sni) {
  std::vector<uint8_t> ext;
  // server_name extension (0x0000)
  size_t sniLen = sni.size();
  ext.push_back(0x00);
  ext.push_back(0x00);
  uint16_t extDataLen = static_cast<uint16_t>(sniLen + 5);
  ext.push_back(static_cast<uint8_t>((extDataLen >> 8) & 0xFF));
  ext.push_back(static_cast<uint8_t>(extDataLen & 0xFF));
  uint16_t listLen = static_cast<uint16_t>(sniLen + 3);
  ext.push_back(static_cast<uint8_t>((listLen >> 8) & 0xFF));
  ext.push_back(static_cast<uint8_t>(listLen & 0xFF));
  ext.push_back(0x00);  // host_name
  ext.push_back(static_cast<uint8_t>((sniLen >> 8) & 0xFF));
  ext.push_back(static_cast<uint8_t>(sniLen & 0xFF));
  for (char ch : sni) ext.push_back(static_cast<uint8_t>(ch));

  // supported_versions (0x002b): TLS 1.3 + TLS 1.2
  const uint8_t sv[] = {0x00, 0x2b, 0x00, 0x05, 0x04, 0x03, 0x04, 0x03, 0x03};
  ext.insert(ext.end(), std::begin(sv), std::end(sv));

  // supported_groups (0x000a): x25519, secp256r1
  const uint8_t sg[] = {0x00, 0x0a, 0x00, 0x06, 0x00, 0x04, 0x00, 0x1d, 0x00, 0x17};
  ext.insert(ext.end(), std::begin(sg), std::end(sg));

  // signature_algorithms (0x000d)
  const uint8_t sa[] = {
      0x00, 0x0d, 0x00, 0x08, 0x00, 0x06,
      0x04, 0x03, 0x08, 0x04, 0x04, 0x01};
  ext.insert(ext.end(), std::begin(sa), std::end(sa));

  // ec_point_formats (0x000b)
  const uint8_t pf[] = {0x00, 0x0b, 0x00, 0x02, 0x01, 0x00};
  ext.insert(ext.end(), std::begin(pf), std::end(pf));

  std::vector<uint8_t> ch;
  ch.push_back(0x03);
  ch.push_back(0x03);  // legacy TLS 1.2
  std::mt19937 rng(static_cast<unsigned int>(GetTickCount64()));
  for (int i = 0; i < 32; ++i) ch.push_back(static_cast<uint8_t>(rng() & 0xFF));
  ch.push_back(0x00);  // session_id len

  // cipher suites
  const uint8_t cs[] = {
      0x00, 0x0c,
      0x13, 0x01, 0x13, 0x02, 0x13, 0x03,
      0xc0, 0x2b, 0xc0, 0x2f, 0xc0, 0x2c};
  ch.insert(ch.end(), std::begin(cs), std::end(cs));
  ch.push_back(0x01);  // compression len
  ch.push_back(0x00);  // null compression
  ch.push_back(static_cast<uint8_t>((ext.size() >> 8) & 0xFF));
  ch.push_back(static_cast<uint8_t>(ext.size() & 0xFF));
  ch.insert(ch.end(), ext.begin(), ext.end());

  std::vector<uint8_t> hs;
  hs.push_back(0x01);  // ClientHello
  hs.push_back(static_cast<uint8_t>((ch.size() >> 16) & 0xFF));
  hs.push_back(static_cast<uint8_t>((ch.size() >> 8) & 0xFF));
  hs.push_back(static_cast<uint8_t>(ch.size() & 0xFF));
  hs.insert(hs.end(), ch.begin(), ch.end());

  std::vector<uint8_t> rec;
  rec.push_back(0x16);  // Handshake
  rec.push_back(0x03);
  rec.push_back(0x01);  // TLS 1.0 record header
  rec.push_back(static_cast<uint8_t>((hs.size() >> 8) & 0xFF));
  rec.push_back(static_cast<uint8_t>(hs.size() & 0xFF));
  rec.insert(rec.end(), hs.begin(), hs.end());
  return rec;
}

std::string ResolveIpv4First(const std::string& host) {
  in_addr testAddr{};
  if (InetPtonA(AF_INET, host.c_str(), &testAddr) == 1) return host;
  addrinfo hints{};
  hints.ai_family = AF_INET;
  addrinfo* res = nullptr;
  if (getaddrinfo(host.c_str(), nullptr, &hints, &res) != 0 || !res) {
    return "";
  }
  char ipBuf[INET_ADDRSTRLEN] = {};
  auto* sin = reinterpret_cast<sockaddr_in*>(res->ai_addr);
  InetNtopA(AF_INET, &sin->sin_addr, ipBuf, sizeof(ipBuf));
  freeaddrinfo(res);
  return std::string(ipBuf);
}

bool ParseHttpDateToUnix(const std::string& dateStr, int64_t& outUnix) {
  // Format: "Wed, 30 Dec 2026 05:21:33 GMT"
  static const char* kMonths[] = {
      "Jan", "Feb", "Mar", "Apr", "May", "Jun",
      "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"};
  char wday[16] = {};
  char mon[16] = {};
  int day = 0, year = 0, hour = 0, min = 0, sec = 0;
  if (sscanf(dateStr.c_str(), "%15[^,], %d %15s %d %d:%d:%d",
             wday, &day, mon, &year, &hour, &min, &sec) != 7) {
    return false;
  }
  int mIdx = -1;
  for (int i = 0; i < 12; ++i) {
    if (_stricmp(mon, kMonths[i]) == 0) {
      mIdx = i;
      break;
    }
  }
  if (mIdx < 0 || year < 1970) return false;
  tm t{};
  t.tm_year = year - 1900;
  t.tm_mon = mIdx;
  t.tm_mday = day;
  t.tm_hour = hour;
  t.tm_min = min;
  t.tm_sec = sec;
  outUnix = static_cast<int64_t>(_mkgmtime(&t));
  return outUnix > 0;
}

}  // namespace

std::string JsonEscape(const std::string& input) {
  std::string out;
  out.reserve(input.size() + 8);
  for (unsigned char c : input) {
    switch (c) {
      case '"': out += "\\\""; break;
      case '\\': out += "\\\\"; break;
      case '\b': out += "\\b"; break;
      case '\f': out += "\\f"; break;
      case '\n': out += "\\n"; break;
      case '\r': out += "\\r"; break;
      case '\t': out += "\\t"; break;
      default:
        if (c < 0x20) {
          char buf[8];
          snprintf(buf, sizeof(buf), "\\u%04x", c);
          out += buf;
        } else {
          out.push_back(static_cast<char>(c));
        }
    }
  }
  return out;
}

std::string QuoteJson(const std::string& input) {
  return "\"" + JsonEscape(input) + "\"";
}

std::string IsoTimestampUtc() {
  SYSTEMTIME st{};
  GetSystemTime(&st);
  char buf[64];
  snprintf(buf, sizeof(buf), "%04u-%02u-%02uT%02u:%02u:%02uZ",
           st.wYear, st.wMonth, st.wDay, st.wHour, st.wMinute, st.wSecond);
  return buf;
}

std::string Utf8FromWide(const std::wstring& w) {
  if (w.empty()) return {};
  int need = WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()),
                                 nullptr, 0, nullptr, nullptr);
  if (need <= 0) return {};
  std::string out(static_cast<size_t>(need), '\0');
  WideCharToMultiByte(CP_UTF8, 0, w.data(), static_cast<int>(w.size()),
                      out.data(), need, nullptr, nullptr);
  return out;
}

std::wstring WideFromUtf8(const std::string& s) {
  if (s.empty()) return {};
  int need = MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                                 nullptr, 0);
  if (need <= 0) return {};
  std::wstring out(static_cast<size_t>(need), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, s.data(), static_cast<int>(s.size()),
                      out.data(), need);
  return out;
}

DnsQueryResult QueryDnsUdpA(const std::string& domain, const std::string& dnsServerIp, int timeoutMs) {
  DnsQueryResult res;
  auto start = std::chrono::steady_clock::now();
  sockaddr_in dst{};
  dst.sin_family = AF_INET;
  dst.sin_port = htons(53);
  if (InetPtonA(AF_INET, dnsServerIp.c_str(), &dst.sin_addr) != 1) {
    res.error = "Invalid DNS server IP";
    return res;
  }
  SOCKET s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
  if (s == INVALID_SOCKET) {
    res.error = "socket() failed";
    return res;
  }
  DWORD tv = static_cast<DWORD>(timeoutMs);
  setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char*>(&tv), sizeof(tv));
  uint16_t txId = static_cast<uint16_t>(GetTickCount64() & 0xFFFF);
  auto pkt = BuildDnsQueryPacket(domain, txId);
  if (sendto(s, reinterpret_cast<const char*>(pkt.data()), static_cast<int>(pkt.size()), 0,
             reinterpret_cast<sockaddr*>(&dst), sizeof(dst)) == SOCKET_ERROR) {
    res.error = "sendto failed WSA " + std::to_string(WSAGetLastError());
    closesocket(s);
    return res;
  }
  uint8_t buf[1500];
  sockaddr_in from{};
  int fromLen = sizeof(from);
  int n = recvfrom(s, reinterpret_cast<char*>(buf), sizeof(buf), 0,
                   reinterpret_cast<sockaddr*>(&from), &fromLen);
  res.latencyMs = ElapsedMs(start);
  closesocket(s);
  if (n < 12) {
    res.error = (n == SOCKET_ERROR) ? ("timeout/WSA " + std::to_string(WSAGetLastError())) : "short DNS reply";
    return res;
  }
  uint16_t qdCount = static_cast<uint16_t>((buf[4] << 8) | buf[5]);
  uint16_t anCount = static_cast<uint16_t>((buf[6] << 8) | buf[7]);
  size_t off = 12;
  for (uint16_t i = 0; i < qdCount && off < static_cast<size_t>(n); ++i) {
    off = SkipDnsName(buf, static_cast<size_t>(n), off);
    off += 4;
  }
  for (uint16_t i = 0; i < anCount && off + 10 <= static_cast<size_t>(n); ++i) {
    off = SkipDnsName(buf, static_cast<size_t>(n), off);
    if (off + 10 > static_cast<size_t>(n)) break;
    uint16_t type = static_cast<uint16_t>((buf[off] << 8) | buf[off + 1]);
    uint16_t rdLen = static_cast<uint16_t>((buf[off + 8] << 8) | buf[off + 9]);
    off += 10;
    if (off + rdLen > static_cast<size_t>(n)) break;
    if (type == 1 && rdLen == 4) {
      char ipStr[INET_ADDRSTRLEN] = {};
      in_addr addr{};
      std::memcpy(&addr, buf + off, 4);
      InetNtopA(AF_INET, &addr, ipStr, sizeof(ipStr));
      res.ips.emplace_back(ipStr);
    }
    off += rdLen;
  }
  res.ok = !res.ips.empty();
  if (!res.ok) res.error = "No A records returned";
  return res;
}

std::vector<std::string> QuerySystemDnsA(const std::string& domain) {
  std::vector<std::string> ips;
  addrinfo hints{};
  hints.ai_family = AF_INET;
  hints.ai_socktype = SOCK_STREAM;
  addrinfo* res = nullptr;
  if (getaddrinfo(domain.c_str(), nullptr, &hints, &res) != 0 || !res) return ips;
  for (addrinfo* cur = res; cur != nullptr; cur = cur->ai_next) {
    auto* sin = reinterpret_cast<sockaddr_in*>(cur->ai_addr);
    char ipBuf[INET_ADDRSTRLEN] = {};
    InetNtopA(AF_INET, &sin->sin_addr, ipBuf, sizeof(ipBuf));
    std::string ip(ipBuf);
    if (std::find(ips.begin(), ips.end(), ip) == ips.end()) {
      ips.push_back(ip);
    }
  }
  freeaddrinfo(res);
  return ips;
}

TcpProbeResult ProbeTcpConnect(const std::string& host, int port, int timeoutMs) {
  TcpProbeResult out;
  auto start = std::chrono::steady_clock::now();
  std::string portStr = std::to_string(port);
  addrinfo hints{};
  hints.ai_family = AF_INET;
  hints.ai_socktype = SOCK_STREAM;
  addrinfo* res = nullptr;
  if (getaddrinfo(host.c_str(), portStr.c_str(), &hints, &res) != 0 || !res) {
    out.error = "DNS resolution failed";
    return out;
  }
  SOCKET s = socket(res->ai_family, res->ai_socktype, res->ai_protocol);
  if (s == INVALID_SOCKET) {
    freeaddrinfo(res);
    out.error = "socket() failed";
    return out;
  }
  int err = 0;
  bool ok = ConnectWithTimeout(s, res->ai_addr, static_cast<int>(res->ai_addrlen), timeoutMs, err);
  closesocket(s);
  freeaddrinfo(res);
  out.latencyMs = ElapsedMs(start);
  out.ok = ok;
  out.wsaError = err;
  if (!ok) out.error = "WSA error " + std::to_string(err);
  return out;
}

TcpProbeResult ProbeTcpConnectV6(const std::string& ipv6Literal, int port, int timeoutMs) {
  TcpProbeResult out;
  auto start = std::chrono::steady_clock::now();
  sockaddr_in6 dst{};
  dst.sin6_family = AF_INET6;
  dst.sin6_port = htons(static_cast<u_short>(port));
  if (InetPtonA(AF_INET6, ipv6Literal.c_str(), &dst.sin6_addr) != 1) {
    out.error = "Invalid IPv6 address";
    return out;
  }
  SOCKET s = socket(AF_INET6, SOCK_STREAM, IPPROTO_TCP);
  if (s == INVALID_SOCKET) {
    out.error = "socket() failed";
    return out;
  }
  int err = 0;
  bool ok = ConnectWithTimeout(s, reinterpret_cast<sockaddr*>(&dst), sizeof(dst), timeoutMs, err);
  closesocket(s);
  out.latencyMs = ElapsedMs(start);
  out.ok = ok;
  out.wsaError = err;
  if (!ok) out.error = "WSA error " + std::to_string(err);
  return out;
}

TcpProbeResult ProbeHttpConnectViaProxy(const std::string& proxyHost, int proxyPort,
                                        const std::string& targetHost, int targetPort,
                                        int timeoutMs) {
  TcpProbeResult out;
  auto start = std::chrono::steady_clock::now();
  sockaddr_in dst{};
  dst.sin_family = AF_INET;
  dst.sin_port = htons(static_cast<u_short>(proxyPort));
  if (InetPtonA(AF_INET, proxyHost.c_str(), &dst.sin_addr) != 1) {
    out.error = "Invalid proxy IP";
    return out;
  }
  SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if (s == INVALID_SOCKET) {
    out.error = "socket() failed";
    return out;
  }
  int err = 0;
  if (!ConnectWithTimeout(s, reinterpret_cast<sockaddr*>(&dst), sizeof(dst), 1500, err)) {
    closesocket(s);
    out.wsaError = err;
    out.error = "Proxy port unreachable (WSA " + std::to_string(err) + ")";
    return out;
  }
  DWORD tv = static_cast<DWORD>(timeoutMs);
  setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char*>(&tv), sizeof(tv));
  std::string req = "CONNECT " + targetHost + ":" + std::to_string(targetPort) +
                    " HTTP/1.1\r\nHost: " + targetHost + ":" + std::to_string(targetPort) +
                    "\r\n\r\n";
  send(s, req.c_str(), static_cast<int>(req.size()), 0);
  char buf[512] = {};
  int n = recv(s, buf, sizeof(buf) - 1, 0);
  closesocket(s);
  out.latencyMs = ElapsedMs(start);
  if (n > 0) {
    std::string resp(buf, static_cast<size_t>(n));
    if (resp.find(" 200 ") != std::string::npos) {
      out.ok = true;
      return out;
    }
    size_t nl = resp.find("\r\n");
    out.error = nl != std::string::npos ? resp.substr(0, nl) : resp;
    return out;
  }
  out.wsaError = WSAGetLastError();
  out.error = "Proxy CONNECT timed out/closed (WSA " + std::to_string(out.wsaError) + ")";
  return out;
}

QuicProbeResult ProbeQuicInitialUdp443(const std::string& host, int timeoutMs) {
  QuicProbeResult res;
  std::string ip = ResolveIpv4First(host);
  if (ip.empty()) {
    res.error = "Could not resolve IPv4 for " + host;
    return res;
  }
  sockaddr_in dst{};
  dst.sin_family = AF_INET;
  dst.sin_port = htons(443);
  InetPtonA(AF_INET, ip.c_str(), &dst.sin_addr);

  SOCKET s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
  if (s == INVALID_SOCKET) {
    res.error = "socket() failed";
    return res;
  }
  if (connect(s, reinterpret_cast<sockaddr*>(&dst), sizeof(dst)) == SOCKET_ERROR) {
    res.wsaError = WSAGetLastError();
    res.error = "connect() failed WSA " + std::to_string(res.wsaError);
    closesocket(s);
    return res;
  }

  // RFC 9000 QUIC v1 Initial Long Header packet padded to 1200 bytes.
  std::vector<uint8_t> pkt(1200, 0x00);
  pkt[0] = 0xC3;  // Long header, fixed bit, Initial (00)
  pkt[1] = 0x00;  // Version 1: 0x00000001
  pkt[2] = 0x00;
  pkt[3] = 0x00;
  pkt[4] = 0x01;
  pkt[5] = 0x08;  // DCID len = 8
  std::mt19937 rng(static_cast<unsigned int>(GetTickCount64()));
  for (int i = 0; i < 8; ++i) pkt[6 + i] = static_cast<uint8_t>(rng() & 0xFF);
  pkt[14] = 0x08;  // SCID len = 8
  for (int i = 0; i < 8; ++i) pkt[15 + i] = static_cast<uint8_t>(rng() & 0xFF);
  pkt[23] = 0x00;  // Token length = 0
  // Remaining Length encoded as 2-byte varint: 1200 - 26 = 1174 (0x4496)
  pkt[24] = 0x44;
  pkt[25] = 0x96;

  auto start = std::chrono::steady_clock::now();
  send(s, reinterpret_cast<const char*>(pkt.data()), static_cast<int>(pkt.size()), 0);

  fd_set rfds;
  FD_ZERO(&rfds);
  FD_SET(s, &rfds);
  timeval tv{};
  tv.tv_sec = timeoutMs / 1000;
  tv.tv_usec = (timeoutMs % 1000) * 1000;
  int sel = select(0, &rfds, nullptr, nullptr, &tv);
  res.latencyMs = ElapsedMs(start);
  if (sel > 0) {
    char buf[1500];
    int n = recv(s, buf, sizeof(buf), 0);
    if (n > 0) {
      res.responded = true;
      res.bytesReceived = n;
    } else {
      res.wsaError = WSAGetLastError();
      if (res.wsaError == WSAECONNRESET) {
        res.icmpUnreachable = true;
        res.error = "ICMP Port/Admin Unreachable (UDP 443 blocked)";
      } else {
        res.error = "recv WSA " + std::to_string(res.wsaError);
      }
    }
  } else {
    res.wsaError = WSAETIMEDOUT;
    res.error = "No UDP/443 response (timeout " + std::to_string(timeoutMs) + " ms)";
  }
  closesocket(s);
  return res;
}

NtpResult ProbeNtpClockSkew() {
  const char* kServers[] = {"ntp.aliyun.com", "time.cloudflare.com", "pool.ntp.org"};
  NtpResult out;
  for (const char* srv : kServers) {
    std::string ip = ResolveIpv4First(srv);
    if (ip.empty()) continue;
    sockaddr_in dst{};
    dst.sin_family = AF_INET;
    dst.sin_port = htons(123);
    InetPtonA(AF_INET, ip.c_str(), &dst.sin_addr);

    SOCKET s = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (s == INVALID_SOCKET) continue;
    DWORD tv = 2000;
    setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char*>(&tv), sizeof(tv));
    uint8_t req[48] = {};
    req[0] = 0x23;  // LI=0, VN=4, Mode=3 (client)
    auto start = std::chrono::steady_clock::now();
    sendto(s, reinterpret_cast<const char*>(req), sizeof(req), 0,
           reinterpret_cast<sockaddr*>(&dst), sizeof(dst));
    uint8_t resp[48] = {};
    sockaddr_in from{};
    int fromLen = sizeof(from);
    int n = recvfrom(s, reinterpret_cast<char*>(resp), sizeof(resp), 0,
                     reinterpret_cast<sockaddr*>(&from), &fromLen);
    int rtt = ElapsedMs(start);
    closesocket(s);
    if (n >= 48) {
      uint32_t txSec = (static_cast<uint32_t>(resp[40]) << 24) |
                       (static_cast<uint32_t>(resp[41]) << 16) |
                       (static_cast<uint32_t>(resp[42]) << 8) |
                       static_cast<uint32_t>(resp[43]);
      const uint32_t kNtpToUnix = 2208988800u;
      if (txSec > kNtpToUnix) {
        double serverUnix = static_cast<double>(txSec - kNtpToUnix);
        double localUnix = static_cast<double>(std::time(nullptr));
        out.ok = true;
        out.source = srv;
        out.skewSeconds = localUnix - serverUnix;
        out.latencyMs = rtt;
        return out;
      }
    }
  }

  // HTTPS Date header fallback (works when ISP blocks UDP 123)
  auto httpRes = WinHttpGetDateHeader(L"www.cloudflare.com", 3000);
  if (httpRes.ok && !httpRes.dateHeader.empty()) {
    int64_t serverUnix = 0;
    if (ParseHttpDateToUnix(httpRes.dateHeader, serverUnix)) {
      out.ok = true;
      out.source = "https://www.cloudflare.com (Date header)";
      out.skewSeconds = static_cast<double>(std::time(nullptr)) - static_cast<double>(serverUnix);
      out.latencyMs = httpRes.latencyMs;
      return out;
    }
  }
  out.error = "All NTP/HTTPS time probes failed";
  return out;
}

std::vector<MtuProbeStep> ProbePathMtuDf(const std::string& targetIpv4) {
  std::vector<MtuProbeStep> steps;
  in_addr dst{};
  if (InetPtonA(AF_INET, targetIpv4.c_str(), &dst) != 1) return steps;
  HANDLE hIcmp = IcmpCreateFile();
  if (hIcmp == INVALID_HANDLE_VALUE) return steps;

  const int kMtus[] = {1500, 1428, 1380, 1280};
  for (int mtu : kMtus) {
    int payloadSize = mtu - 28;  // 20 IP + 8 ICMP
    std::vector<uint8_t> sendBuf(static_cast<size_t>(payloadSize), 'A');
    DWORD replySize = sizeof(ICMP_ECHO_REPLY) + static_cast<DWORD>(payloadSize) + 64;
    std::vector<uint8_t> replyBuf(replySize, 0);
    IP_OPTION_INFORMATION opts{};
    opts.Ttl = 64;
    opts.Flags = IP_FLAG_DF;

    DWORD ret = IcmpSendEcho(hIcmp, dst.S_un.S_addr, sendBuf.data(),
                             static_cast<WORD>(payloadSize), &opts,
                             replyBuf.data(), replySize, 1500);
    MtuProbeStep step;
    step.ipMtu = mtu;
    step.payloadSize = payloadSize;
    if (ret > 0) {
      auto* rep = reinterpret_cast<ICMP_ECHO_REPLY*>(replyBuf.data());
      step.status = rep->Status;
      step.rttMs = static_cast<int>(rep->RoundTripTime);
      step.ok = (rep->Status == IP_SUCCESS);
    } else {
      step.status = GetLastError();
      step.ok = false;
    }
    steps.push_back(step);
  }
  IcmpCloseHandle(hIcmp);
  return steps;
}

TlsSniResult ProbeTlsSniClientHello(const std::string& host, int port, int timeoutMs) {
  TlsSniResult out;
  std::string portStr = std::to_string(port);
  addrinfo hints{};
  hints.ai_family = AF_INET;
  hints.ai_socktype = SOCK_STREAM;
  addrinfo* res = nullptr;
  if (getaddrinfo(host.c_str(), portStr.c_str(), &hints, &res) != 0 || !res) {
    out.detail = "DNS resolution failed";
    return out;
  }
  SOCKET s = socket(res->ai_family, res->ai_socktype, res->ai_protocol);
  if (s == INVALID_SOCKET) {
    freeaddrinfo(res);
    out.detail = "socket() failed";
    return out;
  }
  auto start = std::chrono::steady_clock::now();
  int err = 0;
  if (!ConnectWithTimeout(s, res->ai_addr, static_cast<int>(res->ai_addrlen), timeoutMs, err)) {
    freeaddrinfo(res);
    closesocket(s);
    out.latencyMs = ElapsedMs(start);
    out.wsaError = err;
    out.detail = "TCP connect failed (WSA " + std::to_string(err) + ")";
    return out;
  }
  freeaddrinfo(res);
  out.tcpConnected = true;

  DWORD tv = static_cast<DWORD>(timeoutMs);
  setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char*>(&tv), sizeof(tv));
  auto ch = BuildTlsClientHello(host);
  send(s, reinterpret_cast<const char*>(ch.data()), static_cast<int>(ch.size()), 0);
  uint8_t buf[256] = {};
  int n = recv(s, reinterpret_cast<char*>(buf), sizeof(buf), 0);
  out.latencyMs = ElapsedMs(start);
  if (n >= 2 && buf[0] == 0x16 && buf[1] == 0x03) {
    out.gotServerHello = true;
    out.detail = "TLS ServerHello received";
  } else if (n == SOCKET_ERROR) {
    out.wsaError = WSAGetLastError();
    if (out.wsaError == WSAECONNRESET) {
      out.rstReset = true;
      out.detail = "TCP RST right after SNI ClientHello (possible DPI/GFW reset)";
    } else if (out.wsaError == WSAETIMEDOUT) {
      out.detail = "TLS handshake timed out after ClientHello";
    } else {
      out.detail = "recv error WSA " + std::to_string(out.wsaError);
    }
  } else if (n == 0) {
    out.detail = "Connection closed by peer after ClientHello";
  } else {
    out.detail = "Unexpected response bytes (" + std::to_string(n) + ")";
  }
  closesocket(s);
  return out;
}

HttpResponse HttpGetLocal(const std::string& host, int port, const std::string& path, int timeoutMs) {
  HttpResponse out;
  auto start = std::chrono::steady_clock::now();
  sockaddr_in dst{};
  dst.sin_family = AF_INET;
  dst.sin_port = htons(static_cast<u_short>(port));
  if (InetPtonA(AF_INET, host.c_str(), &dst.sin_addr) != 1) {
    out.error = "Invalid host IP";
    return out;
  }
  SOCKET s = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
  if (s == INVALID_SOCKET) {
    out.error = "socket() failed";
    return out;
  }
  int err = 0;
  if (!ConnectWithTimeout(s, reinterpret_cast<sockaddr*>(&dst), sizeof(dst), timeoutMs, err)) {
    closesocket(s);
    out.error = "connect failed WSA " + std::to_string(err);
    return out;
  }
  DWORD tv = static_cast<DWORD>(timeoutMs);
  setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char*>(&tv), sizeof(tv));
  std::string req = "GET " + path + " HTTP/1.1\r\nHost: " + host + ":" + std::to_string(port) +
                    "\r\nConnection: close\r\n\r\n";
  send(s, req.c_str(), static_cast<int>(req.size()), 0);
  std::string raw;
  char buf[4096];
  int n;
  while ((n = recv(s, buf, sizeof(buf), 0)) > 0) {
    raw.append(buf, static_cast<size_t>(n));
    if (raw.size() > 512 * 1024) break;
  }
  closesocket(s);
  out.latencyMs = ElapsedMs(start);
  if (raw.empty()) {
    out.error = "Empty HTTP response";
    return out;
  }
  size_t sp = raw.find(' ');
  if (sp != std::string::npos) {
    out.statusCode = std::atoi(raw.c_str() + sp + 1);
  }
  size_t hdrEnd = raw.find("\r\n\r\n");
  if (hdrEnd != std::string::npos) {
    out.body = raw.substr(hdrEnd + 4);
  }
  out.ok = out.statusCode >= 200 && out.statusCode < 400;
  return out;
}

HttpResponse WinHttpGetDateHeader(const std::wstring& host, int timeoutMs) {
  HttpResponse out;
  auto start = std::chrono::steady_clock::now();
  HINTERNET hSession = WinHttpOpen(L"SinBoxDebug/1.3", WINHTTP_ACCESS_TYPE_DEFAULT_PROXY,
                                   WINHTTP_NO_PROXY_NAME, WINHTTP_NO_PROXY_BYPASS, 0);
  if (!hSession) {
    out.error = "WinHttpOpen failed";
    return out;
  }
  WinHttpSetTimeouts(hSession, timeoutMs, timeoutMs, timeoutMs, timeoutMs);
  HINTERNET hConn = WinHttpConnect(hSession, host.c_str(), INTERNET_DEFAULT_HTTPS_PORT, 0);
  if (!hConn) {
    WinHttpCloseHandle(hSession);
    out.error = "WinHttpConnect failed";
    return out;
  }
  HINTERNET hReq = WinHttpOpenRequest(hConn, L"HEAD", L"/", nullptr, WINHTTP_NO_REFERER,
                                      WINHTTP_DEFAULT_ACCEPT_TYPES, WINHTTP_FLAG_SECURE);
  if (hReq && WinHttpSendRequest(hReq, WINHTTP_NO_ADDITIONAL_HEADERS, 0,
                                 WINHTTP_NO_REQUEST_DATA, 0, 0, 0) &&
      WinHttpReceiveResponse(hReq, nullptr)) {
    DWORD size = 0;
    WinHttpQueryHeaders(hReq, WINHTTP_QUERY_DATE, WINHTTP_HEADER_NAME_BY_INDEX,
                        nullptr, &size, WINHTTP_NO_HEADER_INDEX);
    if (size > 0) {
      std::wstring val(size / sizeof(wchar_t), L'\0');
      if (WinHttpQueryHeaders(hReq, WINHTTP_QUERY_DATE, WINHTTP_HEADER_NAME_BY_INDEX,
                              val.data(), &size, WINHTTP_NO_HEADER_INDEX)) {
        while (!val.empty() && val.back() == L'\0') val.pop_back();
        out.dateHeader = Utf8FromWide(val);
        out.ok = true;
        out.statusCode = 200;
      }
    }
  }
  if (hReq) WinHttpCloseHandle(hReq);
  WinHttpCloseHandle(hConn);
  WinHttpCloseHandle(hSession);
  out.latencyMs = ElapsedMs(start);
  return out;
}

}  // namespace dbg
