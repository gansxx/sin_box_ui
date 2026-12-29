class Semver implements Comparable<Semver> {
  const Semver(this.major, this.minor, this.patch);

  final int major;
  final int minor;
  final int patch;

  @override
  int compareTo(Semver other) {
    final cMaj = major.compareTo(other.major);
    if (cMaj != 0) return cMaj;
    final cMin = minor.compareTo(other.minor);
    if (cMin != 0) return cMin;
    return patch.compareTo(other.patch);
  }

  @override
  String toString() => '$major.$minor.$patch';
}

class ReleaseAssetInfo {
  const ReleaseAssetInfo({
    required this.name,
    required this.downloadUrl,
    required this.sizeBytes,
    this.sha256Digest,
  });

  final String name;
  final String downloadUrl;
  final int sizeBytes;
  final String? sha256Digest;
}

class AppUpdatePolicy {
  const AppUpdatePolicy._();

  static final RegExp _semverRegex = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)$');
  static final RegExp _sha256HexRegex = RegExp(r'^[0-9a-fA-F]{64}$');
  static const Set<String> _trustedHosts = {
    'github.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
  };

  static Semver? parseSemver(String? raw) {
    if (raw == null) return null;
    final cleaned = raw.trim().split('+').first;
    final m = _semverRegex.firstMatch(cleaned);
    if (m == null) return null;
    final maj = int.tryParse(m.group(1)!);
    final min = int.tryParse(m.group(2)!);
    final pat = int.tryParse(m.group(3)!);
    if (maj == null || min == null || pat == null) return null;
    return Semver(maj, min, pat);
  }

  static bool isNewerVersion(String remoteTag, String currentVersion) {
    final remote = parseSemver(remoteTag);
    final current = parseSemver(currentVersion);
    if (remote == null || current == null) return false;
    return remote.compareTo(current) > 0;
  }

  static bool isTrustedGitHubDownloadUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return false;
    if (uri.scheme.toLowerCase() != 'https') return false;
    final host = uri.host.toLowerCase();
    return _trustedHosts.contains(host) ||
        host.endsWith('.githubusercontent.com');
  }

  static String? normalizeSha256Digest(String? raw) {
    if (raw == null) return null;
    var cleaned = raw.trim();
    if (cleaned.toLowerCase().startsWith('sha256:')) {
      cleaned = cleaned.substring(7);
    }
    return _sha256HexRegex.hasMatch(cleaned) ? cleaned.toLowerCase() : null;
  }

  static ReleaseAssetInfo? selectWindowsZipAsset(List<ReleaseAssetInfo> assets) {
    final matches = assets.where((a) {
      final lower = a.name.toLowerCase();
      return lower.contains('windows') &&
          lower.endsWith('.zip') &&
          isTrustedGitHubDownloadUrl(a.downloadUrl);
    }).toList();
    return matches.isNotEmpty ? matches.first : null;
  }

  /// Prefers ABI-matched signed release APK, strictly skipping unsigned/debug APKs.
  static ReleaseAssetInfo? selectAndroidApkAsset(
    List<ReleaseAssetInfo> assets, {
    List<String> supportedAbis = const ['arm64-v8a'],
  }) {
    final validApks = assets.where((a) {
      final lower = a.name.toLowerCase();
      return lower.endsWith('.apk') &&
          !lower.endsWith('-unsigned.apk') &&
          !lower.endsWith('-debug.apk') &&
          isTrustedGitHubDownloadUrl(a.downloadUrl);
    }).toList();
    if (validApks.isEmpty) return null;

    for (final abi in supportedAbis) {
      final lowerAbi = abi.toLowerCase();
      final exact = validApks.where(
        (a) => a.name.toLowerCase().contains(lowerAbi),
      );
      if (exact.isNotEmpty) return exact.first;
    }

    final universal = validApks.where(
      (a) => a.name.toLowerCase().contains('universal'),
    );
    if (universal.isNotEmpty) return universal.first;

    final rel = validApks.where(
      (a) => a.name.toLowerCase().endsWith('-release.apk'),
    );
    if (rel.isNotEmpty) return rel.first;

    return validApks.first;
  }
}
