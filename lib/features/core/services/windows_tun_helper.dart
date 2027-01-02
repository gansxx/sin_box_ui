import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Snapshot of competing Windows VPN / TUN adapters, occupied local ports, and
/// rival system proxy settings detected before starting sing-box.
class WindowsVpnConflictReport {
  const WindowsVpnConflictReport({
    this.blockingTunAdapters = const [],
    this.warningTunAdapters = const [],
    this.occupiedPorts = const {},
    this.rivalSystemProxy,
  });

  final List<String> blockingTunAdapters;
  final List<String> warningTunAdapters;
  final Map<int, String> occupiedPorts;
  final String? rivalSystemProxy;

  bool get hasBlockingIssue =>
      occupiedPorts.isNotEmpty || blockingTunAdapters.isNotEmpty;
}

/// Utilities for Windows TUN mode (Wintun presence, admin elevation check,
/// multi-VPN conflict inspection, graceful CTRL_C teardown, orphan cleanup,
/// and elevated PowerShell supervisor script generation).
class WindowsTunHelper {
  const WindowsTunHelper._();

  static const Set<String> _splitRoutePrefixes = {
    '0.0.0.0/0',
    '0.0.0.0/1',
    '0.0.0.0/2',
    '64.0.0.0/2',
    '128.0.0.0/1',
    '128.0.0.0/2',
    '192.0.0.0/2',
  };

  static bool? _cachedAdmin;

  static Future<bool> isRunningAsAdmin({bool refresh = false}) async {
    if (!Platform.isWindows) return false;
    if (!refresh && _cachedAdmin != null) return _cachedAdmin!;
    try {
      final result = await Process.run('net', ['session']);
      _cachedAdmin = result.exitCode == 0;
    } catch (_) {
      _cachedAdmin = false;
    }
    return _cachedAdmin!;
  }

  static Future<bool> hasWintunDll(String singBoxBinPath) async {
    if (!Platform.isWindows) return false;
    final candidates = <String>[
      p.join(p.dirname(singBoxBinPath), 'wintun.dll'),
      p.join(p.dirname(Platform.resolvedExecutable), 'wintun.dll'),
      p.join(Directory.current.path, 'assets', 'bin', 'windows', 'wintun.dll'),
    ];
    for (final candidate in candidates) {
      if (await File(candidate).exists()) {
        return true;
      }
    }
    return false;
  }

  static String _psEscape(String value) => value.replaceAll("'", "''");

  /// Builds the outer PowerShell command that launches the elevated
  /// supervisor script via UAC while preserving double quotes around
  /// paths containing spaces or Unicode characters.
  static String buildElevatedLaunchCommand(String scriptPath) {
    final escaped = _psEscape(scriptPath);
    return "Start-Process -FilePath 'powershell.exe' -Verb RunAs -WindowStyle Hidden -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File \"$escaped\"'";
  }

  /// Classifies an active network adapter relative to our own TUN interface.
  /// Returns `'blocking'`, `'warning'`, or `'ignore'`.
  static String classifyTunAdapter({
    required String name,
    required String description,
    required List<String> routes,
    required String ownTunInterfaceName,
  }) {
    final lowerName = name.trim().toLowerCase();
    final lowerDesc = description.trim().toLowerCase();
    final lowerOwn = ownTunInterfaceName.trim().toLowerCase();
    final combined = '$lowerName $lowerDesc';

    if (lowerOwn.isNotEmpty && lowerName == lowerOwn) {
      return 'ignore';
    }
    for (final skip in const [
      'tailscale',
      'vethernet',
      'loopback',
      'teredo',
      'isatap',
      'bluetooth',
      'hyper-v',
      'virtualbox',
    ]) {
      if (combined.contains(skip)) {
        return 'ignore';
      }
    }

    for (final rival in const [
      'singbox_tun',
      'sing-tun',
      'clash',
      'mihomo',
      'meta tunnel',
      'flclash',
      'hiddify',
      'nekobox',
      'nekoray',
      'v2ray',
    ]) {
      if (combined.contains(rival)) {
        return 'blocking';
      }
    }

    final isTunLike = combined.contains('tun') ||
        combined.contains('wintun') ||
        combined.contains('wireguard');
    if (isTunLike) {
      final hasSplitRoute = routes.any(
        (r) => _splitRoutePrefixes.contains(r.trim()),
      );
      if (hasSplitRoute) {
        return 'warning';
      }
    }
    return 'ignore';
  }

  /// Inspects occupied local ports, competing active VPN/TUN adapters, and
  /// rival Windows system proxy settings prior to starting sing-box.
  static Future<WindowsVpnConflictReport> inspectVpnConflicts({
    required int mixedPort,
    required int clashApiPort,
    required String ownTunInterfaceName,
    required bool checkTunAdapters,
  }) async {
    if (!Platform.isWindows) return const WindowsVpnConflictReport();
    final script = '''
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new(\$false)
\$ErrorActionPreference = 'SilentlyContinue'
\$ports = @{}
foreach (\$pt in @($mixedPort, $clashApiPort)) {
  if (\$pt -le 0) { continue }
  \$conns = Get-NetTCPConnection -LocalPort \$pt -State Listen -ErrorAction SilentlyContinue
  foreach (\$c in \$conns) {
    \$pn = (Get-Process -Id \$c.OwningProcess -ErrorAction SilentlyContinue).ProcessName
    if (-not \$pn) { \$pn = 'unknown' }
    \$ports["\$pt"] = "\$pn (PID \$(\$c.OwningProcess))"
  }
}
\$adapters = @()
if (\$${checkTunAdapters ? 'true' : 'false'}) {
  \$allRoutes = Get-NetRoute -AddressFamily IPv4 -ErrorAction SilentlyContinue
  \$up = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object { \$_.Status -eq 'Up' }
  foreach (\$a in \$up) {
    \$rts = @(\$allRoutes | Where-Object { \$_.InterfaceIndex -eq \$a.ifIndex } | Select-Object -ExpandProperty DestinationPrefix)
    \$adapters += @{
      name = \$a.Name
      description = \$a.InterfaceDescription
      routes = \$rts
    }
  }
}
\$inet = Get-ItemProperty -Path 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings' -ErrorAction SilentlyContinue
\$proxyEnable = if (\$inet -and \$inet.ProxyEnable -eq 1) { \$true } else { \$false }
\$proxyServer = if (\$inet -and \$inet.ProxyServer) { [string]\$inet.ProxyServer } else { '' }
@{
  ports = \$ports
  adapters = \$adapters
  proxyEnable = \$proxyEnable
  proxyServer = \$proxyServer
} | ConvertTo-Json -Depth 5 -Compress
''';

    try {
      final res = await Process.run(
        'powershell.exe',
        ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', script],
        stdoutEncoding: const Utf8Codec(allowMalformed: true),
        stderrEncoding: const Utf8Codec(allowMalformed: true),
      ).timeout(const Duration(seconds: 5));
      if (res.exitCode != 0) return const WindowsVpnConflictReport();
      final raw = res.stdout.toString().trim();
      final start = raw.indexOf('{');
      if (start < 0) return const WindowsVpnConflictReport();
      final map = jsonDecode(raw.substring(start)) as Map<String, dynamic>;

      final occupied = <int, String>{};
      final portsRaw = map['ports'];
      if (portsRaw is Map) {
        for (final entry in portsRaw.entries) {
          final port = int.tryParse(entry.key.toString());
          if (port != null) {
            occupied[port] = entry.value.toString();
          }
        }
      }

      final blocking = <String>[];
      final warning = <String>[];
      final adaptersRaw = map['adapters'];
      if (checkTunAdapters && adaptersRaw is List) {
        for (final item in adaptersRaw) {
          if (item is! Map) continue;
          final name = (item['name'] ?? '').toString();
          final desc = (item['description'] ?? '').toString();
          final routes = (item['routes'] as List? ?? const [])
              .map((e) => e.toString())
              .toList();
          final kind = classifyTunAdapter(
            name: name,
            description: desc,
            routes: routes,
            ownTunInterfaceName: ownTunInterfaceName,
          );
          final label = desc.isNotEmpty && desc != name ? '$name ($desc)' : name;
          if (kind == 'blocking') {
            blocking.add(label);
          } else if (kind == 'warning') {
            warning.add(label);
          }
        }
      }

      String? rivalProxy;
      final proxyEnable = map['proxyEnable'] == true;
      final proxyServer = (map['proxyServer'] ?? '').toString().trim();
      if (proxyEnable &&
          proxyServer.isNotEmpty &&
          proxyServer != '127.0.0.1:$mixedPort' &&
          proxyServer != 'localhost:$mixedPort') {
        rivalProxy = proxyServer;
      }

      return WindowsVpnConflictReport(
        blockingTunAdapters: blocking,
        warningTunAdapters: warning,
        occupiedPorts: occupied,
        rivalSystemProxy: rivalProxy,
      );
    } catch (_) {
      return const WindowsVpnConflictReport();
    }
  }

  /// Sends a soft termination signal (`taskkill /PID` without `/F`), then
  /// `CTRL_BREAK_EVENT` via an isolated child PowerShell process so
  /// sing-box/sing-tun can cleanly remove its Wintun adapter, split routes,
  /// and DNS settings before falling back to force kill.
  /// Also removes any leftover routes strictly scoped to [tunInterfaceName].
  static Future<bool> stopProcessGracefully(
    int targetPid, {
    String? tunInterfaceName,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    if (!Platform.isWindows || targetPid <= 0) return false;
    final waitMs = timeout.inMilliseconds.clamp(500, 10000);
    final escapedIf = _psEscape(tunInterfaceName?.trim() ?? '');
    final script = '''
\$ErrorActionPreference = 'SilentlyContinue'
\$targetPid = $targetPid
\$waitMs = $waitMs
\$tunIf = '$escapedIf'
\$p = Get-Process -Id \$targetPid -ErrorAction SilentlyContinue
if (\$p -ne \$null) {
  & taskkill.exe /PID \$targetPid 2>\$null | Out-Null
  try { \$null = \$p.WaitForExit(1000) } catch {}
  if (-not \$p.HasExited) {
    try {
      Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class Win32CtrlHelper {
  public delegate bool HandlerRoutine(uint ctrlType);
  [DllImport("kernel32.dll", SetLastError = true)] public static extern bool FreeConsole();
  [DllImport("kernel32.dll", SetLastError = true)] public static extern bool AttachConsole(uint dwProcessId);
  [DllImport("kernel32.dll", SetLastError = true)] public static extern bool SetConsoleCtrlHandler(HandlerRoutine handler, bool add);
  [DllImport("kernel32.dll", SetLastError = true)] public static extern bool GenerateConsoleCtrlEvent(uint dwCtrlEvent, uint dwProcessGroupId);
  private static bool IgnoreHandler(uint ctrlType) { return true; }
  private static readonly HandlerRoutine _keepAlive = IgnoreHandler;
  public static bool SendCtrlBreak(uint pid) {
    FreeConsole();
    if (!AttachConsole(pid)) return false;
    SetConsoleCtrlHandler(_keepAlive, true);
    bool sent = GenerateConsoleCtrlEvent(1, 0);
    System.Threading.Thread.Sleep(150);
    FreeConsole();
    return sent;
  }
}
"@ -ErrorAction Stop
      [void][Win32CtrlHelper]::SendCtrlBreak([uint32]\$targetPid)
    } catch {}
    try { \$null = \$p.WaitForExit(\$waitMs) } catch {}
  }
  if (-not \$p.HasExited) {
    Stop-Process -Id \$targetPid -Force -ErrorAction SilentlyContinue
    try { \$null = \$p.WaitForExit(1000) } catch {}
  }
}
if (\$tunIf) {
  Get-NetRoute -InterfaceAlias \$tunIf -ErrorAction SilentlyContinue | Remove-NetRoute -Confirm:\$false -ErrorAction SilentlyContinue
}
Write-Output 'STOP_DONE'
''';

    try {
      final res = await Process.run(
        'powershell.exe',
        ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', script],
        stdoutEncoding: const Utf8Codec(allowMalformed: true),
        stderrEncoding: const Utf8Codec(allowMalformed: true),
      ).timeout(timeout + const Duration(seconds: 4));
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  /// Cleans up orphaned `sing-box.exe` processes launched strictly from
  /// [singBoxBinPath] (or recorded in [pidFilePath]), never touching other VPN
  /// clients such as v2rayN or Hiddify.
  static Future<void> cleanupStaleOwnSingBox({
    required String singBoxBinPath,
    String? pidFilePath,
    String? tunInterfaceName,
  }) async {
    if (!Platform.isWindows) return;
    final escapedBin = _psEscape(singBoxBinPath);
    final escapedPid = _psEscape(pidFilePath ?? '');
    final findScript = '''
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new(\$false)
\$ErrorActionPreference = 'SilentlyContinue'
\$pids = New-Object System.Collections.Generic.HashSet[int]
if ('$escapedPid' -and (Test-Path -LiteralPath '$escapedPid')) {
  \$raw = (Get-Content -LiteralPath '$escapedPid' -Raw -ErrorAction SilentlyContinue)
  if (\$raw -and (\$raw.Trim() -match '^\\d+\$')) {
    \$cand = [int]\$raw.Trim()
    \$cp = Get-CimInstance Win32_Process -Filter "ProcessId=\$cand" -ErrorAction SilentlyContinue
    if (\$cp -and \$cp.ExecutablePath -and (\$cp.ExecutablePath -ieq '$escapedBin')) {
      [void]\$pids.Add(\$cand)
    }
  }
}
Get-CimInstance Win32_Process -Filter "Name='sing-box.exe'" -ErrorAction SilentlyContinue | ForEach-Object {
  if (\$_.ExecutablePath -and (\$_.ExecutablePath -ieq '$escapedBin')) {
    [void]\$pids.Add([int]\$_.ProcessId)
  }
}
\$pids | ForEach-Object { Write-Output \$_ }
''';

    try {
      final res = await Process.run(
        'powershell.exe',
        ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', findScript],
        stdoutEncoding: const Utf8Codec(allowMalformed: true),
        stderrEncoding: const Utf8Codec(allowMalformed: true),
      ).timeout(const Duration(seconds: 5));
      if (res.exitCode != 0) return;
      for (final line in const LineSplitter().convert(res.stdout.toString())) {
        final pid = int.tryParse(line.trim());
        if (pid != null && pid > 0) {
          await stopProcessGracefully(
            pid,
            tunInterfaceName: tunInterfaceName,
            timeout: const Duration(milliseconds: 2500),
          );
        }
      }
      if (pidFilePath != null && pidFilePath.isNotEmpty) {
        final pf = File(pidFilePath);
        if (await pf.exists()) {
          try {
            await pf.delete();
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  static Future<void> relaunchAsAdmin() async {
    if (!Platform.isWindows) return;
    final exePath = Platform.resolvedExecutable;
    final res = await Process.run(
      'powershell',
      [
        '-NoProfile',
        '-ExecutionPolicy',
        'Bypass',
        '-Command',
        "Start-Process -FilePath '${_psEscape(exePath)}' -Verb RunAs",
      ],
      stdoutEncoding: const Utf8Codec(allowMalformed: true),
      stderrEncoding: const Utf8Codec(allowMalformed: true),
    );
    if (res.exitCode != 0) {
      final err = '${res.stderr}\n${res.stdout}'.trim();
      throw StateError(err.isEmpty ? 'UAC elevation cancelled or failed' : err);
    }
    exit(0);
  }

  /// Writes a supervisor PowerShell script intended to run elevated via UAC.
  /// It starts sing-box with redirected stdout/stderr, records its PID, and
  /// gracefully stops sing-box (`taskkill /PID` soft → `CTRL_BREAK_EVENT` →
  /// force kill fallback, plus scoped route cleanup strictly on
  /// [tunInterfaceName]) when the stop signal file appears or the parent
  /// Flutter process exits.
  static Future<String> writeElevatedSupervisorScript({
    required String dir,
    required String singBoxBin,
    required String configPath,
    required String logPath,
    required String pidPath,
    required String stopSignalPath,
    required int parentPid,
    String tunInterfaceName = 'singbox-tun',
  }) async {
    final targetDir = Directory(dir);
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }
    final scriptPath = p.join(dir, 'run_tun_elevated.ps1');
    final errLogPath = '$logPath.err';
    final content = '''
\$ErrorActionPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new(\$false)
\$env:NO_COLOR = '1'
\$singBox = '${_psEscape(singBoxBin)}'
\$config = '${_psEscape(configPath)}'
\$logFile = '${_psEscape(logPath)}'
\$errLogFile = '${_psEscape(errLogPath)}'
\$pidFile = '${_psEscape(pidPath)}'
\$stopFile = '${_psEscape(stopSignalPath)}'
\$tunIfName = '${_psEscape(tunInterfaceName)}'
\$parentPid = $parentPid

try {
  Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class Win32CtrlHelper {
  public delegate bool HandlerRoutine(uint ctrlType);
  [DllImport("kernel32.dll", SetLastError = true)] public static extern bool FreeConsole();
  [DllImport("kernel32.dll", SetLastError = true)] public static extern bool AttachConsole(uint dwProcessId);
  [DllImport("kernel32.dll", SetLastError = true)] public static extern bool SetConsoleCtrlHandler(HandlerRoutine handler, bool add);
  [DllImport("kernel32.dll", SetLastError = true)] public static extern bool GenerateConsoleCtrlEvent(uint dwCtrlEvent, uint dwProcessGroupId);
  private static bool IgnoreHandler(uint ctrlType) { return true; }
  private static readonly HandlerRoutine _keepAlive = IgnoreHandler;
  public static bool SendCtrlBreak(uint pid) {
    FreeConsole();
    if (!AttachConsole(pid)) return false;
    SetConsoleCtrlHandler(_keepAlive, true);
    bool sent = GenerateConsoleCtrlEvent(1, 0);
    System.Threading.Thread.Sleep(150);
    FreeConsole();
    return sent;
  }
}
"@ -ErrorAction Stop
} catch {}

function Stop-SingBoxGracefully {
  param([System.Diagnostics.Process]\$Target)
  if (\$Target -ne \$null -and -not \$Target.HasExited) {
    & taskkill.exe /PID \$Target.Id 2>\$null | Out-Null
    try { \$null = \$Target.WaitForExit(1000) } catch {}
    if (-not \$Target.HasExited) {
      try {
        [void][Win32CtrlHelper]::SendCtrlBreak([uint32]\$Target.Id)
      } catch {}
      try {
        \$null = \$Target.WaitForExit(2500)
      } catch {}
    }
    if (-not \$Target.HasExited) {
      Stop-Process -Id \$Target.Id -Force -ErrorAction SilentlyContinue
      try { \$null = \$Target.WaitForExit(1000) } catch {}
    }
  }
  if (\$tunIfName) {
    Get-NetRoute -InterfaceAlias \$tunIfName -ErrorAction SilentlyContinue | Remove-NetRoute -Confirm:\$false -ErrorAction SilentlyContinue
  }
}

if (Test-Path -LiteralPath \$stopFile) { Remove-Item -LiteralPath \$stopFile -Force }
if (Test-Path -LiteralPath \$pidFile) { Remove-Item -LiteralPath \$pidFile -Force }
[System.IO.File]::WriteAllBytes(\$logFile, [byte[]]::new(0))
[System.IO.File]::WriteAllBytes(\$errLogFile, [byte[]]::new(0))

\$proc = \$null
try {
  \$argLine = 'run -c "' + \$config + '"'
  \$proc = Start-Process -FilePath \$singBox `
    -ArgumentList \$argLine `
    -WorkingDirectory (Split-Path -Parent \$singBox) `
    -WindowStyle Hidden `
    -RedirectStandardOutput \$logFile `
    -RedirectStandardError \$errLogFile `
    -PassThru `
    -ErrorAction Stop
} catch {
  [System.IO.File]::AppendAllText(
    \$errLogFile,
    "SUPERVISOR_ERROR: \$(\$_.Exception.Message)`n",
    [System.Text.UTF8Encoding]::new(\$false)
  )
}

if (\$proc -ne \$null) {
  Set-Content -LiteralPath \$pidFile -Value \$proc.Id -Encoding ASCII
  while (-not \$proc.HasExited) {
    if (Test-Path -LiteralPath \$stopFile) {
      Stop-SingBoxGracefully -Target \$proc
      break
    }
    if (-not (Get-Process -Id \$parentPid -ErrorAction SilentlyContinue)) {
      Stop-SingBoxGracefully -Target \$proc
      break
    }
    Start-Sleep -Milliseconds 200
  }
  if (\$tunIfName) {
    Get-NetRoute -InterfaceAlias \$tunIfName -ErrorAction SilentlyContinue | Remove-NetRoute -Confirm:\$false -ErrorAction SilentlyContinue
  }
}

if (Test-Path -LiteralPath \$pidFile) { Remove-Item -LiteralPath \$pidFile -Force }
if (Test-Path -LiteralPath \$stopFile) { Remove-Item -LiteralPath \$stopFile -Force }
''';
    // Write UTF-8 WITH BOM so Windows PowerShell 5.1 preserves non-ASCII paths on CP936/GBK systems.
    final bytes = <int>[0xEF, 0xBB, 0xBF, ...utf8.encode(content)];
    await File(scriptPath).writeAsBytes(bytes, flush: true);
    return scriptPath;
  }
}
