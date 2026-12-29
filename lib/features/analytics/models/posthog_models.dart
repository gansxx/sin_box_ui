class SurveyQuestion {
  const SurveyQuestion({
    required this.id,
    required this.type,
    required this.question,
    this.required = false,
    this.choices = const [],
  });

  final String id;
  final String type; // open | single_choice | multiple_choice | rating
  final String question;
  final bool required;
  final List<String> choices;

  factory SurveyQuestion.fromJson(Map<String, dynamic> json) => SurveyQuestion(
        id: (json['id'] ?? '').toString(),
        type: (json['type'] ?? 'open').toString(),
        question: (json['question'] ?? '').toString(),
        required: json['required'] == true,
        choices: (json['choices'] as List? ?? const [])
            .map((e) => e.toString())
            .toList(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'type': type,
        'question': question,
        'required': required,
        if (choices.isNotEmpty) 'choices': choices,
      };
}

class SurveyDefinition {
  const SurveyDefinition({
    required this.id,
    required this.appId,
    required this.name,
    required this.description,
    required this.type,
    required this.status,
    required this.questions,
    this.githubRepo,
  });

  final String id;
  final String appId;
  final String name;
  final String description;
  final String type;
  final String status;
  final List<SurveyQuestion> questions;
  final String? githubRepo;

  factory SurveyDefinition.fromJson(Map<String, dynamic> json) {
    final rawQ = json['questions'] as List? ?? const [];
    return SurveyDefinition(
      id: (json['id'] ?? '').toString(),
      appId: (json['app_id'] ?? '').toString(),
      name: (json['name'] ?? 'Feedback').toString(),
      description: (json['description'] ?? '').toString(),
      type: (json['type'] ?? 'popover').toString(),
      status: (json['status'] ?? 'active').toString(),
      githubRepo: json['github_repo']?.toString(),
      questions: rawQ
          .whereType<Map>()
          .map((e) => SurveyQuestion.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
    );
  }

  /// Default Survey schema matching Analyze PostHog's auto-created demand survey.
  factory SurveyDefinition.fallbackTemplate({required bool isZh}) =>
      SurveyDefinition(
        id: 'surv_sin_box_ui_default',
        appId: 'sin-box-ui',
        name: isZh ? '功能需求与反馈收集' : 'Feature Requests & Feedback',
        description: isZh
            ? '提交您希望在 SingBox UI 新增或改进的功能，自动进入需求仓库供后续迭代。'
            : 'Share bugs or feature requests for SingBox UI.',
        type: 'popover',
        status: 'active',
        githubRepo: 'gansxx/sin_box_ui',
        questions: [
          SurveyQuestion(
            id: 'q_title',
            type: 'open',
            question: isZh
                ? '您希望新增或改进的功能是什么？（简要标题）'
                : 'What feature or improvement would you like? (Title)',
            required: true,
          ),
          SurveyQuestion(
            id: 'q_priority',
            type: 'single_choice',
            question: isZh ? '该需求的优先级如何？' : 'Priority',
            required: false,
            choices: const ['low', 'medium', 'high', 'critical'],
          ),
          SurveyQuestion(
            id: 'q_detail',
            type: 'open',
            question: isZh
                ? '请描述使用场景、预期效果或复现步骤'
                : 'Describe the use case, expected behavior, or repro steps',
            required: false,
          ),
        ],
      );
}

class SurveySubmissionResult {
  const SurveySubmissionResult({
    required this.ok,
    this.demandId,
    this.message,
  });

  final bool ok;
  final String? demandId;
  final String? message;

  factory SurveySubmissionResult.fromJson(Map<String, dynamic> json) {
    final demand = json['demand'];
    String? demandId;
    if (demand is Map && demand['id'] != null) {
      demandId = demand['id'].toString();
    }
    return SurveySubmissionResult(
      ok: json['ok'] == true,
      demandId: demandId,
      message: json['error']?.toString() ?? json['message']?.toString(),
    );
  }
}
