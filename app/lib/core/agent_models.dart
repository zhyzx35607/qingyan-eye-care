const agentSectionLabels = <String, String>{
  'chief_complaint': '主诉',
  'present_illness': '现病史',
  'past_history': '既往史',
  'personal_marital_history': '个人史与婚育史',
  'allergy_medication_history': '过敏与用药史',
  'ophthalmic_examination': '眼科专科检查（视力/眼压/屈光/眼底）',
  'auxiliary_examination': '辅助检查与影像摘要',
  'preliminary_diagnosis': '初步诊断与评估方向',
  'treatment_medical_orders': '治疗方案与医嘱建议',
  'follow_up_plan': '随访计划与注意事项',
};

const _legacySectionKeyMap = <String, String>{
  'history': 'past_history',
  'examination': 'ophthalmic_examination',
  'assessment': 'preliminary_diagnosis',
  'follow_up': 'follow_up_plan',
};

Map<String, dynamic> agentMap(dynamic value) =>
    value is Map ? Map<String, dynamic>.from(value) : {};

List<Map<String, dynamic>> agentRows(dynamic value) => value is List
    ? value.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
    : [];

Map<String, dynamic> normalizeAgentSections(dynamic value) {
  final raw = agentMap(value);
  final result = <String, dynamic>{};
  for (final key in agentSectionLabels.keys) {
    result[key] = raw[key] ?? '';
  }
  for (final entry in _legacySectionKeyMap.entries) {
    if ('${result[entry.value]}'.isEmpty && '${raw[entry.key] ?? ''}'.isNotEmpty) {
      result[entry.value] = raw[entry.key];
    }
  }
  return result;
}

/// Copy only the accepted input fields; never send list metadata or analysis
/// objects back as trusted workflow state.
Map<String, dynamic> agentRecord(
  Map<String, dynamic> value, {
  bool isCase = false,
}) => {
  for (final key in [
    'patient_name',
    'sex',
    'symptoms',
    'present_illness',
    'history',
    'personal_marital_history',
    'allergy_medication_history',
    'examination',
    'auxiliary_examination',
    'supplement',
    'disease',
    'treatment_medical_orders',
    'follow_up_plan',
  ])
    key: '${value[key] ?? (key == 'sex' ? '未知' : '')}',
  'age_text': '${value['age_text'] ?? value['age'] ?? ''}',
  'image_ids': value['image_ids'] is List
      ? List<String>.from(value['image_ids'])
      : <String>[],
  'confirmed_conflicts': value['confirmed_conflicts'] is List
      ? List<String>.from(value['confirmed_conflicts'])
      : <String>[],
  'case_id': isCase ? value['id'] : value['case_id'],
  'step': value['step'] is int && value['step'] >= 0 && value['step'] <= 3
      ? value['step']
      : 0,
};

String agentStatusLabel(String status) => switch (status) {
  'ready' => '待执行',
  'running' => '正在执行',
  'waiting_input' => '等待补充',
  'waiting_review' => '等待人工核对',
  'completed' => '已确认归档',
  'failed' => '执行失败',
  'cancelled' => '已取消',
  'pending' => '待执行',
  'skipped' => '已跳过',
  _ => status,
};

String agentStepLabel(String status) =>
    status == 'completed' ? '已完成' : agentStatusLabel(status);

String agentEventLabel(Map<String, dynamic> event) => switch (event['type']) {
  'tool_started' => '执行中',
  'tool_completed' => '已完成',
  'tool_failed' => '执行失败',
  _ => agentStatusLabel('${event['status'] ?? ''}'),
};

class AgentRun {
  AgentRun.fromJson(Map<String, dynamic> json)
    : id = '${json['id'] ?? ''}',
      goal = '${json['goal'] ?? ''}',
      status = '${json['status'] ?? ''}',
      version = (json['version'] as num?)?.toInt() ?? 0,
      mode = '${json['mode'] ?? 'demo'}',
      plannerMode = '${json['planner_mode'] ?? 'demo'}',
      record = agentRecord(agentMap(json['record'])),
      plan = agentRows(json['plan']),
      questions = agentRows(json['questions']),
      phenotypes = agentRows(json['phenotypes']),
      referenceSummary = '${json['reference_summary'] ?? ''}',
      artifact = agentMap(json['artifact']),
      events = agentRows(json['events']),
      draftHash = '${json['draft_hash'] ?? ''}',
      reportId = '${json['report_id'] ?? ''}',
      error = '${json['error'] ?? ''}',
      updatedAt = '${json['updated_at'] ?? ''}';

  final String id,
      goal,
      status,
      mode,
      plannerMode,
      referenceSummary,
      draftHash,
      reportId,
      error,
      updatedAt;
  final int version;
  final Map<String, dynamic> record, artifact;
  final List<Map<String, dynamic>> plan, questions, phenotypes, events;
  bool get canAdvance => status == 'ready';
  bool get terminal => ['completed', 'cancelled'].contains(status);
  Map<String, dynamic> get sections => normalizeAgentSections(artifact['sections']);
  Map<String, dynamic> get quality => agentMap(artifact['quality']);
  List<Map<String, dynamic>> get conflicts => agentRows(quality['conflicts']);
  List<Map<String, dynamic>> get sources => agentRows(artifact['sources']);
}
