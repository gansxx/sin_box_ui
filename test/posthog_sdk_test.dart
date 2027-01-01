import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sin_box_ui/features/analytics/models/posthog_models.dart';
import 'package:sin_box_ui/features/analytics/services/posthog_analytics_client.dart';

void main() {
  group('PostHog Analytics & Survey SDK', () {
    test('builds valid stateless batch capture payload without secrets', () {
      final client = PostHogAnalyticsClient(
        proxyBaseUrl: 'https://proxy.example.com',
        appId: 'sin-box-ui',
        projectId: 'proj_fb639d2f1a',
        projectToken: 'phc_0a042974c6e3c5c7ada020dc',
      );
      final payload = client.buildCapturePayload(
        event: 'vpn_connected',
        distinctId: 'anon_1234',
        currentUrl: 'app://sin-box-ui/home',
        properties: {'service_mode': 'systemProxy'},
      );
      final batch = payload['batch'] as List;
      expect(batch.length, 1);
      final evt = batch.first as Map<String, dynamic>;
      expect(evt['event'], 'vpn_connected');
      expect(evt['distinct_id'], 'anon_1234');
      final props = evt['properties'] as Map<String, dynamic>;
      expect(props['\$app_id'], 'sin-box-ui');
      expect(props['\$project_token'], 'phc_0a042974c6e3c5c7ada020dc');
      expect(props['\$lib'], 'posthog-flutter-sdk');
      expect(props['service_mode'], 'systemProxy');
      expect(payload.containsKey('api_key'), isFalse);
      expect(payload.toString().contains('phk_'), isFalse);
    });

    test('parses live Analyze PostHog Survey definition JSON schema', () {
      final survey = SurveyDefinition.fromJson({
        'id': 'surv_sin_box_ui_default',
        'app_id': 'sin-box-ui',
        'github_repo': 'gansxx/sin_box_ui',
        'name': '功能需求与反馈收集',
        'description': '自动进入需求仓库',
        'type': 'popover',
        'status': 'active',
        'questions': [
          {
            'id': 'q_title',
            'type': 'open',
            'question': '简要标题',
            'required': true,
          },
          {
            'id': 'q_priority',
            'type': 'single_choice',
            'question': '优先级',
            'required': false,
            'choices': ['low', 'medium', 'high', 'critical'],
          },
        ],
      });

      expect(survey.id, 'surv_sin_box_ui_default');
      expect(survey.appId, 'sin-box-ui');
      expect(survey.githubRepo, 'gansxx/sin_box_ui');
      expect(survey.questions.length, 2);
      expect(survey.questions[1].choices, contains('high'));
    });

    test('parses survey submission result', () {
      final okRes = SurveySubmissionResult.fromJson({
        'ok': true,
        'demand': {'id': 'dem_001'},
      });
      expect(okRes.ok, isTrue);
      expect(okRes.demandId, 'dem_001');

      final errRes = SurveySubmissionResult.fromJson({
        'ok': false,
        'error': 'missing key',
      });
      expect(errRes.ok, isFalse);
      expect(errRes.message, 'missing key');
    });

    test('submitSurveyResponse handles HTTP 201 and non-JSON 502 HTML gracefully', () async {
      final okClient = PostHogAnalyticsClient(
        proxyBaseUrl: 'https://proxy.example.com',
        client: MockClient((req) async {
          expect(req.url.path, '/api/surveys/responses');
          return http.Response(
            jsonEncode({
              'ok': true,
              'demand': {'id': 'dem_test_201'},
            }),
            201,
          );
        }),
      );
      final survey = SurveyDefinition.fallbackTemplate(isZh: true);
      final okRes = await okClient.submitSurveyResponse(
        survey: survey,
        responses: const [
          {'question_id': 'q_title', 'answer': 'test'},
        ],
      );
      expect(okRes.ok, isTrue);
      expect(okRes.demandId, 'dem_test_201');

      final html502Client = PostHogAnalyticsClient(
        proxyBaseUrl: 'https://proxy.example.com',
        client: MockClient((req) async {
          return http.Response('<html>Bad Gateway</html>', 502);
        }),
      );
      final badRes = await html502Client.submitSurveyResponse(
        survey: survey,
        responses: const [
          {'question_id': 'q_title', 'answer': 'test'},
        ],
      );
      expect(badRes.ok, isFalse);
      expect(badRes.message, contains('502'));
    });

    test('getActiveSurveys falls back to hkRelayBaseUrl when primary proxy fails', () async {
      final hitHosts = <String>[];
      final client = PostHogAnalyticsClient(
        proxyBaseUrl: 'https://primary.blocked.example',
        hkRelayBaseUrl: 'https://hk-relay.example',
        publicBaseUrl: 'https://public.example',
        client: MockClient((req) async {
          hitHosts.add(req.url.host);
          if (req.url.host == 'primary.blocked.example') {
            throw http.ClientException('Connection timed out');
          }
          return http.Response(
            jsonEncode({
              'ok': true,
              'surveys': [
                {
                  'id': 'surv_hk_ok',
                  'app_id': 'sin-box-ui',
                  'name': 'HK Survey',
                  'description': '',
                  'type': 'popover',
                  'status': 'active',
                  'questions': [],
                },
              ],
            }),
            200,
          );
        }),
      );

      final surveys = await client.getActiveSurveys();
      expect(hitHosts, ['primary.blocked.example', 'hk-relay.example']);
      expect(surveys.length, 1);
      expect(surveys.first.id, 'surv_hk_ok');
    });
  });
}
