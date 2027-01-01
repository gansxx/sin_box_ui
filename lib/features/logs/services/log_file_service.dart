import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/services/core_engine.dart';

class LogFileService {
  const LogFileService._();

  static const int maxLogFileBytes = 5 * 1024 * 1024; // 5 MB
  static const int maxTailReadBytes = 256 * 1024; // 256 KB

  static Future<Directory> resolveSupportDir({Directory? baseDir}) async {
    final dir = baseDir ?? await getApplicationSupportDirectory();
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  static Future<File> exportEntries(
    List<CoreLogEntry> entries, {
    Directory? baseDir,
  }) async {
    final root = await resolveSupportDir(baseDir: baseDir);
    final logsDir = Directory(p.join(root.path, 'logs'));
    if (!await logsDir.exists()) {
      await logsDir.create(recursive: true);
    }
    final stamp = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
    final file = File(p.join(logsDir.path, 'sinbox_$stamp.log'));
    final tsFmt = DateFormat('yyyy-MM-dd HH:mm:ss');
    final buf = StringBuffer();
    for (final entry in entries) {
      buf.writeln(
        '[${tsFmt.format(entry.timestamp)}] [${entry.level.toUpperCase()}] ${entry.message}',
      );
    }
    await file.writeAsString(buf.toString(), encoding: utf8, flush: true);
    return file;
  }

  static Future<List<CoreLogEntry>> readRecentEntries({
    required int maxLines,
    Directory? baseDir,
  }) async {
    if (maxLines <= 0) return const [];
    final root = await resolveSupportDir(baseDir: baseDir);
    final candidates = [
      File(p.join(root.path, 'sing-box.log')),
      File(p.join(root.path, 'sing-box-tun.log')),
    ];

    File? latestFile;
    DateTime? latestModified;
    for (final candidate in candidates) {
      try {
        if (!await candidate.exists()) continue;
        final stat = await candidate.stat();
        if (stat.size <= 0) continue;
        if (latestModified == null || stat.modified.isAfter(latestModified)) {
          latestModified = stat.modified;
          latestFile = candidate;
        }
      } catch (_) {}
    }

    if (latestFile == null) return const [];

    try {
      final raf = await latestFile.open();
      try {
        final len = await raf.length();
        if (len <= 0) return const [];
        final start = math.max(0, len - maxTailReadBytes);
        await raf.setPosition(start);
        var bytes = await raf.read(len - start);
        if (start == 0 &&
            bytes.length >= 3 &&
            bytes[0] == 0xEF &&
            bytes[1] == 0xBB &&
            bytes[2] == 0xBF) {
          bytes = bytes.sublist(3);
        }
        final text = const Utf8Decoder(allowMalformed: true).convert(bytes);
        var lines = const LineSplitter().convert(text);
        if (start > 0 && lines.isNotEmpty) {
          // Drop potentially truncated leading partial line after seeking.
          lines = lines.sublist(1);
        }
        final cleaned = <String>[];
        for (final line in lines) {
          final c = CoreLogEntry.sanitize(line).trim();
          if (c.isNotEmpty) cleaned.add(c);
        }
        final slice = cleaned.length > maxLines
            ? cleaned.sublist(cleaned.length - maxLines)
            : cleaned;
        return slice.map(CoreLogEntry.parse).toList(growable: false);
      } finally {
        await raf.close();
      }
    } catch (_) {
      return const [];
    }
  }
}
