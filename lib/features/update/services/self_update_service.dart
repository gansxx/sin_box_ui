import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/config/app_build_info.dart';
import '../../core/services/local_proxy_helper.dart';
import 'app_update_policy.dart';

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
    this.releasePageUrl,
    this.selectedAsset,
    this.repoRoot,
    this.transportRoute,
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
  final String? releasePageUrl;
  final ReleaseAssetInfo? selectedAsset;
  final String? repoRoot;
  final String? transportRoute;
  final String? error;
}

class SelfUpdateService {
  const SelfUpdateService();

  static const MethodChannel _updaterChannel =
      MethodChannel('com.gansxx.sinboxui/updater');
  static const EventChannel _updaterEvents =
      EventChannel('com.gansxx.sinboxui/updater_events');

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

  Future<UpdateCheckResult> checkForUpdates({
    bool preferReleases = false,
    int? localProxyPort,
    bool preferProxy = false,
  }) async {
    if (!preferReleases && !Platform.isAndroid) {
      final repoRoot = await _findGitRepoRoot();
      if (repoRoot != null) {
        return _checkGitUpdate(
          repoRoot,
          localProxyPort: localProxyPort,
          preferProxy: preferProxy,
        );
      }
    }
    return _checkGithubApiUpdate(
      localProxyPort: localProxyPort,
      preferProxy: preferProxy,
    );
  }

  Future<UpdateCheckResult> _checkGitUpdate(
    String repoRoot, {
    int? localProxyPort,
    bool preferProxy = false,
  }) async {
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
        return _checkGithubApiUpdate(
          localProxyPort: localProxyPort,
          preferProxy: preferProxy,
        );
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
        releasePageUrl: '${AppBuildInfo.githubRepoUrl}/releases/latest',
        repoRoot: repoRoot,
      );
    } catch (e) {
      return UpdateCheckResult(
        isGitRepo: true,
        branch: AppBuildInfo.defaultBranch,
        currentVersion: '${AppBuildInfo.appVersion} (${AppBuildInfo.appCommit})',
        remoteVersion: 'unknown',
        hasUpdate: false,
        releasePageUrl: '${AppBuildInfo.githubRepoUrl}/releases/latest',
        repoRoot: repoRoot,
        error: e.toString(),
      );
    }
  }

  Future<List<String>> _getAndroidAbis() async {
    if (!Platform.isAndroid) return const [];
    try {
      final res =
          await _updaterChannel.invokeListMethod<String>('getDeviceAbis');
      if (res != null && res.isNotEmpty) return res;
    } catch (_) {}
    return const ['arm64-v8a'];
  }

  Future<UpdateCheckResult> _checkGithubApiUpdate({
    int? localProxyPort,
    bool preferProxy = false,
  }) async {
    const owner = AppBuildInfo.githubOwner;
    const repo = AppBuildInfo.githubRepo;
    final currentCommit = AppBuildInfo.appCommit == 'dev'
        ? 'dev'
        : AppBuildInfo.appCommit.substring(
            0,
            AppBuildInfo.appCommit.length > 7
                ? 7
                : AppBuildInfo.appCommit.length,
          );
    try {
      final relRes = await LocalProxyHelper.getBytesWithProxyFallback(
        Uri.parse('https://api.github.com/repos/$owner/$repo/releases/latest'),
        headers: const {
          'Accept': 'application/vnd.github+json',
          'X-GitHub-Api-Version': '2022-11-28',
          'User-Agent': 'SingBoxUI/${AppBuildInfo.appVersion}',
        },
        preferredMixedPort: localProxyPort,
        preferProxy: preferProxy,
        timeout: const Duration(seconds: 15),
      );

      if (relRes.statusCode == 200) {
        final rel = jsonDecode(utf8.decode(relRes.bodyBytes)) as Map<String, dynamic>;
        final tag = (rel['tag_name'] ?? '').toString().trim();
        final hasUpdate =
            AppUpdatePolicy.isNewerVersion(tag, AppBuildInfo.appVersion);
        final htmlUrl = (rel['html_url'] ?? '').toString().isNotEmpty
            ? (rel['html_url'] as String)
            : '${AppBuildInfo.githubRepoUrl}/releases/latest';

        final rawAssets = rel['assets'] as List? ?? const [];
        final parsedAssets = <ReleaseAssetInfo>[];
        for (final asset in rawAssets) {
          if (asset is! Map) continue;
          final name = (asset['name'] ?? '').toString().trim();
          final dlUrl = (asset['browser_download_url'] ?? '').toString().trim();
          if (name.isEmpty || dlUrl.isEmpty) continue;
          parsedAssets.add(
            ReleaseAssetInfo(
              name: name,
              downloadUrl: dlUrl,
              sizeBytes: (asset['size'] as num?)?.toInt() ?? 0,
              sha256Digest: AppUpdatePolicy.normalizeSha256Digest(
                asset['digest']?.toString(),
              ),
            ),
          );
        }

        ReleaseAssetInfo? selected;
        if (Platform.isAndroid) {
          final abis = await _getAndroidAbis();
          selected = AppUpdatePolicy.selectAndroidApkAsset(
            parsedAssets,
            supportedAbis: abis,
          );
        } else if (Platform.isWindows) {
          selected = AppUpdatePolicy.selectWindowsZipAsset(parsedAssets);
        }

        return UpdateCheckResult(
          isGitRepo: false,
          branch: AppBuildInfo.defaultBranch,
          currentVersion: '${AppBuildInfo.appVersion} ($currentCommit)',
          remoteVersion: tag.isEmpty ? AppBuildInfo.appVersion : tag,
          hasUpdate: hasUpdate,
          releaseNotes: rel['body']?.toString(),
          downloadUrl: selected?.downloadUrl ?? htmlUrl,
          releasePageUrl: htmlUrl,
          selectedAsset: selected,
          transportRoute: relRes.routeLabel,
        );
      }

      return UpdateCheckResult(
        isGitRepo: false,
        branch: AppBuildInfo.defaultBranch,
        currentVersion: '${AppBuildInfo.appVersion} ($currentCommit)',
        remoteVersion: 'unknown',
        hasUpdate: false,
        releasePageUrl: '${AppBuildInfo.githubRepoUrl}/releases/latest',
        transportRoute: relRes.routeLabel,
        error: 'GitHub Releases API HTTP ${relRes.statusCode}',
      );
    } catch (e) {
      return UpdateCheckResult(
        isGitRepo: false,
        branch: AppBuildInfo.defaultBranch,
        currentVersion: '${AppBuildInfo.appVersion} ($currentCommit)',
        remoteVersion: 'unknown',
        hasUpdate: false,
        releasePageUrl: '${AppBuildInfo.githubRepoUrl}/releases/latest',
        error: e.toString(),
      );
    }
  }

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

  /// Builds deterministic CLI arguments for `sin_box_updater.exe`.
  static List<String> buildWindowsUpdaterArgs({
    required String repo,
    required String currentVersion,
    required String targetDir,
    required String exeName,
    required int waitPid,
    String? assetUrl,
    String? remoteVersion,
    String? proxyUrl,
    String? applyZipPath,
    String? sha256Digest,
    String? logFile,
    bool force = false,
    bool relocated = true,
  }) {
    return <String>[
      if (relocated) '--relocated',
      '--repo',
      repo,
      '--current-version',
      currentVersion,
      '--target-dir',
      targetDir,
      '--exe',
      exeName,
      '--wait-pid',
      '$waitPid',
      if (assetUrl != null && assetUrl.isNotEmpty) ...['--asset-url', assetUrl],
      if (remoteVersion != null && remoteVersion.isNotEmpty) ...[
        '--remote-version',
        remoteVersion,
      ],
      if (proxyUrl != null && proxyUrl.isNotEmpty) ...['--proxy', proxyUrl],
      if (applyZipPath != null && applyZipPath.isNotEmpty) ...[
        '--apply-zip',
        applyZipPath,
      ],
      if (sha256Digest != null && sha256Digest.isNotEmpty) ...[
        '--sha256',
        sha256Digest,
      ],
      if (logFile != null && logFile.isNotEmpty) ...['--log-file', logFile],
      if (force) '--force',
    ];
  }

  Future<String?> findWindowsUpdaterExe() async {
    if (!Platform.isWindows) return null;
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final candidates = <String>[
      p.join(exeDir, 'sin_box_updater.exe'),
      p.join(
        Directory.current.path,
        'build',
        'windows',
        'x64',
        'runner',
        'Release',
        'sin_box_updater.exe',
      ),
    ];
    for (final c in candidates) {
      if (await File(c).exists()) return c;
    }
    return null;
  }

  /// Copies `sin_box_updater.exe` into %TEMP% and launches it detached so it
  /// can upgrade the entire application directory (including itself) cleanly.
  Future<void> launchExternalWindowsUpdater({
    ReleaseAssetInfo? asset,
    String? proxyUrl,
    String? remoteVersion,
    required Future<void> Function() onBeforeExit,
    bool force = false,
    bool exitApp = true,
  }) async {
    if (!Platform.isWindows) {
      throw UnsupportedError('External updater is only supported on Windows.');
    }
    if (asset != null &&
        !AppUpdatePolicy.isTrustedGitHubDownloadUrl(asset.downloadUrl)) {
      throw StateError('Untrusted download URL: ${asset.downloadUrl}');
    }

    final updaterSrc = await findWindowsUpdaterExe();
    if (updaterSrc == null) {
      throw StateError(
        'sin_box_updater.exe not found next to ${Platform.resolvedExecutable}',
      );
    }

    final tmpRoot = await getTemporaryDirectory();
    final workDir = Directory(p.join(tmpRoot.path, 'sin_box_ui_updater'));
    if (!await workDir.exists()) {
      await workDir.create(recursive: true);
    }
    final relocatedExe = p.join(workDir.path, 'sin_box_updater.exe');
    await File(updaterSrc).copy(relocatedExe);

    final exePath = Platform.resolvedExecutable;
    final targetDir = p.dirname(exePath);
    final exeName = p.basename(exePath);
    final logFile = p.join(workDir.path, 'updater.log');

    final args = buildWindowsUpdaterArgs(
      repo: '${AppBuildInfo.githubOwner}/${AppBuildInfo.githubRepo}',
      currentVersion: AppBuildInfo.appVersion,
      targetDir: targetDir,
      exeName: exeName,
      waitPid: exitApp ? pid : 0,
      assetUrl: asset?.downloadUrl,
      remoteVersion: remoteVersion,
      proxyUrl: proxyUrl,
      sha256Digest: AppUpdatePolicy.normalizeSha256Digest(asset?.sha256Digest),
      logFile: logFile,
      force: force,
    );

    if (exitApp) {
      await onBeforeExit();
    }

    await Process.start(
      relocatedExe,
      args,
      workingDirectory: workDir.path,
      mode: ProcessStartMode.detached,
    );

    if (exitApp) {
      exit(0);
    }
  }

  /// Opens a trusted https:// release page in the system browser.
  Future<void> openReleasePageInBrowser(String url) async {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme.toLowerCase() != 'https') {
      throw StateError('Only https:// URLs can be opened.');
    }
    if (Platform.isWindows) {
      await Process.start(
        'cmd',
        ['/c', 'start', '', trimmed],
        runInShell: true,
        mode: ProcessStartMode.detached,
      );
    } else if (Platform.isAndroid) {
      await _updaterChannel.invokeMethod<bool>('openUrl', {'url': trimmed});
    }
  }

  /// Downloads a trusted GitHub Windows Release ZIP **before** disconnecting
  /// `sing-box`, verifies SHA-256 locally, and then hands off the verified ZIP
  /// to the relocated native `sin_box_updater.exe` (`--apply-zip`) so the entire
  /// install directory (including `sin_box_updater.exe`, `debug.exe`, and
  /// `sing-box.exe`) is cleanly replaced even when `SinBox UI` is the only proxy.
  Future<void> downloadAndApplyWindowsRelease(
    ReleaseAssetInfo asset, {
    required Future<void> Function() onBeforeExit,
    int? localProxyPort,
    bool preferProxy = false,
    String? remoteVersion,
    void Function(double progress)? onProgress,
    void Function(double progress, String detail)? onProgressDetail,
  }) async {
    if (!AppUpdatePolicy.isTrustedGitHubDownloadUrl(asset.downloadUrl)) {
      throw StateError('Untrusted download URL: ${asset.downloadUrl}');
    }

    final tmpRoot = await getTemporaryDirectory();
    final updateDir = Directory(p.join(tmpRoot.path, 'sin_box_ui_update'));
    if (await updateDir.exists()) {
      await updateDir.delete(recursive: true);
    }
    await updateDir.create(recursive: true);

    final safeName = asset.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final zipFile = File(p.join(updateDir.path, safeName));
    final extractDir = Directory(p.join(updateDir.path, 'extracted'));

    // Build proxy candidates while sing-box is still running!
    final proxies = await LocalProxyHelper.detectProxyCandidates(
      preferredMixedPort: localProxyPort,
    );
    final routes = <String?>[];
    if (preferProxy && proxies.isNotEmpty) {
      routes.addAll(proxies);
      routes.add(null);
    } else {
      routes.add(null);
      routes.addAll(proxies);
    }

    Object? lastErr;
    bool downloadedOk = false;
    for (final proxy in routes) {
      final routeLabel = proxy == null ? '直连' : '代理 $proxy';
      for (var attempt = 0; attempt < 2; attempt++) {
        final client = HttpClient()
          ..connectionTimeout = const Duration(seconds: 15);
        client.findProxy = (_) => proxy == null ? 'DIRECT' : 'PROXY $proxy';
        var currentUrl = asset.downloadUrl;
        HttpClientResponse? activeResponse;
        try {
          for (var hop = 0; hop < 5; hop++) {
            if (!AppUpdatePolicy.isTrustedGitHubDownloadUrl(currentUrl)) {
              throw StateError('Untrusted redirect target: $currentUrl');
            }
            final req = await client
                .getUrl(Uri.parse(currentUrl))
                .timeout(const Duration(seconds: 20));
            req.followRedirects = false;
            req.headers.set(
              HttpHeaders.userAgentHeader,
              'SingBoxUI/${AppBuildInfo.appVersion}',
            );
            final res = await req.close().timeout(const Duration(seconds: 20));
            if (res.statusCode >= 300 && res.statusCode < 400) {
              final loc = res.headers.value(HttpHeaders.locationHeader);
              await res.drain<void>();
              if (loc == null || loc.isEmpty) {
                throw StateError('Redirect missing Location header');
              }
              currentUrl = Uri.parse(currentUrl).resolve(loc).toString();
              continue;
            }
            if (res.statusCode < 200 || res.statusCode >= 300) {
              throw StateError('Download failed (HTTP ${res.statusCode})');
            }
            activeResponse = res;
            break;
          }
          if (activeResponse == null) {
            throw StateError('Too many redirects downloading Windows update');
          }

          final total = activeResponse.contentLength > 0
              ? activeResponse.contentLength
              : asset.sizeBytes;
          var downloaded = 0;
          final sw = Stopwatch()..start();
          var lastReportMs = 0;
          final sink = zipFile.openWrite();
          try {
            await for (final chunk
                in activeResponse.timeout(const Duration(seconds: 30))) {
              sink.add(chunk);
              downloaded += chunk.length;
              if (total > 0) {
                final elapsedMs = sw.elapsedMilliseconds;
                if (elapsedMs - lastReportMs >= 250 || downloaded >= total) {
                  lastReportMs = elapsedMs;
                  final ratio = (downloaded / total).clamp(0.0, 1.0);
                  final bytesPerSec = elapsedMs > 0
                      ? (downloaded * 1000.0) / elapsedMs
                      : 0.0;
                  final speedStr = bytesPerSec >= 1024 * 1024
                      ? '${(bytesPerSec / (1024 * 1024)).toStringAsFixed(1)} MB/s'
                      : '${(bytesPerSec / 1024).toStringAsFixed(0)} KB/s';
                  final doneMb = (downloaded / (1024 * 1024)).toStringAsFixed(1);
                  final totalMb = (total / (1024 * 1024)).toStringAsFixed(1);
                  final detail =
                      '${(ratio * 100).toStringAsFixed(0)}% ($doneMb / $totalMb MB) · $speedStr [$routeLabel]';
                  onProgress?.call(ratio);
                  onProgressDetail?.call(ratio, detail);
                }
              }
            }
            await sink.flush();
          } finally {
            await sink.close();
          }
          downloadedOk = true;
          break;
        } catch (e) {
          lastErr = e;
          if (await zipFile.exists()) {
            try {
              await zipFile.delete();
            } catch (_) {}
          }
        } finally {
          client.close(force: true);
        }
      }
      if (downloadedOk) break;
    }

    if (!downloadedOk) {
      throw StateError('Windows update download failed: $lastErr');
    }

    final expected = AppUpdatePolicy.normalizeSha256Digest(asset.sha256Digest);
    if (expected != null) {
      onProgressDetail?.call(1.0, '正在校验 SHA-256...');
      final digest = await sha256.bind(zipFile.openRead()).first;
      final actual = digest.toString().toLowerCase();
      if (actual != expected) {
        try {
          await zipFile.delete();
        } catch (_) {}
        throw StateError('SHA-256 mismatch (expected $expected, got $actual)');
      }
    }

    final exePath = Platform.resolvedExecutable;
    final exeDir = p.dirname(exePath);
    final exeName = p.basename(exePath);

    // Prefer native relocated sin_box_updater.exe with --apply-zip (no network needed after disconnect!)
    final updaterSrc = await findWindowsUpdaterExe();
    if (updaterSrc != null) {
      final workDir = Directory(p.join(tmpRoot.path, 'sin_box_ui_updater'));
      if (!await workDir.exists()) {
        await workDir.create(recursive: true);
      }
      final relocatedExe = p.join(workDir.path, 'sin_box_updater.exe');
      await File(updaterSrc).copy(relocatedExe);
      final logFile = p.join(workDir.path, 'updater.log');
      final args = buildWindowsUpdaterArgs(
        repo: '${AppBuildInfo.githubOwner}/${AppBuildInfo.githubRepo}',
        currentVersion: AppBuildInfo.appVersion,
        targetDir: exeDir,
        exeName: exeName,
        waitPid: pid,
        remoteVersion: remoteVersion,
        applyZipPath: zipFile.path,
        sha256Digest: expected,
        logFile: logFile,
      );
      await onBeforeExit();
      await Process.start(
        relocatedExe,
        args,
        workingDirectory: workDir.path,
        mode: ProcessStartMode.detached,
      );
      exit(0);
    }

    await extractDir.create(recursive: true);
    final expandRes = await Process.run('powershell', [
      '-NoProfile',
      '-ExecutionPolicy',
      'Bypass',
      '-Command',
      "Expand-Archive -LiteralPath '${zipFile.path.replaceAll("'", "''")}' -DestinationPath '${extractDir.path.replaceAll("'", "''")}' -Force",
    ]);
    if (expandRes.exitCode != 0) {
      throw StateError('Failed to extract update zip: ${expandRes.stderr}');
    }

    final scriptFile = File(p.join(updateDir.path, 'apply_update.ps1'));
    await scriptFile.writeAsString('''
param()
\$pidToWait = $pid
for (\$i = 0; \$i -lt 40; \$i++) {
  if (-not (Get-Process -Id \$pidToWait -ErrorAction SilentlyContinue)) { break }
  Start-Sleep -Milliseconds 250
}
Copy-Item -Path "${extractDir.path}\\*" -Destination "$exeDir" -Recurse -Force
Start-Process -FilePath "${p.join(exeDir, exeName)}"
''');

    await onBeforeExit();
    await Process.start(
      'powershell',
      ['-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', scriptFile.path],
      mode: ProcessStartMode.detached,
    );
    exit(0);
  }

  Future<void> downloadAndInstallAndroidRelease(
    ReleaseAssetInfo asset, {
    void Function(double progress)? onProgress,
  }) async {
    final canInstall =
        await _updaterChannel.invokeMethod<bool>('canInstallPackages') ?? false;
    if (!canInstall) {
      await _updaterChannel.invokeMethod<void>('openInstallPermissionSettings');
      throw StateError(
        'Please allow "Install unknown apps" for SingBox UI, then tap Install again.',
      );
    }

    StreamSubscription<dynamic>? sub;
    if (onProgress != null) {
      sub = _updaterEvents.receiveBroadcastStream().listen((event) {
        if (event is Map && event['type'] == 'progress') {
          final done = (event['downloaded'] as num?)?.toDouble() ?? 0;
          final total = (event['total'] as num?)?.toDouble() ?? 0;
          if (total > 0) {
            onProgress((done / total).clamp(0.0, 1.0));
          }
        }
      });
    }
    try {
      await _updaterChannel.invokeMethod<bool>('downloadAndInstallApk', {
        'url': asset.downloadUrl,
        'fileName': asset.name,
        'sha256': asset.sha256Digest,
      });
    } finally {
      await sub?.cancel();
    }
  }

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
}
