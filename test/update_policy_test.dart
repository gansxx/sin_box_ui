import 'package:flutter_test/flutter_test.dart';
import 'package:sin_box_ui/features/update/services/app_update_policy.dart';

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
  });
}
