import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/config/app_build_info.dart';
import '../models/posthog_models.dart';

/// Zero-secret Flutter/Dart port of `posthog-stateless-sdk.js`.
///
/// All write calls (`/api/capture`, `/api/surveys/responses`) are routed through
/// the dedicated Cloudflare Worker S2S proxy (`ANALYTICS_PROXY_URL`) so no
/// `phk_...` or `INGEST_API_KEY` is ever shipped inside the client binary.
class PostHogAnalyticsClient {
  PostHogAnalyticsClient({
    String? proxyBaseUrl,
    this.appId = AppBuildInfo.posthogAppId,
    this.projectId = AppBuildInfo.posthogProjectId,
    this.projectToken = AppBuildInfo.posthogProjectToken,
    this.publicBaseUrl = AppBuildInfo.posthogPublicBaseUrl,
    this.hkRelayBaseUrl = AppBuildInfo.posthogHkRelayBaseUrl,
    this.localProxyPortResolver,
    http.Client? client,
  })  : proxyBaseUrl = (proxyBaseUrl ?? AppBuildInfo.analyticsProxyUrl)
            .replaceAll(RegExp(r'/+$'), ''),
        _client = client;

  final String proxyBaseUrl;
  final String appId;
  final String projectId;
  final String projectToken;
  final String publicBaseUrl;
  final String hkRelayBaseUrl;
  final int? Function()? localProxyPortResolver;
  final http.Client? _client;

  http.Client _buildHttpClient({int? localProxyPort}) {
    if (_client != null) return _client;
    if (localProxyPort != null && localProxyPort > 0) {
      final io = HttpClient()
        ..connectionTimeout = const Duration(seconds: 6)
        ..findProxy = (_) => 'PROXY 127.0.0.1:$localProxyPort';
      return IOClient(io);
    }
    return http.Client();
  }

  List<int?> _transportAttempts() {
    if (_client != null) return const [null];
    final port = localProxyPortResolver?.call();
    if (port != null && port > 0) {
      // Try through connected local proxy first (workers.dev can be blocked directly in CN).
      return [port, null];
    }
    return const [null];
  }

  Map<String, dynamic>? _tryDecodeJsonMap(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    } catch (_) {}
    return null;
  }

  static const String _distinctIdKey = 'ph_stateless_did_sin_box_ui';
  static const String _dismissedSurveysKey = 'ph_dismissed_surveys_sin_box_ui';

  String? _distinctId;
  late final String _sessionId = _randomId('sess');

  String _randomId(String prefix) {
    final rng = Random.secure();
    final bytes = List<int>.generate(8, (_) => rng.nextInt(256));
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${prefix}_$hex';
  }

  Future<String> getDistinctId() async {
    if (_distinctId != null) return _distinctId!;
    try {
      final prefs = await SharedPreferences.getInstance();
      final existing = prefs.getString(_distinctIdKey);
      if (existing != null && existing.isNotEmpty) {
        _distinctId = existing;
        return existing;
      }
      final created = _randomId('anon');
      await prefs.setString(_distinctIdKey, created);
      _distinctId = created;
      return created;
    } catch (_) {
      _distinctId ??= _randomId('anon');
      return _distinctId!;
    }
  }

  Future<Set<String>> getDismissedSurveyIds() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (prefs.getStringList(_dismissedSurveysKey) ?? const []).toSet();
    } catch (_) {
      return {};
    }
  }

  Future<void> dismissSurvey(String surveyId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final set = (prefs.getStringList(_dismissedSurveysKey) ?? const []).toSet()
        ..add(surveyId);
      await prefs.setStringList(_dismissedSurveysKey, set.toList());
    } catch (_) {}
  }

  /// Pure payload builder matching `posthog-stateless-sdk.js` batch format.
  Map<String, dynamic> buildCapturePayload({
    required String event,
    required String distinctId,
    Map<String, dynamic> properties = const {},
    String? currentUrl,
  }) {
    return {
      'batch': [
        {
          'event': event,
          'distinct_id': distinctId,
          'timestamp': DateTime.now().toUtc().toIso8601String(),
          'properties': {
            '\$session_id': _sessionId,
            '\$current_url': currentUrl ?? 'app://$appId',
            '\$lib': 'posthog-flutter-sdk',
            '\$lib_version': AppBuildInfo.appVersion,
            '\$app_id': appId,
            if (projectToken.isNotEmpty) '\$project_token': projectToken,
            '\$os': Platform.operatingSystem,
            ...properties,
          },
        },
      ],
    };
  }

  Future<bool> capture(
    String event, {
    Map<String, dynamic> properties = const {},
    String? currentUrl,
  }) async {
    if (proxyBaseUrl.isEmpty) return false;
    final did = await getDistinctId();
    final payload = buildCapturePayload(
      event: event,
      distinctId: did,
      properties: properties,
      currentUrl: currentUrl,
    );
    final body = jsonEncode(payload);
    for (final proxyPort in _transportAttempts()) {
      final c = _buildHttpClient(localProxyPort: proxyPort);
      final shouldClose = _client == null;
      try {
        final res = await c
            .post(
              Uri.parse('$proxyBaseUrl/api/capture'),
              headers: {
                'Content-Type': 'application/json',
                if (projectId.isNotEmpty) 'X-Project-Id': projectId,
              },
              body: body,
            )
            .timeout(const Duration(seconds: 6));
        if (res.statusCode >= 200 && res.statusCode < 300) return true;
      } catch (_) {
        continue;
      } finally {
        if (shouldClose) c.close();
      }
    }
    return false;
  }

  Future<List<SurveyDefinition>> getActiveSurveys() async {
    final encodedApp = Uri.encodeQueryComponent(appId);
    final candidates = <String>[
      if (proxyBaseUrl.isNotEmpty)
        '$proxyBaseUrl/api/surveys/active?app_id=$encodedApp',
      if (hkRelayBaseUrl.trim().isNotEmpty)
        '${hkRelayBaseUrl.replaceAll(RegExp(r'/+$'), '')}/api/surveys/active?app_id=$encodedApp',
      '$publicBaseUrl/api/surveys/active?app_id=$encodedApp',
    ];
    for (final proxyPort in _transportAttempts()) {
      final c = _buildHttpClient(localProxyPort: proxyPort);
      final shouldClose = _client == null;
      try {
        for (final url in candidates) {
          try {
            final res = await c
                .get(Uri.parse(url))
                .timeout(const Duration(seconds: 8));
            if (res.statusCode != 200) continue;
            final data = _tryDecodeJsonMap(res.body);
            if (data != null && data['surveys'] is List) {
              return (data['surveys'] as List)
                  .whereType<Map>()
                  .map((e) =>
                      SurveyDefinition.fromJson(Map<String, dynamic>.from(e)))
                  .toList();
            }
          } catch (_) {
            continue;
          }
        }
      } finally {
        if (shouldClose) c.close();
      }
    }
    return const [];
  }

  Future<SurveySubmissionResult> submitSurveyResponse({
    required SurveyDefinition survey,
    required List<Map<String, dynamic>> responses,
    String? title,
    String? priority,
    Map<String, dynamic> metadata = const {},
  }) async {
    if (proxyBaseUrl.isEmpty) {
      return const SurveySubmissionResult(
        ok: false,
        message: 'Analytics proxy URL is not configured.',
      );
    }
    final did = await getDistinctId();
    final body = jsonEncode({
      'app_id': survey.appId.isNotEmpty ? survey.appId : appId,
      'survey_id': survey.id,
      'title': ?title,
      'priority': ?priority,
      'responses': responses,
      'distinct_id': did,
      'current_url': 'app://$appId/survey',
      'metadata': {
        'app_version': AppBuildInfo.appVersion,
        'platform': Platform.operatingSystem,
        ...metadata,
      },
    });

    String? lastError;
    for (final proxyPort in _transportAttempts()) {
      final c = _buildHttpClient(localProxyPort: proxyPort);
      final shouldClose = _client == null;
      try {
        final res = await c
            .post(
              Uri.parse('$proxyBaseUrl/api/surveys/responses'),
              headers: {
                'Content-Type': 'application/json',
                if (projectId.isNotEmpty) 'X-Project-Id': projectId,
              },
              body: body,
            )
            .timeout(const Duration(seconds: 12));
        final decoded = _tryDecodeJsonMap(res.body);
        if (res.statusCode >= 200 && res.statusCode < 300 && decoded != null) {
          return SurveySubmissionResult.fromJson(decoded);
        }
        final errMsg = decoded?['error']?.toString() ?? 'HTTP ${res.statusCode}';
        // Do not retry on explicit 4xx client errors.
        if (res.statusCode >= 400 && res.statusCode < 500) {
          return SurveySubmissionResult(ok: false, message: errMsg);
        }
        lastError = errMsg;
      } catch (e) {
        lastError = e.toString();
      } finally {
        if (shouldClose) c.close();
      }
    }

    final isConnected = (localProxyPortResolver?.call() ?? 0) > 0;
    final hint = isConnected
        ? '反馈服务请求失败（已尝试代理与直连）：${lastError ?? '网络超时'}'
        : '无法连接反馈服务（可能当前网络无法直连 workers.dev，建议先连接代理节点后重试）：${lastError ?? '网络超时'}';
    return SurveySubmissionResult(ok: false, message: hint);
  }
}
