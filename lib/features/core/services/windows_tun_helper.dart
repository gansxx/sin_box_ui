import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Utilities for Windows TUN mode (Wintun presence, admin elevation check,
/// and elevated PowerShell supervisor script generation).
class WindowsTunHelper {
  const WindowsTunHelper._();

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
  /// cleanly terminates sing-box if the stop signal file appears or the parent
  /// Flutter process exits.
  static Future<String> writeElevatedSupervisorScript({
    required String dir,
    required String singBoxBin,
    required String configPath,
    required String logPath,
    required String pidPath,
    required String stopSignalPath,
    required int parentPid,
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
\$parentPid = $parentPid

if (Test-Path \$stopFile) { Remove-Item -Force \$stopFile }
if (Test-Path \$pidFile) { Remove-Item -Force \$pidFile }
[System.IO.File]::WriteAllBytes(\$logFile, [byte[]]::new(0))
[System.IO.File]::WriteAllBytes(\$errLogFile, [byte[]]::new(0))

\$proc = Start-Process -FilePath \$singBox `
  -ArgumentList @('run', '-c', \$config) `
  -WorkingDirectory (Split-Path -Parent \$singBox) `
  -WindowStyle Hidden `
  -RedirectStandardOutput \$logFile `
  -RedirectStandardError \$errLogFile `
  -PassThru

if (\$proc -ne \$null) {
  Set-Content -LiteralPath \$pidFile -Value \$proc.Id -Encoding ASCII
  while (-not \$proc.HasExited) {
    if (Test-Path \$stopFile) {
      Stop-Process -Id \$proc.Id -Force -ErrorAction SilentlyContinue
      break
    }
    if (-not (Get-Process -Id \$parentPid -ErrorAction SilentlyContinue)) {
      Stop-Process -Id \$proc.Id -Force -ErrorAction SilentlyContinue
      break
    }
    Start-Sleep -Milliseconds 200
  }
}

if (Test-Path \$pidFile) { Remove-Item -Force \$pidFile }
if (Test-Path \$stopFile) { Remove-Item -Force \$stopFile }
''';
    await File(scriptPath).writeAsString(content);
    return scriptPath;
  }
}
