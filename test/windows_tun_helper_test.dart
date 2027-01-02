import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sin_box_ui/features/core/services/windows_tun_helper.dart';

void main() {
  test('buildElevatedLaunchCommand quotes spaced/Unicode script paths and escapes single quotes', () {
    const scriptPath = r"C:\Users\gansxx\AppData\Roaming\com.gansxx\SingBox UI\o'reilly\run_tun_elevated.ps1";
    final cmd = WindowsTunHelper.buildElevatedLaunchCommand(scriptPath);
    expect(
      cmd,
      contains(
        r'''-ArgumentList '-NoProfile -ExecutionPolicy Bypass -File "C:\Users\gansxx\AppData\Roaming\com.gansxx\SingBox UI\o''reilly\run_tun_elevated.ps1"'''
        "'",
      ),
    );
  });

  test('writeElevatedSupervisorScript emits UTF-8 BOM, quoted argLine, LiteralPath, and error logging', () async {
    final base = await Directory.systemTemp.createTemp('sb_tun_helper_');
    try {
      final dir = p.join(base.path, 'SingBox UI');
      final binDir = p.join(base.path, '浏览器下载', 'SinBoxUI-windows-x64');
      await Directory(binDir).create(recursive: true);
      final singBoxBin = p.join(binDir, 'sing-box.exe');
      final configPath = p.join(dir, 'sing-box-config.json');
      final logPath = p.join(dir, 'sing-box-tun.log');
      final pidPath = p.join(dir, 'sing-box-tun.pid');
      final stopPath = p.join(dir, 'sing-box-tun.stop');

      final scriptPath = await WindowsTunHelper.writeElevatedSupervisorScript(
        dir: dir,
        singBoxBin: singBoxBin,
        configPath: configPath,
        logPath: logPath,
        pidPath: pidPath,
        stopSignalPath: stopPath,
        parentPid: 12345,
      );

      final bytes = await File(scriptPath).readAsBytes();
      expect(bytes.length, greaterThan(3));
      expect(bytes.sublist(0, 3), equals([0xEF, 0xBB, 0xBF]));

      final content = utf8.decode(bytes.sublist(3));
      expect(content, contains(r"""$argLine = 'run -c "' + $config + '"'"""));
      expect(content, contains(r'-ArgumentList $argLine'));
      expect(content, isNot(contains(r"@('run', '-c', $config)")));
      expect(content, contains('SUPERVISOR_ERROR:'));
      expect(content, contains('Stop-SingBoxGracefully'));
      expect(content, contains('taskkill.exe /PID'));
      expect(content, contains('SendCtrlBreak'));
      expect(content, contains('GenerateConsoleCtrlEvent(1, 0)'));
      expect(content, contains('WaitForExit(1000)'));
      expect(content, contains('WaitForExit(2500)'));
      expect(content, contains(r"$tunIfName = 'singbox-tun'"));
      expect(content, contains(r'Get-NetRoute -InterfaceAlias $tunIfName'));
      expect(content, contains('-LiteralPath'));
      expect(content, contains(singBoxBin));
      expect(content, contains(configPath));

      if (Platform.isWindows) {
        final escapedScript = scriptPath.replaceAll("'", "''");
        final parseCmd = r'''
[Console]::OutputEncoding = [System.Text.UTF8Encoding]::new($false)
$t = $null
$e = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile('__SCRIPT__', [ref]$t, [ref]$e)
Write-Output ("PARSE_ERRS=" + $e.Count)
foreach ($x in $e) { Write-Output ("ERR=" + $x.Message) }
$ast.FindAll({ param($n) $n -is [System.Management.Automation.Language.AssignmentStatementAst] }, $true) |
  Where-Object { $_.Left.Extent.Text -in @('$singBox', '$config') } |
  ForEach-Object { Write-Output ($_.Left.Extent.Text + '=' + $_.Right.Extent.Text) }
'''.replaceAll('__SCRIPT__', escapedScript);

        final res = await Process.run(
          'powershell.exe',
          ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', parseCmd],
          stdoutEncoding: const Utf8Codec(allowMalformed: true),
          stderrEncoding: const Utf8Codec(allowMalformed: true),
        );
        expect(res.exitCode, 0, reason: '${res.stderr}\n${res.stdout}');
        final out = res.stdout.toString();
        expect(out, contains('PARSE_ERRS=0'), reason: out);
        expect(out, contains(singBoxBin), reason: out);
        expect(out, contains(configPath), reason: out);

        // Verify Start-Process with quoted check argument succeeds on a spaced + Chinese path.
        final candidates = [
          File('assets/bin/windows/sing-box.exe'),
          File(r'G:\Download\google\SinBoxUI-windows-x64\sing-box.exe'),
        ];
        File? localBin;
        for (final c in candidates) {
          if (await c.exists()) {
            localBin = c;
            break;
          }
        }
        if (localBin != null) {
          final cfgDir = Directory(p.join(base.path, 'SingBox UI', '浏览器下载'));
          await cfgDir.create(recursive: true);
          final cfgFile = File(p.join(cfgDir.path, 'sing-box-config.json'));
          await cfgFile.writeAsString(jsonEncode({
            'log': {'level': 'info'},
            'inbounds': [],
            'outbounds': [
              {'type': 'direct', 'tag': 'direct'},
            ],
          }));
          final sbEsc = localBin.path.replaceAll("'", "''");
          final cfgEsc = cfgFile.path.replaceAll("'", "''");
          final checkCmd =
              "\$sb = '$sbEsc'; \$cfg = '$cfgEsc'; \$argLine = 'check -c \"' + \$cfg + '\"'; "
              "\$p = Start-Process -FilePath \$sb -ArgumentList \$argLine -WindowStyle Hidden -Wait -PassThru; "
              "Write-Output ('EXIT=' + \$p.ExitCode)";
          final checkRes = await Process.run(
            'powershell.exe',
            ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-Command', checkCmd],
            stdoutEncoding: const Utf8Codec(allowMalformed: true),
            stderrEncoding: const Utf8Codec(allowMalformed: true),
          );
          expect(checkRes.exitCode, 0,
              reason: '${checkRes.stderr}\n${checkRes.stdout}');
          expect(checkRes.stdout.toString(), contains('EXIT=0'),
              reason: '${checkRes.stderr}\n${checkRes.stdout}');
        }
      }
    } finally {
      if (await base.exists()) {
        await base.delete(recursive: true);
      }
    }
  });

  test('classifyTunAdapter distinguishes blocking rivals, overlapping split routes, and ignored adapters', () {
    expect(
      WindowsTunHelper.classifyTunAdapter(
        name: 'singbox_tun',
        description: 'sing-tun Tunnel',
        routes: const ['0.0.0.0/1', '128.0.0.0/1'],
        ownTunInterfaceName: 'singbox-tun',
      ),
      'blocking',
    );
    expect(
      WindowsTunHelper.classifyTunAdapter(
        name: 'singbox-tun',
        description: 'sing-tun Tunnel',
        routes: const ['0.0.0.0/2', '128.0.0.0/1'],
        ownTunInterfaceName: 'singbox-tun',
      ),
      'ignore',
    );
    expect(
      WindowsTunHelper.classifyTunAdapter(
        name: 'Tailscale',
        description: 'Tailscale Tunnel',
        routes: const ['100.64.0.0/10'],
        ownTunInterfaceName: 'singbox-tun',
      ),
      'ignore',
    );
    expect(
      WindowsTunHelper.classifyTunAdapter(
        name: 'llm-gw-tun',
        description: 'LLM Gateway TUN Tunnel',
        routes: const ['0.0.0.0/2', '128.0.0.0/2'],
        ownTunInterfaceName: 'singbox-tun',
      ),
      'warning',
    );
    for (final rival in [
      ['Clash', 'Clash Tunnel'],
      ['Meta', 'Meta Tunnel'],
      ['Mihomo', 'Mihomo Tunnel'],
      ['Hiddify', 'Hiddify TUN'],
    ]) {
      expect(
        WindowsTunHelper.classifyTunAdapter(
          name: rival[0],
          description: rival[1],
          routes: const [],
          ownTunInterfaceName: 'singbox-tun',
        ),
        'blocking',
        reason: 'Expected ${rival[0]} (${rival[1]}) to be blocking',
      );
    }
  });
}
