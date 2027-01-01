import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_theme.dart';
import '../../settings/models/app_settings.dart';
import '../../state/app_providers.dart';
import '../models/posthog_models.dart';

/// PostHog-style embedded Survey popover card shown on Home when an active
/// remote survey is returned for `app_id = sin-box-ui`.
class SurveyPopoverCard extends ConsumerStatefulWidget {
  const SurveyPopoverCard({
    super.key,
    required this.survey,
    required this.onDismiss,
  });

  final SurveyDefinition survey;
  final VoidCallback onDismiss;

  @override
  ConsumerState<SurveyPopoverCard> createState() => _SurveyPopoverCardState();
}

class _SurveyPopoverCardState extends ConsumerState<SurveyPopoverCard> {
  final Map<String, TextEditingController> _textCtrls = {};
  final Map<String, String> _singleChoices = {};
  bool _submitting = false;
  String? _status;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    for (final q in widget.survey.questions) {
      if (q.type == 'single_choice' && q.choices.isNotEmpty) {
        _singleChoices[q.id] = q.choices.first;
      } else {
        _textCtrls[q.id] = TextEditingController();
      }
    }
  }

  @override
  void dispose() {
    for (final c in _textCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    final isZh = ref.read(settingsProvider).locale == AppLocale.zh;
    for (final q in widget.survey.questions) {
      if (q.required && q.type != 'single_choice') {
        final v = _textCtrls[q.id]?.text.trim() ?? '';
        if (v.isEmpty) {
          setState(() {
            _isError = true;
            _status = isZh ? '请填写必填项：${q.question}' : 'Required: ${q.question}';
          });
          return;
        }
      }
    }

    setState(() {
      _submitting = true;
      _status = null;
      _isError = false;
    });

    final responses = widget.survey.questions.map((q) {
      final answer = q.type == 'single_choice'
          ? (_singleChoices[q.id] ?? '')
          : (_textCtrls[q.id]?.text.trim() ?? '');
      return {
        'question_id': q.id,
        'question': q.question,
        'answer': answer,
      };
    }).toList();

    final title = _textCtrls['q_title']?.text.trim();
    final priority = _singleChoices['q_priority'];
    final res = await ref.read(surveyProvider.notifier).submit(
          survey: widget.survey,
          responses: responses,
          title: title?.isNotEmpty == true ? title : null,
          priority: priority,
        );

    if (!mounted) return;
    if (res.ok) {
      setState(() {
        _submitting = false;
        _isError = false;
        _status = isZh
            ? '提交成功！${res.demandId != null ? '需求编号：${res.demandId}' : ''}'
            : 'Submitted! ${res.demandId ?? ''}';
      });
      await Future<void>.delayed(const Duration(milliseconds: 1100));
      if (mounted) widget.onDismiss();
    } else {
      setState(() {
        _submitting = false;
        _isError = true;
        _status = res.message ?? (isZh ? '提交失败，请稍后重试' : 'Submission failed');
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isZh = ref.watch(settingsProvider.select((s) => s.locale == AppLocale.zh));
    final cs = Theme.of(context).colorScheme;

    return Card(
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(color: AppTheme.primaryIndigo.withValues(alpha: 0.45)),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.feedback_outlined,
                    size: 20, color: AppTheme.primaryIndigo),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.survey.name,
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                        ),
                      ),
                      if (widget.survey.description.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.only(top: 2),
                          child: Text(
                            widget.survey.description,
                            style: TextStyle(
                              fontSize: 11,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: widget.onDismiss,
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...widget.survey.questions.map((q) {
              if (q.type == 'single_choice' && q.choices.isNotEmpty) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: DropdownButtonFormField<String>(
                    initialValue: _singleChoices[q.id],
                    decoration: InputDecoration(
                      labelText: q.question,
                      isDense: true,
                    ),
                    items: q.choices
                        .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setState(() => _singleChoices[q.id] = v);
                    },
                  ),
                );
              }
              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextField(
                  controller: _textCtrls[q.id],
                  maxLines: q.id == 'q_title' ? 1 : 3,
                  minLines: 1,
                  decoration: InputDecoration(
                    labelText: q.required ? '${q.question} *' : q.question,
                    isDense: true,
                  ),
                  style: const TextStyle(fontSize: 13),
                ),
              );
            }),
            if (_status != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  _status!,
                  style: TextStyle(
                    fontSize: 12,
                    color: _isError ? AppTheme.accentRed : AppTheme.primaryEmerald,
                  ),
                ),
              ),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton.icon(
                onPressed: _submitting ? null : _submit,
                icon: _submitting
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.send_rounded, size: 16),
                label: Text(isZh ? '提交反馈' : 'Submit Feedback'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showSurveyFeedbackDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final isZh = ref.read(settingsProvider).locale == AppLocale.zh;
  final surveyState = ref.read(surveyProvider);
  if (surveyState.activeSurvey == null && !surveyState.loading) {
    unawaited(ref.read(surveyProvider.notifier).loadActiveSurveys());
  }
  final survey = surveyState.activeSurvey ??
      SurveyDefinition.fallbackTemplate(isZh: isZh);

  await showDialog<void>(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: SingleChildScrollView(
          child: SurveyPopoverCard(
            survey: survey,
            onDismiss: () => Navigator.of(ctx).pop(),
          ),
        ),
      ),
    ),
  );
}
