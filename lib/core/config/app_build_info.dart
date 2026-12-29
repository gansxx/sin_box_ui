class AppBuildInfo {
  const AppBuildInfo._();

  static const String appName = 'SingBox UI';
  static const String appVersion = String.fromEnvironment(
    'APP_VERSION',
    defaultValue: '1.0.0',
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
}
