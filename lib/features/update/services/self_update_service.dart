import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import '../../../core/config/app_build_info.dart';

class IncomingCommit {
  const IncomingCommit({
    required this.hash,
    required this.subject,
    required this.date,
  });

  final String hash;
  final String subject;
  final String date;
}

class UpdateCheckResult {
  const UpdateCheckResult({
    required this.isGitRepo,
    required this.branch,
    required this.currentVersion,
    required this.remoteVersion,
    required this.hasUpdate,
    this.hasUncommittedChanges = false,
    this.dirtyFiles = const [],
    this.incomingCommits = const [],
    this.releaseNotes,
    this.downloadUrl,
    this.repoRoot,
    this.error,
  });

  final bool isGitRepo;
  final String branch;
  final String currentVersion;
  final String remoteVersion;
  final bool hasUpdate;
  final bool hasUncommittedChanges;
  final List<String> dirtyFiles;
  final List<IncomingCommit> incomingCommits;
  final String? releaseNotes;
  final String? downloadUrl;
  final String? repoRoot;
  final String? error;
}

class SelfUpdateService {
  const SelfUpdateService();

  Future<String?> _findGitRepoRoot() async {
    final starts = <Directory>[
      Directory.current,
      File(Platform.resolvedExecutable).parent,
    ];
    for (final start in starts) {
      var dir = start;
      for (var i = 0; i < 8; i++) {
        final gitMarker = File(p.join(dir.path, '.git'));
        final gitDir = Directory(p.join(dir.path, '.git'));
        if (await gitDir.exists() || await gitMarker.exists()) {
          return dir.path;
        }
        final parent = dir.parent;
        if (parent.path == dir.path) break;
        dir = parent;
      }
    }
    return null;
  }

  Future<UpdateCheckResult> checkForUpdates() async {
    final repoRoot = await _findGitRepoRoot();
    if (repoRoot != null && !Platform.isAndroid) {
      return _checkGitUpdate(repoRoot);
    }
    return _checkGithubApiUpdate();
  }

  Future<UpdateCheckResult> _checkGitUpdate(String repoRoot) async {
    try {
      final branchRes = await Process.run(
        'git',
        ['rev-parse', '--abbrev-ref', 'HEAD'],
        workingDirectory: repoRoot,
      );
      final branch = branchRes.exitCode == 0
          ? branchRes.stdout.toString().trim()
          : AppBuildInfo.defaultBranch;

      final localHashRes = await Process.run(
        'git',
        ['rev-parse', '--short', 'HEAD'],
        workingDirectory: repoRoot,
      );
      final localHash = localHashRes.exitCode == 0
          ? localHashRes.stdout.toString().trim()
          : AppBuildInfo.appCommit;

      final statusRes = await Process.run(
        'git',
        ['status', '--porcelain'],
        workingDirectory: repoRoot,
      );
      final dirtyFiles = statusRes.stdout
          .toString()
          .split(RegExp(r'\r?\n'))
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList();

      await Process.run(
        'git',
        ['fetch', 'origin', branch],
        workingDirectory: repoRoot,
      ).timeout(const Duration(seconds: 20));

      final remoteHashRes = await Process.run(
        'git',
        ['rev-parse', '--short', 'origin/$branch'],
        workingDirectory: repoRoot,
      );
      if (remoteHashRes.exitCode != 0) {
        return _checkGithubApiUpdate();
      }
      final remoteHash = remoteHashRes.stdout.toString().trim();

      final logRes = await Process.run(
        'git',
        ['log', 'HEAD..origin/$branch', '--pretty=format:%h|%s|%ci'],
        workingDirectory: repoRoot,
      );
      final commits = <IncomingCommit>[];
      if (logRes.exitCode == 0) {
        for (final line in logRes.stdout.toString().split(RegExp(r'\r?\n'))) {
          final trimmed = line.trim();
          if (trimmed.isEmpty) continue;
          final parts = trimmed.split('|');
          if (parts.length >= 3) {
            commits.add(
              IncomingCommit(
                hash: parts[0],
                subject: parts[1],
                date: parts[2],
              ),
            );
          }
        }
      }

      return UpdateCheckResult(
        isGitRepo: true,
        branch: branch,
        currentVersion: '${AppBuildInfo.appVersion} ($localHash)',
        remoteVersion: remoteHash,
        hasUpdate: commits.isNotEmpty,
        hasUncommittedChanges: dirtyFiles.isNotEmpty,
        dirtyFiles: dirtyFiles,
        incomingCommits: commits,
        repoRoot: repoRoot,
      );
    } catch (e) {
      return UpdateCheckResult(
        isGitRepo: true,
        branch: AppBuildInfo.defaultBranch,
        currentVersion: '${AppBuildInfo.appVersion} (${AppBuildInfo.appCommit})',
        remoteVersion: 'unknown',
        hasUpdate: false,
        repoRoot: repoRoot,
        error: e.toString(),
      );
    }
  }

  Future<UpdateCheckResult> _checkGithubApiUpdate() async {
    const owner = AppBuildInfo.githubOwner;
    const repo = AppBuildInfo.githubRepo;
    final currentCommit = AppBuildInfo.appCommit == 'dev'
        ? 'dev'
        : AppBuildInfo.appCommit.substring(
            0,
            AppBuildInfo.appCommit.length > 7 ? 7 : AppBuildInfo.appCommit.length,
          );
    try {
      final relRes = await http
          .get(
            Uri.parse('https://api.github.com/repos/$owner/$repo/releases/latest'),
            headers: const {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 15));

      if (relRes.statusCode == 200) {
        final rel = jsonDecode(relRes.body) as Map<String, dynamic>;
        final tag = (rel['tag_name'] ?? '').toString();
        final normalizedRemote = tag.startsWith('v') ? tag.substring(1) : tag;
        final hasUpdate = _compareSemver(normalizedRemote, AppBuildInfo.appVersion) > 0;

        String? downloadUrl = (rel['html_url'] ?? '').toString();
        final assets = rel['assets'] as List? ?? const [];
        for (final asset in assets) {
          if (asset is! Map) continue;
          final name = (asset['name'] ?? '').toString().toLowerCase();
          if (Platform.isAndroid && name.contains('arm64') && name.endsWith('.apk')) {
            downloadUrl = asset['browser_download_url']?.toString();
            break;
          }
          if (Platform.isWindows && name.contains('windows') && name.endsWith('.zip')) {
            downloadUrl = asset['browser_download_url']?.toString();
            break;
          }
        }

        return UpdateCheckResult(
          isGitRepo: false,
          branch: AppBuildInfo.defaultBranch,
          currentVersion: '${AppBuildInfo.appVersion} ($currentCommit)',
          remoteVersion: tag.isEmpty ? AppBuildInfo.appVersion : tag,
          hasUpdate: hasUpdate,
          releaseNotes: rel['body']?.toString(),
          downloadUrl: downloadUrl,
        );
      }

      // Fallback to latest commit on default branch
      final commitRes = await http
          .get(
            Uri.parse(
              'https://api.github.com/repos/$owner/$repo/commits/${AppBuildInfo.defaultBranch}',
            ),
            headers: const {'Accept': 'application/vnd.github+json'},
          )
          .timeout(const Duration(seconds: 15));
      if (commitRes.statusCode == 200) {
        final data = jsonDecode(commitRes.body) as Map<String, dynamic>;
        final sha = (data['sha'] ?? '').toString();
        final shortSha = sha.length > 7 ? sha.substring(0, 7) : sha;
        final commitObj = Map<String, dynamic>.from(data['commit'] as Map? ?? const {});
        final message = (commitObj['message'] ?? '').toString().split('\n').first;
        final author = Map<String, dynamic>.from(commitObj['author'] as Map? ?? const {});
        final date = (author['date'] ?? '').toString();
        final differs = currentCommit != 'dev' &&
            shortSha.isNotEmpty &&
            !sha.startsWith(AppBuildInfo.appCommit);
        return UpdateCheckResult(
          isGitRepo: false,
          branch: AppBuildInfo.defaultBranch,
          currentVersion: '${AppBuildInfo.appVersion} ($currentCommit)',
          remoteVersion: shortSha,
          hasUpdate: differs,
          incomingCommits: differs
              ? [IncomingCommit(hash: shortSha, subject: message, date: date)]
              : const [],
          downloadUrl: '${AppBuildInfo.githubRepoUrl}/releases',
        );
      }

      return UpdateCheckResult(
        isGitRepo: false,
        branch: AppBuildInfo.defaultBranch,
        currentVersion: '${AppBuildInfo.appVersion} ($currentCommit)',
        remoteVersion: 'unknown',
        hasUpdate: false,
        error: 'GitHub API HTTP ${relRes.statusCode}',
      );
    } catch (e) {
      return UpdateCheckResult(
        isGitRepo: false,
        branch: AppBuildInfo.defaultBranch,
        currentVersion: '${AppBuildInfo.appVersion} ($currentCommit)',
        remoteVersion: 'unknown',
        hasUpdate: false,
        error: e.toString(),
      );
    }
  }

  /// Safely fast-forwards the git repository without overwriting local edits.
  Future<String> applyGitUpdate(UpdateCheckResult check) async {
    final repoRoot = check.repoRoot;
    if (!check.isGitRepo || repoRoot == null) {
      throw StateError('Not running from a Git repository checkout');
    }
    if (check.hasUncommittedChanges) {
      throw StateError(
        'Uncommitted local changes detected. Commit or stash before updating.',
      );
    }

    final pullRes = await Process.run(
      'git',
      ['pull', '--ff-only', 'origin', check.branch],
      workingDirectory: repoRoot,
    );
    if (pullRes.exitCode != 0) {
      final err = '${pullRes.stderr}\n${pullRes.stdout}'.trim();
      throw StateError(err.isEmpty ? 'git pull --ff-only failed' : err);
    }
    return pullRes.stdout.toString().trim();
  }

  /// Relaunches the current desktop executable detached and exits cleanly.
  Future<void> relaunchCurrentApp() async {
    if (!Platform.isWindows) return;
    final exe = Platform.resolvedExecutable;
    if (await File(exe).exists()) {
      await Process.start(
        exe,
        const [],
        mode: ProcessStartMode.detached,
      );
      exit(0);
    }
  }

  static int _compareSemver(String a, String b) {
    final pa = a.split('+').first.split('-').first.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final pb = b.split('+').first.split('-').first.split('.').map((e) => int.tryParse(e) ?? 0).toList();
    final len = pa.length > pb.length ? pa.length : pb.length;
    for (var i = 0; i < len; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }
}
