#include <winsock2.h>
#include <windows.h>

#include "diagnostics.h"

#include <cstdio>
#include <cstdlib>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

namespace fs = std::filesystem;

namespace {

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

void PrintUsage() {
  printf(
      "SingBox UI Network & VPN Debugger (debug.exe v1.3.0)\n"
      "Usage:\n"
      "  debug.exe [--cli] [--json] [--out <file>] [--checks <all|id1,id2>]\n"
      "            [--mixed-port 10808] [--clash-port 9090] [--config <path>]\n"
      "            [--cn-domain www.baidu.com] [--overseas-domain github.com] [--quic-host 1.1.1.1]\n"
      "  debug.exe --serve [--port 17890] [--open]\n"
      "  debug.exe --catalog\n");
}

}  // namespace

int main(int argc, char* argv[]) {
  SetConsoleOutputCP(CP_UTF8);
  WSADATA wsa{};
  if (WSAStartup(MAKEWORD(2, 2), &wsa) != 0) {
    fprintf(stderr, "WSAStartup failed.\n");
    return 1;
  }

  dbg::DebugOptions opts;
  bool modeJson = false;
  bool modeServe = false;
  bool modeCatalog = false;
  bool openBrowser = false;
  int servePort = 17890;
  std::string outPath;

  for (int i = 1; i < argc; ++i) {
    std::string arg = argv[i];
    if (arg == "--help" || arg == "-h") {
      PrintUsage();
      WSACleanup();
      return 0;
    } else if (arg == "--json") {
      modeJson = true;
    } else if (arg == "--cli") {
      modeJson = false;
    } else if (arg == "--serve") {
      modeServe = true;
    } else if (arg == "--open") {
      openBrowser = true;
    } else if (arg == "--catalog") {
      modeCatalog = true;
    } else if (arg == "--port" && i + 1 < argc) {
      servePort = std::atoi(argv[++i]);
    } else if (arg == "--out" && i + 1 < argc) {
      outPath = argv[++i];
    } else if (arg == "--checks" && i + 1 < argc) {
      opts.checks = SplitCsv(argv[++i]);
    } else if (arg == "--mixed-port" && i + 1 < argc) {
      opts.mixedPort = std::atoi(argv[++i]);
    } else if (arg == "--clash-port" && i + 1 < argc) {
      opts.clashPort = std::atoi(argv[++i]);
    } else if (arg == "--config" && i + 1 < argc) {
      opts.configPath = argv[++i];
    } else if (arg == "--quic-host" && i + 1 < argc) {
      opts.quicHost = argv[++i];
    } else if (arg == "--cn-domain" && i + 1 < argc) {
      opts.cnDomain = argv[++i];
    } else if (arg == "--overseas-domain" && i + 1 < argc) {
      opts.overseasDomain = argv[++i];
    }
  }

  int exitCode = 0;
  if (modeCatalog) {
    std::string json = dbg::BuildCatalogJson();
    if (!outPath.empty()) {
      std::ofstream ofs(fs::path(dbg::WideFromUtf8(outPath)), std::ios::binary);
      ofs << json;
    } else {
      std::cout << json << std::endl;
    }
  } else if (modeServe) {
    exitCode = dbg::RunHttpServer(servePort, openBrowser, opts);
  } else {
    auto env = dbg::CollectEnvSnapshot(opts);
    auto results = dbg::RunDiagnostics(opts, env);
    if (modeJson || !outPath.empty()) {
      std::string json = dbg::BuildReportJson(opts, env, results);
      if (!outPath.empty()) {
        std::ofstream ofs(fs::path(dbg::WideFromUtf8(outPath)), std::ios::binary);
        ofs << json;
      } else {
        std::cout << json << std::endl;
      }
    } else {
      dbg::PrintCliReport(env, results);
    }
  }

  WSACleanup();
  return exitCode;
}
