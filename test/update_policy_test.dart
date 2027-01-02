import 'package:flutter_test/flutter_test.dart';
import 'package:sin_box_ui/features/core/services/local_proxy_helper.dart';
import 'package:sin_box_ui/features/update/services/app_update_policy.dart';
import 'package:sin_box_ui/features/update/services/self_update_service.dart';

void main() {
  group('AppUpdatePolicy', () {
    test('parses and compares semver cleanly', () {
      expect(AppUpdatePolicy.isNewerVersion('v1.2.0', '1.1.0'), isTrue);
      expect(AppUpdatePolicy.isNewerVersion('1.1.1', '1.1.0'), isTrue);
      expect(AppUpdatePolicy.isNewerVersion('v1.1.0', '1.1.0'), isFalse);
      expect(AppUpdatePolicy.isNewerVersion('v1.0.9', '1.1.0'), isFalse);
      expect(AppUpdatePolicy.isNewerVersion('invalid', '1.1.0'), isFalse);
      expect(AppUpdatePolicy.isNewerVersion('v1.2.0', '1.1.0+1100'), isTrue);
    });

    test('validates trusted GitHub HTTPS download URLs strictly', () {
      expect(
        AppUpdatePolicy.isTrustedGitHubDownloadUrl(
          'https://github.com/gansxx/sin_box_ui/releases/download/v1.1.0/app.apk',
        ),
        isTrue,
      );
      expect(
        AppUpdatePolicy.isTrustedGitHubDownloadUrl(
          'https://objects.githubusercontent.com/github-production-release-asset/123',
        ),
        isTrue,
      );
      expect(
        AppUpdatePolicy.isTrustedGitHubDownloadUrl(
          'http://github.com/gansxx/sin_box_ui/releases/download/v1.1.0/app.apk',
        ),
        isFalse,
      );
      expect(
        AppUpdatePolicy.isTrustedGitHubDownloadUrl(
          'https://evil.example.com/github.com/app.apk',
        ),
        isFalse,
      );
    });

    test('normalizes SHA-256 digests and rejects invalid formats', () {
      const hex =
          '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
      expect(AppUpdatePolicy.normalizeSha256Digest('sha256:$hex'), hex);
      expect(AppUpdatePolicy.normalizeSha256Digest('SHA256:${hex.toUpperCase()}'), hex);
      expect(AppUpdatePolicy.normalizeSha256Digest('md5:1234'), isNull);
      expect(AppUpdatePolicy.normalizeSha256Digest(null), isNull);
    });

    test('selects ABI-matched signed APK and skips unsigned/debug APKs', () {
      const assets = [
        ReleaseAssetInfo(
          name: 'SinBoxUI-v1.1.0-android-arm64-v8a-unsigned.apk',
          downloadUrl: 'https://github.com/gansxx/sin_box_ui/releases/download/v1.1.0/unsigned.apk',
          sizeBytes: 100,
        ),
        ReleaseAssetInfo(
          name: 'SinBoxUI-v1.1.0-android-arm64-v8a-debug.apk',
          downloadUrl: 'https://github.com/gansxx/sin_box_ui/releases/download/v1.1.0/debug.apk',
          sizeBytes: 100,
        ),
        ReleaseAssetInfo(
          name: 'SinBoxUI-v1.1.0-android-x86_64-release.apk',
          downloadUrl: 'https://github.com/gansxx/sin_box_ui/releases/download/v1.1.0/x86_64.apk',
          sizeBytes: 100,
        ),
        ReleaseAssetInfo(
          name: 'SinBoxUI-v1.1.0-android-arm64-v8a-release.apk',
          downloadUrl: 'https://github.com/gansxx/sin_box_ui/releases/download/v1.1.0/arm64.apk',
          sizeBytes: 100,
        ),
      ];
      final armPick = AppUpdatePolicy.selectAndroidApkAsset(
        assets,
        supportedAbis: const ['arm64-v8a', 'armeabi-v7a'],
      );
      expect(armPick?.name, 'SinBoxUI-v1.1.0-android-arm64-v8a-release.apk');

      final x86Pick = AppUpdatePolicy.selectAndroidApkAsset(
        assets,
        supportedAbis: const ['x86_64'],
      );
      expect(x86Pick?.name, 'SinBoxUI-v1.1.0-android-x86_64-release.apk');
    });

    test('selects trusted Windows zip asset', () {
      const assets = [
        ReleaseAssetInfo(
          name: 'SinBoxUI-windows-x64.zip',
          downloadUrl: 'https://github.com/gansxx/sin_box_ui/releases/download/v1.1.0/SinBoxUI-windows-x64.zip',
          sizeBytes: 500,
        ),
      ];
      expect(
        AppUpdatePolicy.selectWindowsZipAsset(assets)?.name,
        'SinBoxUI-windows-x64.zip',
      );
    });

    test('builds deterministic standalone Windows updater arguments', () {
      final args = SelfUpdateService.buildWindowsUpdaterArgs(
        repo: 'gansxx/sin_box_ui',
        currentVersion: '1.2.0',
        targetDir: r'C:\Apps\SinBoxUI',
        exeName: 'sin_box_ui.exe',
        waitPid: 1234,
        assetUrl: 'https://github.com/gansxx/sin_box_ui/releases/download/v1.3.0/SinBoxUI-windows-x64.zip',
        remoteVersion: 'v1.3.0',
        proxyUrl: 'http://127.0.0.1:10808',
        applyZipPath: r'C:\Temp\update.zip',
        sha256Digest: '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
        logFile: r'C:\Temp\updater.log',
        force: true,
        relocated: true,
      );
      expect(args, contains('--relocated'));
      expect(args, contains('--repo'));
      expect(args, contains('gansxx/sin_box_ui'));
      expect(args, contains('--current-version'));
      expect(args, contains('1.2.0'));
      expect(args, contains('--wait-pid'));
      expect(args, contains('1234'));
      expect(args, contains('--asset-url'));
      expect(args, contains('--remote-version'));
      expect(args, contains('v1.3.0'));
      expect(args, contains('--proxy'));
      expect(args, contains('http://127.0.0.1:10808'));
      expect(args, contains('--apply-zip'));
      expect(args, contains(r'C:\Temp\update.zip'));
      expect(args, contains('--sha256'));
      expect(args, contains('--log-file'));
      expect(args, contains('--force'));
    });

    test('LocalProxyHelper normalizes proxy URLs and WinINET syntax', () {
      expect(LocalProxyHelper.normalizeHostPort('http://127.0.0.1:10808/'), '127.0.0.1:10808');
      expect(LocalProxyHelper.normalizeHostPort('socks5://127.0.0.1:7890'), '127.0.0.1:7890');
      expect(
        LocalProxyHelper.normalizeHostPort('http=127.0.0.1:7890;https=127.0.0.1:7897'),
        '127.0.0.1:7890',
      );
      expect(LocalProxyHelper.normalizeHostPort('invalid'), isNull);
    });
  });
}
