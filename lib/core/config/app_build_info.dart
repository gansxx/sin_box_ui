class AppBuildInfo {
  const AppBuildInfo._();

  static const String appName = 'SingBox UI';
  static const String appVersion = String.fromEnvironment(
    'APP_VERSION',
    defaultValue: '1.4.1',
  );
  static const String appCommit = String.fromEnvironment(
    'APP_COMMIT',
    defaultValue: 'dev',
  );
  static const String githubOwner = 'gansxx';
  static const String githubRepo = 'sin_box_ui';
  static const String githubRepoUrl = 'https://github.com/$githubOwner/$githubRepo';
  static const String defaultBranch = 'main';
  static const String singBoxVersion = '1.14.12';
  static const String hevTunnelVersion = '2.21.0';

  // Analyze PostHog Analytics & Survey SDK (zero-secret: ingest key stays on Cloudflare Worker)
  static const String posthogAppId = 'sin-box-ui';
  static const String posthogProjectId = 'proj_fb639d2f1a';
  static const String posthogProjectToken = 'phc_0a042974c6e3c5c7ada020dc';
  static const String posthogPublicBaseUrl =
      'https://posthog-web-analytics-154630058653.us-central1.run.app';
  static const String posthogHkRelayBaseUrl =
      'https://posthoghk-relay-ukvqldekpf.cn-hongkong.fcapp.run';
  static const String analyticsProxyUrl = String.fromEnvironment(
    'ANALYTICS_PROXY_URL',
    defaultValue: 'https://sin-box-ui-analytics.tesssuunmao.workers.dev',
  );
}
