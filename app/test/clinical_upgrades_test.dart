import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingyan_app/core/agent_models.dart';
import 'package:qingyan_app/core/api.dart';
import 'package:qingyan_app/core/deep_thought.dart';
import 'package:qingyan_app/features/agent_page.dart';
import 'package:qingyan_app/features/voice_summary_page.dart';
import 'package:qingyan_app/widgets/deep_thought_card.dart';

class _UpgradeMockApi extends Api {
  Map<String, dynamic>? savedDraftPayload;
  Map<String, dynamic>? confirmedPayload;
  Map<String, dynamic>? summarizePayload;

  @override
  Future<dynamic> get(String path) async {
    if (path == '/consultations') {
      return [
        {
          'id': 'c1',
          'title': '模拟多角色记录',
          'segment_count': 3,
          'keyword_count': 4,
          'has_dissent': true,
        },
      ];
    }
    if (path == '/agent/runs/run_conflict') {
      return {
        'id': 'run_conflict',
        'goal': '整理十段式病历并质控',
        'status': 'waiting_review',
        'version': 2,
        'mode': 'demo',
        'planner_mode': 'demo',
        'record': agentRecord({
          'patient_name': '合成患者',
          'age_text': '15',
          'symptoms': '左眼视物模糊',
          'examination': '右眼视力 0.5',
        }),
        'plan': [
          {'tool': 'quality_check', 'title': '质控检查', 'status': 'completed'},
        ],
        'questions': [],
        'phenotypes': [
          {'hpo_id': 'HP:0007663', 'label': '视力下降 / 视物模糊'},
        ],
        'reference_summary': '匹配 2 条指南',
        'artifact': {
          'sections': {
            for (final e in agentSectionLabels.entries) e.key: '${e.value}内容',
          },
          'sources': [],
          'quality': {
            'missing': [],
            'warnings': ['请人工核对'],
            'conflicts': [
              {
                'id': 'conflict_laterality_exam',
                'title': '主诉眼别与专科检查眼别不一致',
                'detail': '左眼主诉与右眼检查矛盾',
                'confirmed': false,
              },
            ],
            'confirmed_conflicts': [],
            'unconfirmed_conflict_count': 1,
          },
        },
        'draft_hash':
            '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
        'events': [],
        'updated_at': '2026-11-27T10:00:00Z',
      };
    }
    return [];
  }

  @override
  Future<dynamic> post(String path, [Map<String, dynamic>? data]) async {
    if (path == '/consultations/summarize') {
      summarizePayload = data;
      return {
        'id': 'sum1',
        'title': '合成演示患者 · 问诊语音总结',
        'mode': 'demo',
        'role_summary': {'dissent_count': 1, 'has_third_party': true},
        'keywords': [
          {'term': '视物变形', 'category': 'phenotype', 'hpo_id': 'HP:0012508'},
          {'term': '糖尿病', 'category': 'history'},
        ],
        'discussion': '1. 医生、患者与家属三角色参与。\n2. 检测到家属补充异议。',
        'conclusions': '1. 待核实糖尿病史与眼底检查。',
        'to_do_items': ['核实双侧视力与眼压', '完善黄斑 OCT'],
        'suggested_draft': {
          'patient_name': '合成演示患者',
          'age_text': '62',
          'sex': '男',
          'symptoms': '左眼视物变形',
          'personal_marital_history': '长期看手机',
          'treatment_medical_orders': '待核实医嘱',
        },
      };
    }
    if (path == '/drafts') {
      savedDraftPayload = data;
      return {'id': 'draft1', ...?data};
    }
    if (path.endsWith('/confirm')) {
      confirmedPayload = data;
      return {
        'id': 'run_conflict',
        'goal': '整理十段式病历并质控',
        'status': 'completed',
        'version': 3,
        'mode': 'demo',
        'planner_mode': 'demo',
        'record': agentRecord({}),
        'plan': [],
        'questions': [],
        'artifact': {},
        'draft_hash':
            '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
        'report_id': 'rep1',
        'events': [],
      };
    }
    return {};
  }
}

void main() {
  test('parseDeepThought handles unclosed streaming and closed tags', () {
    final streaming = parseDeepThought('<thinking>正在分析左眼视物变形');
    expect(streaming.hasThinking, true);
    expect(streaming.isThinking, true);
    expect(streaming.thinking, '正在分析左眼视物变形');
    expect(streaming.answer, '');

    final closed = parseDeepThought(
      '<thinking>1. 核对黄斑症状</thinking>\n\n建议完善 OCT 检查。',
    );
    expect(closed.hasThinking, true);
    expect(closed.isThinking, false);
    expect(closed.thinking, '1. 核对黄斑症状');
    expect(closed.answer, '建议完善 OCT 检查。');
  });

  test('normalizeAgentSections maps legacy 6 sections into 10 sections', () {
    final normalized = normalizeAgentSections({
      'chief_complaint': '主诉',
      'present_illness': '现病',
      'history': '既往',
      'examination': '检查',
      'assessment': '评估',
      'follow_up': '随访',
    });
    expect(normalized.keys, containsAll(agentSectionLabels.keys));
    expect(normalized['past_history'], '既往');
    expect(normalized['ophthalmic_examination'], '检查');
    expect(normalized['preliminary_diagnosis'], '评估');
    expect(normalized['follow_up_plan'], '随访');
  });

  testWidgets('DeepThoughtMessage toggles collapsed thought panel', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: DeepThoughtMessage(
            content: '<thinking>推理过程内容</thinking>\n\n正式回答正文。',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('已思考'), findsOneWidget);
    expect(find.text('正式回答正文。'), findsOneWidget);
    expect(find.text('推理过程内容'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('deep-thought-toggle')));
    await tester.pumpAndSettle();
    expect(find.text('推理过程内容'), findsOneWidget);
  });

  testWidgets(
    'VoiceSummaryPage loads multi-role demo, summarizes, and highlights keywords',
    (tester) async {
      final api = _UpgradeMockApi();
      await tester.pumpWidget(MaterialApp(home: VoiceSummaryPage(api: api)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('voice-summary-demo-btn')));
      await tester.pumpAndSettle();

      final submitFinder = find.byKey(const ValueKey('voice-summary-submit'));
      await tester.scrollUntilVisible(
        submitFinder,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(submitFinder);
      await tester.pumpAndSettle();
      final box = tester.renderObject<RenderBox>(submitFinder);
      final center = box.localToGlobal(box.size.center(Offset.zero));
      if (center.dy >= 580) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -150));
        await tester.pumpAndSettle();
      }
      await tester.tap(submitFinder);
      await tester.pumpAndSettle();

      expect(api.summarizePayload?['segments'], hasLength(3));
      expect(find.textContaining('检测到 1 处多角色补充或不同意见'), findsOneWidget);
      expect(find.text('视物变形 · HP:0012508'), findsOneWidget);
      expect(find.text('一键转入十段式病历草稿'), findsOneWidget);
    },
  );

  testWidgets(
    'AgentPage blocks confirm until clinical conflict checkbox is checked',
    (tester) async {
      final api = _UpgradeMockApi();
      await tester.pumpWidget(
        MaterialApp(
          home: AgentPage(api: api, initialRunId: 'run_conflict'),
        ),
      );
      await tester.pumpAndSettle();

      final confirmFinder = find.byKey(const ValueKey('agent-confirm'));
      await tester.scrollUntilVisible(
        confirmFinder,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(confirmFinder).onPressed, isNull);

      final conflictFinder = find.byKey(
        const ValueKey('agent-conflict-conflict_laterality_exam'),
      );
      await tester.ensureVisible(conflictFinder);
      await tester.tap(conflictFinder);
      await tester.pumpAndSettle();

      await tester.ensureVisible(confirmFinder);
      expect(tester.widget<FilledButton>(confirmFinder).onPressed, isNotNull);
      await tester.tap(confirmFinder);
      await tester.pumpAndSettle();
      await tester.tap(find.text('已核对，归档'));
      await tester.pumpAndSettle();

      expect(api.confirmedPayload?['confirmed_conflicts'], [
        'conflict_laterality_exam',
      ]);
      expect(find.text('已确认归档'), findsOneWidget);
    },
  );
}
