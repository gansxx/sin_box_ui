import 'package:flutter_test/flutter_test.dart';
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
  });
}
