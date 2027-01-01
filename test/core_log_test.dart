import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sin_box_ui/features/core/services/core_engine.dart';
import 'package:sin_box_ui/features/logs/services/log_file_service.dart';
import 'package:sin_box_ui/features/settings/models/app_settings.dart';
import 'package:sin_box_ui/features/state/app_providers.dart';

class _StubLogEngine implements CoreEngine {
  final _state = StreamController<CoreConnectionState>.broadcast();
  final _logs = StreamController<CoreLogEntry>.broadcast();
  final _stats = StreamController<NativeStatsEvent>.broadcast();

  void emitLog(String line) => _logs.add(CoreLogEntry.parse(line));

  @override
  Stream<CoreConnectionState> get stateStream => _state.stream;

  @override
  Stream<CoreLogEntry> get logStream => _logs.stream;

  @override
  Stream<NativeStatsEvent> get nativeStatsStream => _stats.stream;

  @override
  Future<String?> checkConfig(String configJson) async => null;

  @override
  Future<String> getCoreVersion() async => 'test';

  @override
  Future<void> start({
    required String configJson,
    required AppSettings settings,
  }) async {}

  @override
  Future<void> stop() async {}

  @override
  void dispose() {
    _state.close();
    _logs.close();
    _stats.close();
  }
}

void main() {
  group('CoreLogEntry.sanitize & parse', () {
    test('strips UTF-8 BOM, ANSI color codes, OSC sequences, and CR', () {
      const raw =
          '\uFEFF\x1B[32mINFO\x1B[0m[0001] connected to \x1B[1;36m香港专线-01\x1B[0m\r\n';
      final cleaned = CoreLogEntry.sanitize(raw);
      expect(cleaned, 'INFO[0001] connected to 香港专线-01\n');

      final entry = CoreLogEntry.parse(raw);
      expect(entry.level, 'info');
      expect(entry.message, 'INFO[0001] connected to 香港专线-01');
    });

    test('detects warn/error/debug levels cleanly after stripping ANSI', () {
      final warn = CoreLogEntry.parse('\x1B[33mWARN\x1B[0m DNS 超时重试');
      expect(warn.level, 'warn');
      expect(warn.message, 'WARN DNS 超时重试');

      final err = CoreLogEntry.parse('\x1B[31mERROR\x1B[0m dial 失败: timeout');
      expect(err.level, 'error');
      expect(err.message, 'ERROR dial 失败: timeout');

      final dbg = CoreLogEntry.parse('\x1B[90mDEBUG\x1B[0m trace handshake');
      expect(dbg.level, 'debug');
      expect(dbg.message, 'DEBUG trace handshake');
    });

    test('strips stray C0 control characters while preserving UTF-8 text', () {
      const raw = '连接节点\x07\x08「日本东京」\x1B[0m成功\x00';
      expect(CoreLogEntry.sanitize(raw), '连接节点「日本东京」成功');
    });
  });

  group('LogsNotifier ring buffer & refresh', () {
    test('enforces maxEntries cap, trims oldest on setMaxEntries, and clears', () {
      final engine = _StubLogEngine();
      addTearDown(engine.dispose);

      final notifier = LogsNotifier(engine, initialMaxEntries: 120);
      addTearDown(notifier.dispose);

      for (var i = 0; i < 150; i++) {
        notifier.add('line-$i');
      }
      expect(notifier.state.length, 120);
      expect(notifier.state.first.message, 'line-30');
      expect(notifier.state.last.message, 'line-149');

      notifier.setMaxEntries(100);
      expect(notifier.state.length, 100);
      expect(notifier.state.first.message, 'line-50');
      expect(notifier.state.last.message, 'line-149');

      notifier.clear();
      expect(notifier.state, isEmpty);
    });

    test('refresh flushes pending stream entries and reloads from disk when empty', () async {
      final engine = _StubLogEngine();
      addTearDown(engine.dispose);

      final notifier = LogsNotifier(
        engine,
        initialMaxEntries: 100,
        loadFromDisk: (maxLines) async => [
          CoreLogEntry.parse('INFO disk-line-1'),
          CoreLogEntry.parse('WARN disk-line-2'),
        ],
      );
      addTearDown(notifier.dispose);

      // Empty buffer triggers disk reload.
      final reloadedCount = await notifier.refresh();
      expect(reloadedCount, 2);
      expect(notifier.state.map((e) => e.message), containsAll(['INFO disk-line-1', 'WARN disk-line-2']));

      // Stream emission coalesces and refresh flushes immediately.
      engine.emitLog('INFO live-line-3');
      await Future<void>.delayed(Duration.zero);
      final flushedCount = await notifier.refresh();
      expect(flushedCount, 3);
      expect(notifier.state.last.message, 'INFO live-line-3');
    });
  });

  group('LogFileService & AppSettings log fields', () {
    test('exports entries to logs/ and reads only trailing maxLines from sing-box.log', () async {
      final tempDir = await Directory.systemTemp.createTemp('sinbox_log_test_');
      try {
        final entries = [
          CoreLogEntry(
            timestamp: DateTime(2027, 1, 1, 12, 0, 1),
            level: 'info',
            message: 'started core',
          ),
          CoreLogEntry(
            timestamp: DateTime(2027, 1, 1, 12, 0, 2),
            level: 'error',
            message: 'dns timeout',
          ),
        ];

        final exported = await LogFileService.exportEntries(entries, baseDir: tempDir);
        expect(await exported.exists(), isTrue);
        expect(p.basename(exported.parent.path), 'logs');
        final content = await exported.readAsString();
        expect(content, contains('[2027-01-01 12:00:01] [INFO] started core'));
        expect(content, contains('[2027-01-01 12:00:02] [ERROR] dns timeout'));

        final logFile = File(p.join(tempDir.path, 'sing-box.log'));
        final lines = List.generate(30, (i) => 'INFO entry-$i').join('\n');
        await logFile.writeAsString(lines);

        final recent = await LogFileService.readRecentEntries(
          maxLines: 5,
          baseDir: tempDir,
        );
        expect(recent.length, 5);
        expect(recent.first.message, 'INFO entry-25');
        expect(recent.last.message, 'INFO entry-29');
      } finally {
        if (await tempDir.exists()) {
          await tempDir.delete(recursive: true);
        }
      }
    });

    test('AppSettings persists saveLogsToFile and clamps maxLogEntries', () {
      final defaults = AppSettings.defaults();
      expect(defaults.saveLogsToFile, isFalse);
      expect(defaults.maxLogEntries, 500);

      final updated = defaults.copyWith(saveLogsToFile: true, maxLogEntries: 1000);
      final restored = AppSettings.fromJson(updated.toJson());
      expect(restored.saveLogsToFile, isTrue);
      expect(restored.maxLogEntries, 1000);

      final lowClamped = AppSettings.fromJson({'maxLogEntries': 10});
      final highClamped = AppSettings.fromJson({'maxLogEntries': 99999});
      expect(lowClamped.maxLogEntries, 100);
      expect(highClamped.maxLogEntries, 2000);
    });
  });
}
