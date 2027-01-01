import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'diagnostics_screen.dart';

/// Launches the native consumer-friendly in-app Diagnostics screen.
Future<void> showDiagnosticsDialog(
  BuildContext context,
  WidgetRef ref, {
  bool autoRun = true,
  String? triggerReason,
}) {
  return openDiagnosticsScreen(
    context,
    ref,
    autoRun: autoRun,
    triggerReason: triggerReason,
  );
}
