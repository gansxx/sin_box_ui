import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:http/http.dart' as http;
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
    http.Client? client,
  })  : proxyBaseUrl =
            (proxyBaseUrl ?? AppBuildInfo.analyticsProxyUrl).replaceAll(RegExp(r'/+$'), ''),
        _client = client;

  final String proxyBaseUrl;
  final String appId;
  final String projectId;
  final String projectToken;
  final String publicBaseUrl;
  final http.Client? _client;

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
    final c = _client ?? http.Client();
    final shouldClose = _client == null;
    try {
      final did = await getDistinctId();
      final payload = buildCapturePayload(
        event: event,
        distinctId: did,
        properties: properties,
        currentUrl: currentUrl,
      );
      final res = await c
          .post(
            Uri.parse('$proxyBaseUrl/api/capture'),
            headers: {
              'Content-Type': 'application/json',
              if (projectId.isNotEmpty) 'X-Project-Id': projectId,
            },
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 6));
      return res.statusCode >= 200 && res.statusCode < 300;
    } catch (_) {
      return false;
    } finally {
      if (shouldClose) c.close();
    }
  }

  Future<List<SurveyDefinition>> getActiveSurveys() async {
    final c = _client ?? http.Client();
    final shouldClose = _client == null;
    final candidates = <String>[
      if (proxyBaseUrl.isNotEmpty)
        '$proxyBaseUrl/api/surveys/active?app_id=${Uri.encodeQueryComponent(appId)}',
      '$publicBaseUrl/api/surveys/active?app_id=${Uri.encodeQueryComponent(appId)}',
    ];
    try {
      for (final url in candidates) {
        try {
          final res = await c
              .get(Uri.parse(url))
              .timeout(const Duration(seconds: 8));
          if (res.statusCode != 200) continue;
          final data = jsonDecode(res.body);
          if (data is Map && data['surveys'] is List) {
            return (data['surveys'] as List)
                .whereType<Map>()
                .map((e) => SurveyDefinition.fromJson(Map<String, dynamic>.from(e)))
                .toList();
          }
        } catch (_) {
          continue;
        }
      }
      return const [];
    } finally {
      if (shouldClose) c.close();
    }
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
    final c = _client ?? http.Client();
    final shouldClose = _client == null;
    try {
      final did = await getDistinctId();
      final body = {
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
      };
      final res = await c
          .post(
            Uri.parse('$proxyBaseUrl/api/surveys/responses'),
            headers: {
              'Content-Type': 'application/json',
              if (projectId.isNotEmpty) 'X-Project-Id': projectId,
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 10));
      final decoded = jsonDecode(res.body);
      if (res.statusCode >= 200 && res.statusCode < 300 && decoded is Map) {
        return SurveySubmissionResult.fromJson(Map<String, dynamic>.from(decoded));
      }
      final errMsg = decoded is Map
          ? (decoded['error']?.toString() ?? 'HTTP ${res.statusCode}')
          : 'HTTP ${res.statusCode}';
      return SurveySubmissionResult(ok: false, message: errMsg);
    } catch (e) {
      return SurveySubmissionResult(ok: false, message: e.toString());
    } finally {
      if (shouldClose) c.close();
    }
  }
}
