import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../logs/services/log_file_service.dart';
import '../../settings/models/app_settings.dart';
import 'windows_proxy_service.dart';
import 'windows_tun_helper.dart';

enum CoreConnectionState {
  disconnected,
  connecting,
  connected,
  disconnecting,
  error,
}

class CoreLogEntry {
  const CoreLogEntry({
    required this.timestamp,
    required this.level,
    required this.message,
  });

  final DateTime timestamp;
  final String level; // debug, info, warn, error
  final String message;

  /// Strips UTF-8 BOM, ANSI CSI/OSC escape sequences, and stray control chars
  /// so logs render cleanly across Windows/Android UIs without mojibake.
  static String sanitize(String raw) {
    var out = raw.replaceAll('\uFEFF', '');
    out = out.replaceAll(RegExp(r'\x1B\][^\x07\x1B]*(?:\x07|\x1B\\)'), '');
    out = out.replaceAll(RegExp(r'\x1B\[[0-9;?]*[ -/]*[@-~]'), '');
    out = out.replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]'), '');
    out = out.replaceAll('\r', '');
    return out;
  }

  static CoreLogEntry parse(String rawLine) {
    final clean = sanitize(rawLine).trim();
    final lower = clean.toLowerCase();
    String level = 'info';
    if (lower.contains('error') || lower.contains('fatal') || lower.contains('panic')) {
      level = 'error';
    } else if (lower.contains('warn')) {
      level = 'warn';
    } else if (lower.contains('debug') || lower.contains('trace')) {
      level = 'debug';
    }
    return CoreLogEntry(
      timestamp: DateTime.now(),
      level: level,
      message: clean,
    );
  }
}

class NativeStatsEvent {
  const NativeStatsEvent({
    required this.txBytes,
    required this.rxBytes,
  });

  final int txBytes;
  final int rxBytes;
}

abstract class CoreEngine {
  Stream<CoreConnectionState> get stateStream;
  Stream<CoreLogEntry> get logStream;
  Stream<NativeStatsEvent> get nativeStatsStream;

  Future<void> start({
    required String configJson,
    required AppSettings settings,
  });

  Future<void> stop();

  Future<String?> checkConfig(String configJson);

  Future<String> getCoreVersion();

  void dispose();
}

CoreEngine createPlatformCoreEngine() {
  if (Platform.isAndroid) {
    return AndroidCoreEngine();
  }
  return WindowsCoreEngine();
}

class WindowsCoreEngine implements CoreEngine {
  static const Utf8Codec _utf8Lenient = Utf8Codec(allowMalformed: true);

  final _stateController = StreamController<CoreConnectionState>.broadcast();
  final _logController = StreamController<CoreLogEntry>.broadcast();
  final _statsController = StreamController<NativeStatsEvent>.broadcast();

  Process? _process;
  IOSink? _directLogSink;
  bool _saveLogsToFile = false;
  String? _logDirPath;
  String? _elevatedLogPath;
  int _directLogBytes = 0;
  StreamSubscription<String>? _stdoutSub;
  StreamSubscription<String>? _stderrSub;
  Timer? _elevatedTailTimer;
  String? _elevatedPidPath;
  String? _elevatedStopSignalPath;
  String? _activeTunInterfaceName;
  int _elevatedOutOffset = 0;
  int _elevatedErrOffset = 0;
  final List<int> _elevatedOutPending = [];
  final List<int> _elevatedErrPending = [];
  bool _elevatedRunning = false;
  bool _stopping = false;

  @override
  Stream<CoreConnectionState> get stateStream => _stateController.stream;

  @override
  Stream<CoreLogEntry> get logStream => _logController.stream;

  @override
  Stream<NativeStatsEvent> get nativeStatsStream => _statsController.stream;

  void _log(String msg, {String level = 'info'}) {
    if (!_logController.isClosed) {
      _logController.add(
        CoreLogEntry(timestamp: DateTime.now(), level: level, message: msg),
      );
    }
  }

  Future<String> _resolveBinaryPath() async {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final candidates = <String>[
      p.join(exeDir, 'sing-box.exe'),
      p.join(exeDir, 'bin', 'sing-box.exe'),
      p.join(Directory.current.path, 'assets', 'bin', 'windows', 'sing-box.exe'),
    ];
    for (final candidate in candidates) {
      if (await File(candidate).exists()) {
        return candidate;
      }
    }
    return 'sing-box.exe';
  }

  Future<File> _writeConfigFile(String configJson) async {
    final dir = await getApplicationSupportDirectory();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final file = File(p.join(dir.path, 'sing-box-config.json'));
    await file.writeAsString(configJson);
    return file;
  }

  @override
  Future<String?> checkConfig(String configJson) async {
    final bin = await _resolveBinaryPath();
    final file = await _writeConfigFile(configJson);
    try {
      final result = await Process.run(
        bin,
        ['check', '-c', file.path],
        stdoutEncoding: _utf8Lenient,
        stderrEncoding: _utf8Lenient,
      );
      if (result.exitCode == 0) return null;
      final err = CoreLogEntry.sanitize('${result.stderr}\n${result.stdout}').trim();
      return err.isEmpty ? 'sing-box check failed (exit ${result.exitCode})' : err;
    } catch (e) {
      return 'Failed to run $bin: $e';
    }
  }

  @override
  Future<String> getCoreVersion() async {
    final bin = await _resolveBinaryPath();
    try {
      final result = await Process.run(
        bin,
        ['version'],
        stdoutEncoding: _utf8Lenient,
        stderrEncoding: _utf8Lenient,
      );
      if (result.exitCode == 0) {
        final firstLine = CoreLogEntry.sanitize(result.stdout.toString())
            .split(RegExp(r'\r?\n'))
            .first
            .trim();
        return firstLine.isNotEmpty ? firstLine : 'sing-box';
      }
    } catch (_) {}
    return 'unknown';
  }

  void setSaveLogsToFile(bool enabled) {
    _saveLogsToFile = enabled;
    if (!enabled) {
      final sink = _directLogSink;
      _directLogSink = null;
      _directLogBytes = 0;
      if (sink != null) {
        unawaited(sink.flush().then((_) => sink.close()).catchError((_) {}));
      }
      return;
    }
    if (_process != null && _directLogSink == null && _logDirPath != null) {
      try {
        final directLogFile = File(p.join(_logDirPath!, 'sing-box.log'));
        _directLogBytes =
            directLogFile.existsSync() ? directLogFile.lengthSync() : 0;
        _directLogSink = directLogFile.openWrite(mode: FileMode.append);
      } catch (_) {
        _directLogSink = null;
        _directLogBytes = 0;
      }
    }
  }

  void _writeDirectLogLine(String clean) {
    if (!_saveLogsToFile) return;
    final sink = _directLogSink;
    if (sink == null) return;
    try {
      sink.writeln(clean);
      _directLogBytes += utf8.encode(clean).length + 1;
      if (_directLogBytes >= LogFileService.maxLogFileBytes &&
          _logDirPath != null) {
        final oldSink = _directLogSink;
        _directLogSink = null;
        _directLogBytes = 0;
        final dirPath = _logDirPath!;
        final currentFile = File(p.join(dirPath, 'sing-box.log'));
        final backupFile = File(p.join(dirPath, 'sing-box.log.1'));
        unawaited(() async {
          try {
            await oldSink?.flush();
            await oldSink?.close();
          } catch (_) {}
          try {
            if (await backupFile.exists()) {
              await backupFile.delete();
            }
            if (await currentFile.exists()) {
              await currentFile.rename(backupFile.path);
            }
          } catch (_) {}
          if (_saveLogsToFile && _process != null && _directLogSink == null) {
            try {
              _directLogSink = currentFile.openWrite(mode: FileMode.write);
              _directLogBytes = 0;
            } catch (_) {
              _directLogSink = null;
            }
          }
        }());
      }
    } catch (_) {}
  }

  Future<void> _closeDirectLogSink() async {
    final sink = _directLogSink;
    _directLogSink = null;
    _directLogBytes = 0;
    if (sink != null) {
      try {
        await sink.flush();
        await sink.close();
      } catch (_) {}
    }
  }

  @override
  Future<void> start({
    required String configJson,
    required AppSettings settings,
  }) async {
    await stop();
    _stopping = false;
    _saveLogsToFile = settings.saveLogsToFile;
    _stateController.add(CoreConnectionState.connecting);

    final bin = await _resolveBinaryPath();
    final configFile = await _writeConfigFile(configJson);
    _logDirPath = configFile.parent.path;
    _log('Using core binary: $bin');

    final checkResult = await Process.run(
      bin,
      ['check', '-c', configFile.path],
      stdoutEncoding: _utf8Lenient,
      stderrEncoding: _utf8Lenient,
    );
    if (checkResult.exitCode != 0) {
      final err = CoreLogEntry.sanitize(
        '${checkResult.stderr}\n${checkResult.stdout}',
      ).trim();
      _log('Config validation failed: $err', level: 'error');
      _stateController.add(CoreConnectionState.error);
      throw StateError(err.isEmpty ? 'Invalid sing-box configuration' : err);
    }

    final isTunMode = settings.serviceMode == ServiceMode.vpn;
    final rawIfName = settings.tunInterfaceName.trim();
    final sanitizedIfName =
        rawIfName.replaceAll(RegExp(r'[^A-Za-z0-9_\-]'), '');
    final tunIfName =
        sanitizedIfName.isNotEmpty ? sanitizedIfName : 'singbox-tun';
    _activeTunInterfaceName = isTunMode ? tunIfName : null;

    if (isTunMode) {
      final hasWintun = await WindowsTunHelper.hasWintunDll(bin);
      if (!hasWintun) {
        final err =
            'wintun.dll not found next to $bin. Re-run scripts/fetch_cores.ps1 or reinstall the release bundle.';
        _log(err, level: 'error');
        _stateController.add(CoreConnectionState.error);
        throw StateError(err);
      }
    }

    // Clean up any orphaned sing-box.exe belonging strictly to our own binary path
    // before checking port/TUN conflicts (never touches v2rayN or other VPN cores).
    await WindowsTunHelper.cleanupStaleOwnSingBox(
      singBoxBinPath: bin,
      pidFilePath: p.join(configFile.parent.path, 'sing-box-tun.pid'),
      tunInterfaceName: isTunMode ? tunIfName : null,
    );

    final conflicts = await WindowsTunHelper.inspectVpnConflicts(
      mixedPort: settings.mixedPort,
      clashApiPort: settings.clashApiPort,
      ownTunInterfaceName: tunIfName,
      checkTunAdapters: isTunMode,
    );
    if (conflicts.occupiedPorts.isNotEmpty) {
      final details = conflicts.occupiedPorts.entries
          .map((e) => '${e.key} -> ${e.value}')
          .join(', ');
      final err =
          'Local port conflict detected ($details). Close the conflicting VPN/proxy app (e.g. v2rayN/Clash) or change Mixed/Clash API port in Settings.';
      _log(err, level: 'error');
      _stateController.add(CoreConnectionState.error);
      throw StateError(err);
    }
    if (isTunMode && conflicts.blockingTunAdapters.isNotEmpty) {
      final names = conflicts.blockingTunAdapters.join(', ');
      final err =
          'Competing VPN TUN adapter is already active: $names. Disable TUN mode in v2rayN/Clash/Hiddify before enabling SinBox UI TUN mode.';
      _log(err, level: 'error');
      _stateController.add(CoreConnectionState.error);
      throw StateError(err);
    }
    if (isTunMode && conflicts.warningTunAdapters.isNotEmpty) {
      _log(
        'Warning: overlapping split-route TUN adapter(s) detected: ${conflicts.warningTunAdapters.join(', ')}. Routing conflicts may occur if both capture default IPv4 routes.',
        level: 'warn',
      );
    }
    if (isTunMode && conflicts.rivalSystemProxy != null) {
      _log(
        'Warning: another Windows system proxy is enabled (${conflicts.rivalSystemProxy}) and may override TUN traffic in browsers.',
        level: 'warn',
      );
    }

    final isAdmin = isTunMode ? await WindowsTunHelper.isRunningAsAdmin() : false;
    bool exitedEarly = false;
    int? exitCode;

    if (isTunMode && !isAdmin) {
      _log('Requesting Administrator privileges (UAC) for TUN mode...');
      final supDir = configFile.parent.path;
      final logPath = p.join(supDir, 'sing-box-tun.log');
      final pidPath = p.join(supDir, 'sing-box-tun.pid');
      final stopPath = p.join(supDir, 'sing-box-tun.stop');
      _elevatedLogPath = logPath;
      final scriptPath = await WindowsTunHelper.writeElevatedSupervisorScript(
        dir: supDir,
        singBoxBin: bin,
        configPath: configFile.path,
        logPath: logPath,
        pidPath: pidPath,
        stopSignalPath: stopPath,
        parentPid: pid,
        tunInterfaceName: tunIfName,
      );
      _elevatedPidPath = pidPath;
      _elevatedStopSignalPath = stopPath;
      _elevatedOutOffset = 0;
      _elevatedErrOffset = 0;
      _elevatedOutPending.clear();
      _elevatedErrPending.clear();
      _elevatedRunning = true;

      final launchRes = await Process.run(
        'powershell',
        [
          '-NoProfile',
          '-ExecutionPolicy',
          'Bypass',
          '-Command',
          WindowsTunHelper.buildElevatedLaunchCommand(scriptPath),
        ],
        stdoutEncoding: _utf8Lenient,
        stderrEncoding: _utf8Lenient,
      );
      if (launchRes.exitCode != 0) {
        _elevatedRunning = false;
        _elevatedPidPath = null;
        _elevatedStopSignalPath = null;
        final err = 'Administrator permission cancelled or denied for TUN mode.';
        _log(err, level: 'error');
        _stateController.add(CoreConnectionState.error);
        throw StateError(err);
      }

      _startElevatedLogTail(logPath, '$logPath.err');
    } else {
      _directLogBytes = 0;
      if (_saveLogsToFile) {
        try {
          final directLogFile =
              File(p.join(configFile.parent.path, 'sing-box.log'));
          _directLogSink = directLogFile.openWrite(mode: FileMode.write);
        } catch (_) {
          _directLogSink = null;
        }
      }

      final proc = await Process.start(
        bin,
        ['run', '-c', configFile.path],
        environment: const {'NO_COLOR': '1'},
      );
      _process = proc;

      _stdoutSub = proc.stdout
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen((line) {
        final clean = CoreLogEntry.sanitize(line).trim();
        if (clean.isNotEmpty) {
          _writeDirectLogLine(clean);
          if (!_logController.isClosed) {
            _logController.add(CoreLogEntry.parse(clean));
          }
        }
      });
      _stderrSub = proc.stderr
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .listen((line) {
        final clean = CoreLogEntry.sanitize(line).trim();
        if (clean.isNotEmpty) {
          _writeDirectLogLine(clean);
          if (!_logController.isClosed) {
            _logController.add(CoreLogEntry.parse(clean));
          }
        }
      });

      unawaited(proc.exitCode.then((code) async {
        exitedEarly = true;
        exitCode = code;
        if (!_stopping && identical(_process, proc)) {
          _log('sing-box exited unexpectedly with code $code', level: 'error');
          await WindowsProxyService.restore();
          _process = null;
          if (!_stateController.isClosed) {
            _stateController.add(CoreConnectionState.error);
          }
        }
      }));
    }

    // Wait until mixed inbound listens on 127.0.0.1:mixedPort.
    final waitTimeout =
        (isTunMode && !isAdmin) ? const Duration(seconds: 15) : const Duration(seconds: 6);
    final deadline = DateTime.now().add(waitTimeout);
    bool ready = false;
    String? earlyFailureReason;
    while (DateTime.now().isBefore(deadline)) {
      if (exitedEarly) break;
      if (isTunMode && !isAdmin && _elevatedLogPath != null) {
        final errFile = File('${_elevatedLogPath!}.err');
        if (errFile.existsSync()) {
          try {
            final errText = utf8.decode(
              errFile.readAsBytesSync(),
              allowMalformed: true,
            );
            if (errText.contains('SUPERVISOR_ERROR:') ||
                errText.contains('FATAL[')) {
              exitedEarly = true;
              earlyFailureReason = errText.trim().split(RegExp(r'\r?\n')).last;
              break;
            }
          } catch (_) {}
        }
      }
      final pidReady = !(isTunMode && !isAdmin) ||
          (_elevatedPidPath != null && File(_elevatedPidPath!).existsSync());
      if (pidReady) {
        try {
          final socket = await Socket.connect(
            '127.0.0.1',
            settings.mixedPort,
            timeout: const Duration(milliseconds: 300),
          );
          socket.destroy();
          ready = true;
          break;
        } catch (_) {}
      }
      await Future<void>.delayed(const Duration(milliseconds: 180));
    }

    if (!ready) {
      if (isTunMode && !isAdmin && _elevatedLogPath != null) {
        await _flushLogFile(_elevatedLogPath!, isErr: false);
        await _flushLogFile('${_elevatedLogPath!}.err', isErr: true);
      }
      await stop();
      _stateController.add(CoreConnectionState.error);
      throw StateError(
        earlyFailureReason != null && earlyFailureReason.isNotEmpty
            ? 'sing-box TUN failed to start: $earlyFailureReason'
            : exitedEarly
                ? 'sing-box exited early (code $exitCode). Check logs for details.'
                : 'Timed out waiting for 127.0.0.1:${settings.mixedPort}',
      );
    }

    if (settings.serviceMode == ServiceMode.systemProxy) {
      await WindowsProxyService.enable(settings.mixedPort);
      _log('System proxy enabled -> 127.0.0.1:${settings.mixedPort}');
    } else if (settings.serviceMode == ServiceMode.vpn) {
      _log(
        'TUN mode active (interface=${settings.tunInterfaceName}, stack=${settings.tunStack.name}, mtu=${settings.mtu}, elevated=${!isAdmin})',
      );
    } else {
      _log('Proxy-only mode listening on 127.0.0.1:${settings.mixedPort}');
    }

    _stateController.add(CoreConnectionState.connected);
  }

  void _startElevatedLogTail(String outPath, String errPath) {
    _elevatedTailTimer?.cancel();
    _elevatedTailTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      unawaited(_flushLogFile(outPath, isErr: false));
      unawaited(_flushLogFile(errPath, isErr: true));
    });
  }

  Future<void> _flushLogFile(String path, {required bool isErr}) async {
    try {
      final file = File(path);
      if (!await file.exists()) return;
      final len = await file.length();
      final prev = isErr ? _elevatedErrOffset : _elevatedOutOffset;
      if (len <= prev) return;
      final raf = await file.open();
      try {
        await raf.setPosition(prev);
        var bytes = await raf.read(len - prev);
        if (isErr) {
          _elevatedErrOffset = len;
        } else {
          _elevatedOutOffset = len;
        }
        // Strip leading UTF-8 BOM if present at byte 0
        if (prev == 0 &&
            bytes.length >= 3 &&
            bytes[0] == 0xEF &&
            bytes[1] == 0xBB &&
            bytes[2] == 0xBF) {
          bytes = bytes.sublist(3);
        }
        final pending = isErr ? _elevatedErrPending : _elevatedOutPending;
        pending.addAll(bytes);
        final lastNewline = pending.lastIndexOf(0x0A);
        if (lastNewline < 0) return;
        final completeSlice = pending.sublist(0, lastNewline + 1);
        pending.removeRange(0, lastNewline + 1);
        final text = utf8.decode(completeSlice, allowMalformed: true);
        for (final line in const LineSplitter().convert(text)) {
          final clean = CoreLogEntry.sanitize(line).trim();
          if (clean.isNotEmpty && !_logController.isClosed) {
            _logController.add(CoreLogEntry.parse(clean));
          }
        }
      } finally {
        await raf.close();
      }
    } catch (_) {}
  }

  @override
  Future<void> stop() async {
    _stopping = true;
    final proc = _process;
    final wasElevated = _elevatedRunning;
    final pidPath = _elevatedPidPath;
    final stopPath = _elevatedStopSignalPath;
    final tunIfName = _activeTunInterfaceName;
    _process = null;
    _elevatedRunning = false;
    _elevatedPidPath = null;
    _elevatedStopSignalPath = null;
    _activeTunInterfaceName = null;

    if ((proc != null || wasElevated) && !_stateController.isClosed) {
      _stateController.add(CoreConnectionState.disconnecting);
    }

    await WindowsProxyService.restore();
    await _stdoutSub?.cancel();
    await _stderrSub?.cancel();
    _stdoutSub = null;
    _stderrSub = null;
    _elevatedTailTimer?.cancel();
    _elevatedTailTimer = null;
    _elevatedOutPending.clear();
    _elevatedErrPending.clear();

    final elevatedLogPath = _elevatedLogPath;
    _elevatedLogPath = null;
    final saveLogsSnapshot = _saveLogsToFile;

    if (proc != null) {
      await WindowsTunHelper.stopProcessGracefully(
        proc.pid,
        tunInterfaceName: tunIfName,
        timeout: const Duration(seconds: 3),
      );
      try {
        await proc.exitCode.timeout(const Duration(seconds: 1));
      } catch (_) {
        proc.kill(ProcessSignal.sigkill);
      }
      _log('sing-box core stopped.');
    }

    await _closeDirectLogSink();

    if (wasElevated && stopPath != null) {
      try {
        await File(stopPath).writeAsString('stop');
        final deadline = DateTime.now().add(const Duration(seconds: 6));
        while (DateTime.now().isBefore(deadline)) {
          if (pidPath != null && !await File(pidPath).exists()) {
            break;
          }
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
      } catch (_) {}
      if (!saveLogsSnapshot && elevatedLogPath != null) {
        for (final path in [elevatedLogPath, '$elevatedLogPath.err']) {
          try {
            final f = File(path);
            if (await f.exists()) await f.delete();
          } catch (_) {}
        }
      }
      _log('Elevated sing-box TUN core stopped.');
    }

    if (!_stateController.isClosed) {
      _stateController.add(CoreConnectionState.disconnected);
    }
  }

  @override
  void dispose() {
    _elevatedTailTimer?.cancel();
    if (_process != null || _elevatedRunning) {
      unawaited(stop());
    } else {
      final sink = _directLogSink;
      _directLogSink = null;
      if (sink != null) {
        unawaited(sink.close().catchError((_) {}));
      }
    }
    _stateController.close();
    _logController.close();
    _statsController.close();
  }
}

class AndroidCoreEngine implements CoreEngine {
  AndroidCoreEngine() {
    _eventSub = _eventChannel.receiveBroadcastStream().listen((dynamic event) {
      if (event is! Map) return;
      final type = event['type']?.toString();
      switch (type) {
        case 'state':
          final state = event['state']?.toString();
          _stateController.add(_mapState(state));
        case 'log':
          final msg = event['message']?.toString() ?? '';
          if (msg.isNotEmpty) {
            _logController.add(CoreLogEntry.parse(msg));
          }
        case 'stats':
          final tx = (event['txBytes'] as num?)?.toInt() ?? 0;
          final rx = (event['rxBytes'] as num?)?.toInt() ?? 0;
          _statsController.add(NativeStatsEvent(txBytes: tx, rxBytes: rx));
      }
    });
  }

  static const MethodChannel _methodChannel =
      MethodChannel('com.gansxx.sinboxui/vpn');
  static const EventChannel _eventChannel =
      EventChannel('com.gansxx.sinboxui/events');

  final _stateController = StreamController<CoreConnectionState>.broadcast();
  final _logController = StreamController<CoreLogEntry>.broadcast();
  final _statsController = StreamController<NativeStatsEvent>.broadcast();
  StreamSubscription<dynamic>? _eventSub;

  CoreConnectionState _mapState(String? value) {
    switch (value) {
      case 'connecting':
        return CoreConnectionState.connecting;
      case 'connected':
        return CoreConnectionState.connected;
      case 'disconnecting':
        return CoreConnectionState.disconnecting;
      case 'error':
        return CoreConnectionState.error;
      default:
        return CoreConnectionState.disconnected;
    }
  }

  @override
  Stream<CoreConnectionState> get stateStream => _stateController.stream;

  @override
  Stream<CoreLogEntry> get logStream => _logController.stream;

  @override
  Stream<NativeStatsEvent> get nativeStatsStream => _statsController.stream;

  @override
  Future<void> start({
    required String configJson,
    required AppSettings settings,
  }) async {
    _stateController.add(CoreConnectionState.connecting);
    final mode = settings.serviceMode == ServiceMode.proxyOnly
        ? 'proxyOnly'
        : 'vpn';
    try {
      final result = await _methodChannel.invokeMethod<bool>('startVpn', {
        'configJson': configJson,
        'socksPort': settings.mixedPort,
        'mtu': settings.mtu,
        'ipv6': settings.enableIpv6,
        'mode': mode,
      });
      if (result != true) {
        _stateController.add(CoreConnectionState.disconnected);
      }
    } on PlatformException catch (e) {
      _logController.add(
        CoreLogEntry(
          timestamp: DateTime.now(),
          level: 'error',
          message: 'Android VPN error: ${e.message ?? e.code}',
        ),
      );
      _stateController.add(CoreConnectionState.error);
      rethrow;
    }
  }

  @override
  Future<void> stop() async {
    await _methodChannel.invokeMethod<void>('stopVpn');
  }

  @override
  Future<String?> checkConfig(String configJson) async {
    try {
      final result = await _methodChannel.invokeMethod<String>(
        'checkConfig',
        {'configJson': configJson},
      );
      return (result == null || result.isEmpty) ? null : result;
    } catch (e) {
      return e.toString();
    }
  }

  @override
  Future<String> getCoreVersion() async {
    try {
      final result = await _methodChannel.invokeMethod<String>('getCoreVersion');
      if (result != null && result.isNotEmpty) return result;
    } catch (_) {}
    return 'unknown';
  }

  @override
  void dispose() {
    _eventSub?.cancel();
    _stateController.close();
    _logController.close();
    _statsController.close();
  }
}
