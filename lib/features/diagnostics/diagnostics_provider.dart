import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../config/services/singbox_config_generator.dart';
import '../state/app_providers.dart';
import 'diagnostics_service.dart';

class DiagnosticsState {
  const DiagnosticsState({
    this.running = false,
    this.report,
    this.error,
    this.lastRunAt,
    this.triggerReason,
    this.passedExpanded = false,
    this.devDetailsExpanded = false,
    this.rawPassedExpanded = false,
  });

  final bool running;
  final DiagnosticReport? report;
  final String? error;
  final DateTime? lastRunAt;
  final String? triggerReason;
  final bool passedExpanded;
  final bool devDetailsExpanded;
  final bool rawPassedExpanded;

  DiagnosticsState copyWith({
    bool? running,
    DiagnosticReport? report,
    bool clearReport = false,
    String? error,
    bool clearError = false,
    DateTime? lastRunAt,
    String? triggerReason,
    bool clearTriggerReason = false,
    bool? passedExpanded,
    bool? devDetailsExpanded,
    bool? rawPassedExpanded,
  }) {
    return DiagnosticsState(
      running: running ?? this.running,
      report: clearReport ? null : (report ?? this.report),
      error: clearError ? null : (error ?? this.error),
      lastRunAt: lastRunAt ?? this.lastRunAt,
      triggerReason: clearTriggerReason
          ? null
          : (triggerReason ?? this.triggerReason),
      passedExpanded: passedExpanded ?? this.passedExpanded,
      devDetailsExpanded: devDetailsExpanded ?? this.devDetailsExpanded,
      rawPassedExpanded: rawPassedExpanded ?? this.rawPassedExpanded,
    );
  }
}

class DiagnosticsNotifier extends StateNotifier<DiagnosticsState> {
  DiagnosticsNotifier(this._ref) : super(const DiagnosticsState());

  final Ref _ref;

  Future<void> run({String? triggerReason}) async {
    if (state.running) return;
    final cleanReason = triggerReason?.trim();
    state = state.copyWith(
      running: true,
      clearError: true,
      triggerReason: (cleanReason != null && cleanReason.isNotEmpty)
          ? cleanReason
          : state.triggerReason,
    );
    try {
      final settings = _ref.read(settingsProvider);
      final profilesState = _ref.read(profilesProvider);
      final active = profilesState.activeProfile;
      String? configJson;
      if (active != null && active.nodes.isNotEmpty) {
        configJson = SingBoxConfigGenerator.generateJson(
          profile: active,
          allProfiles: profilesState.profiles,
          settings: settings,
          isAndroid: Platform.isAndroid,
        );
      }
      final report = await DiagnosticsService.runInAppDiagnostics(
        settings: settings,
        engine: _ref.read(coreEngineProvider),
        configJson: configJson,
        domainInspector: _ref.read(domainInspectorProvider),
        isDomainDirect: _ref
            .read(settingsProvider.notifier)
            .isDomainCoveredByActiveDirectRules,
      );
      if (!mounted) return;
      state = state.copyWith(
        running: false,
        report: report,
        lastRunAt: DateTime.now(),
        passedExpanded: false,
        rawPassedExpanded: false,
      );
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(
        running: false,
        error: e.toString(),
      );
    }
  }

  void setPassedExpanded(bool value) {
    state = state.copyWith(passedExpanded: value);
  }

  void setDevDetailsExpanded(bool value) {
    state = state.copyWith(devDetailsExpanded: value);
  }

  void setRawPassedExpanded(bool value) {
    state = state.copyWith(rawPassedExpanded: value);
  }

  void clearTriggerReason() {
    state = state.copyWith(clearTriggerReason: true);
  }
}

final diagnosticsProvider =
    StateNotifierProvider<DiagnosticsNotifier, DiagnosticsState>((ref) {
  return DiagnosticsNotifier(ref);
});
