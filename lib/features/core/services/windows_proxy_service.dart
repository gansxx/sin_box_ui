import 'dart:ffi';
import 'dart:io';

typedef _InternetSetOptionCNative = Int32 Function(
  Pointer<Void> hInternet,
  Uint32 dwOption,
  Pointer<Void> lpBuffer,
  Uint32 dwBufferLength,
);
typedef _InternetSetOptionCDart = int Function(
  Pointer<Void> hInternet,
  int dwOption,
  Pointer<Void> lpBuffer,
  int dwBufferLength,
);

class _ProxyBackup {
  const _ProxyBackup({
    required this.proxyEnable,
    required this.proxyServer,
    required this.proxyOverride,
  });

  final int proxyEnable;
  final String? proxyServer;
  final String? proxyOverride;
}

class WindowsProxyService {
  WindowsProxyService._();

  static const String _regKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings';
  static const String _defaultBypass =
      'localhost;127.*;10.*;172.16.*;172.17.*;172.18.*;172.19.*;172.20.*;172.21.*;172.22.*;172.23.*;172.24.*;172.25.*;172.26.*;172.27.*;172.28.*;172.29.*;172.30.*;172.31.*;192.168.*;100.*;*.ts.net;<local>';

  static _ProxyBackup? _backup;

  static Future<String?> _queryValue(String name) async {
    final result = await Process.run(
      'reg',
      ['query', _regKey, '/v', name],
      runInShell: false,
    );
    if (result.exitCode != 0) return null;
    final output = result.stdout.toString();
    for (final line in output.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.startsWith('$name ')) {
        final match = RegExp(r'^\S+\s+REG_\S+\s+(.*)$').firstMatch(trimmed);
        return match?.group(1)?.trim();
      }
    }
    return null;
  }

  static Future<void> _setDword(String name, int value) async {
    await Process.run(
      'reg',
      ['add', _regKey, '/v', name, '/t', 'REG_DWORD', '/d', '$value', '/f'],
      runInShell: false,
    );
  }

  static Future<void> _setString(String name, String value) async {
    await Process.run(
      'reg',
      ['add', _regKey, '/v', name, '/t', 'REG_SZ', '/d', value, '/f'],
      runInShell: false,
    );
  }

  static Future<void> _deleteValue(String name) async {
    await Process.run(
      'reg',
      ['delete', _regKey, '/v', name, '/f'],
      runInShell: false,
    );
  }

  static void _notifyWinInet() {
    if (!Platform.isWindows) return;
    try {
      final wininet = DynamicLibrary.open('wininet.dll');
      final setOption = wininet.lookupFunction<_InternetSetOptionCNative,
          _InternetSetOptionCDart>('InternetSetOptionW');
      // INTERNET_OPTION_SETTINGS_CHANGED (39), INTERNET_OPTION_REFRESH (37)
      setOption(nullptr, 39, nullptr, 0);
      setOption(nullptr, 37, nullptr, 0);
    } catch (_) {
      // Best-effort broadcast
    }
  }

  static Future<void> enable(int port) async {
    if (!Platform.isWindows) return;
    if (_backup == null) {
      final enableRaw = await _queryValue('ProxyEnable');
      final serverRaw = await _queryValue('ProxyServer');
      final overrideRaw = await _queryValue('ProxyOverride');
      final enableVal = enableRaw == null
          ? 0
          : (enableRaw.startsWith('0x')
              ? int.tryParse(enableRaw.substring(2), radix: 16) ?? 0
              : int.tryParse(enableRaw) ?? 0);
      _backup = _ProxyBackup(
        proxyEnable: enableVal,
        proxyServer: serverRaw,
        proxyOverride: overrideRaw,
      );
    }

    await _setString('ProxyServer', '127.0.0.1:$port');
    await _setString('ProxyOverride', _defaultBypass);
    await _setDword('ProxyEnable', 1);
    _notifyWinInet();
  }

  static Future<void> restore({bool force = false}) async {
    if (!Platform.isWindows) return;
    final backup = _backup;
    _backup = null;

    if (backup != null) {
      await _setDword('ProxyEnable', backup.proxyEnable);
      if (backup.proxyServer != null) {
        await _setString('ProxyServer', backup.proxyServer!);
      } else {
        await _deleteValue('ProxyServer');
      }
      if (backup.proxyOverride != null) {
        await _setString('ProxyOverride', backup.proxyOverride!);
      } else {
        await _deleteValue('ProxyOverride');
      }
      _notifyWinInet();
    } else if (force) {
      await _setDword('ProxyEnable', 0);
      _notifyWinInet();
    }
  }
}
