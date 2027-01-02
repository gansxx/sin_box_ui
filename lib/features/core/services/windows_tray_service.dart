import 'dart:io';

import 'package:flutter/services.dart';

import '../../settings/models/app_settings.dart';

class WindowsStartupHelper {
  const WindowsStartupHelper._();

  static const String runRegKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const String runValueName = 'SingBoxUI';

  static Future<bool> isEnabled() async {
    if (!Platform.isWindows) return false;
    try {
      final res = await Process.run('reg', const [
        'query',
        runRegKey,
        '/v',
        runValueName,
      ]);
      return res.exitCode == 0;
    } catch (_) {
      return false;
    }
  }

  static Future<void> setEnabled(bool enabled) async {
    if (!Platform.isWindows) return;
    if (enabled) {
      final cmd = '"${Platform.resolvedExecutable}" --minimized';
      final res = await Process.run('reg', [
        'add',
        runRegKey,
        '/v',
        runValueName,
        '/t',
        'REG_SZ',
        '/d',
        cmd,
        '/f',
      ]);
      if (res.exitCode != 0) {
        throw ProcessException(
          'reg',
          const ['add'],
          res.stderr.toString().trim(),
          res.exitCode,
        );
      }
    } else {
      await Process.run('reg', const [
        'delete',
        runRegKey,
        '/v',
        runValueName,
        '/f',
      ]);
    }
  }
}

class WindowsTrayService {
  WindowsTrayService._();

  static final WindowsTrayService instance = WindowsTrayService._();

  static const MethodChannel _channel =
      MethodChannel('com.gansxx.sinboxui/tray');

  bool _initialized = false;

  void init({
    required Future<void> Function() onToggleConnect,
    required Future<void> Function(RoutingMode mode) onSwitchRoutingMode,
    required Future<void> Function(String nodeId) onSelectNode,
    required Future<void> Function() onOpenDiagnostics,
    required Future<void> Function() onQuitRequested,
  }) {
    if (!Platform.isWindows || _initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'onToggleConnect':
          await onToggleConnect();
        case 'onSwitchRoutingMode':
          final raw = call.arguments?.toString();
          await onSwitchRoutingMode(RoutingMode.fromString(raw));
        case 'onSelectNode':
          final id = call.arguments?.toString() ?? '';
          if (id.isNotEmpty) await onSelectNode(id);
        case 'onOpenDiagnostics':
          await onOpenDiagnostics();
        case 'onQuitRequested':
          await onQuitRequested();
      }
    });
  }

  Future<void> syncState({
    required bool connected,
    required RoutingMode routingMode,
    required String activeNode,
    required bool minimizeToTray,
    required bool isZh,
    required List<({String id, String tag, bool selected})> nodes,
  }) async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('updateState', {
        'connected': connected,
        'routingMode': routingMode.name,
        'activeNode': activeNode,
        'minimizeToTray': minimizeToTray,
        'isZh': isZh,
        'nodes': nodes
            .take(15)
            .map((n) => {'id': n.id, 'tag': n.tag, 'selected': n.selected})
            .toList(),
      });
    } catch (_) {}
  }

  Future<void> showWindow() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('showWindow');
    } catch (_) {}
  }

  Future<void> hideWindow() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('hideWindow');
    } catch (_) {}
  }

  Future<void> quitApp() async {
    if (!Platform.isWindows) return;
    try {
      await _channel.invokeMethod<void>('quitApp');
    } catch (_) {}
  }
}
