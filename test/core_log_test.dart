import 'package:flutter_test/flutter_test.dart';
import 'package:sin_box_ui/features/core/services/core_engine.dart';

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
}
