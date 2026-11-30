import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingyan_app/core/agent_models.dart';
import 'package:qingyan_app/core/api.dart';
import 'package:qingyan_app/features/agent_page.dart';

Map<String, dynamic> clone(Map<String, dynamic> v) =>
    jsonDecode(jsonEncode(v)) as Map<String, dynamic>;

Map<String, dynamic> runFixture({String status = 'ready'}) => {
  'id': 'r1',
  'goal': '整理眼科资料',
  'status': status,
  'version': 1,
  'mode': 'demo',
  'planner_mode': 'demo',
  'record': agentRecord({
    'patient_name': '测试患者',
    'age_text': '26',
    'symptoms': '双眼干涩三天',
  }),
  'plan': [
    for (final t in [
      'check_record',
      'search_reference',
      'compose_record',
      'quality_check',
    ])
      {'tool': t, 'title': t, 'status': 'pending'},
  ],
  'questions': [],
  'events': [],
  'artifact': status == 'waiting_review' ? artifactFixture() : null,
  'draft_hash': 'hash-original',
  'report_id': null,
  'error': null,
  'updated_at': '2026-11-17T08:00:00Z',
};

Map<String, dynamic> artifactFixture() => {
  'sections': {
    for (final e in agentSectionLabels.entries) e.key: '${e.value}原始内容',
  },
  'sources': [
    {'id': 'record', 'title': '用户输入快照', 'kind': 'record', 'detail': '当前资料'},
  ],
  'quality': {
    'missing': ['既往病史'],
    'warnings': ['请核对来源'],
  },
};

class AgentApi extends Api {
  Map<String, dynamic> run = runFixture();
  Map<String, dynamic>? confirmed, inputSent, draftSent;
  final posts = <String>[];
  int advanceCalls = 0, confirms = 0;
  bool failLoad = false, conflictDraft = false;
  Duration responseDelay = Duration.zero;
  Completer<Map<String, dynamic>>? delayedAdvance;

  @override
  Future<dynamic> get(String path) async {
    if (path == '/agent/runs') return [clone(run)];
    if (path.startsWith('/agent/runs/')) {
      if (failLoad) throw ApiException('网络断开');
      return clone(run);
    }
    if (path.startsWith('/reports/')) {
      return {
        'id': 'report1',
        'mode': 'demo',
        'markdown': '已确认的资料',
        'created_at': run['updated_at'],
      };
    }
    return [];
  }

  Map<String, dynamic> update(Map<String, dynamic> changes) {
    run = {...run, ...changes, 'version': (run['version'] as int) + 1};
    return clone(run);
  }

  @override
  Future<dynamic> post(String path, [Map<String, dynamic>? data]) async {
    if (responseDelay > Duration.zero) {
      await Future<void>.delayed(responseDelay);
    }
    posts.add(path);
    if (path == '/agent/runs') {
      run = {...runFixture(), 'goal': data!['goal'], 'record': data['record']};
      return clone(run);
    }
    if (path.endsWith('/advance')) {
      advanceCalls++;
      if (delayedAdvance != null) {
        update({'status': 'running'});
        return delayedAdvance!.future;
      }
      final record = agentMap(run['record']);
      if ('${record['patient_name']}'.isEmpty ||
          '${record['age_text']}'.isEmpty) {
        return update({
          'status': 'waiting_input',
          'questions': [
            {'field': 'age_text', 'question': '请补充姓名和年龄'},
          ],
        });
      }
      return update({
        'status': 'waiting_review',
        'artifact': artifactFixture(),
        'draft_hash': 'hash-original',
      });
    }
    if (path.endsWith('/input')) {
      inputSent = clone(data!);
      return update({
        'record': data['record'],
        'questions': [],
        'status': 'ready',
      });
    }
    if (path.endsWith('/confirm')) {
      confirms++;
      confirmed = clone(data!);
      return update({'status': 'completed', 'report_id': 'report1'});
    }
    if (path.endsWith('/cancel')) return update({'status': 'cancelled'});
    if (path.endsWith('/retry')) {
      return update({'status': 'ready', 'error': null});
    }
    throw StateError('Unexpected POST $path');
  }

  @override
  Future<dynamic> patch(String path, Map<String, dynamic> data) async {
    if (responseDelay > Duration.zero) {
      await Future<void>.delayed(responseDelay);
    }
    draftSent = clone(data);
    if (conflictDraft) {
      conflictDraft = false;
      update({});
      throw ApiException('旧版本', statusCode: 409);
    }
    return update({
      'artifact': {...agentMap(run['artifact']), 'sections': data['sections']},
      'draft_hash': 'hash-edited',
    });
  }
}

Future<void> open(
  WidgetTester tester,
  AgentApi api, {
  String? id = 'r1',
  Size size = const Size(1200, 1000),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(
    MaterialApp(
      home: AgentPage(api: api, initialRunId: id),
    ),
  );
  await tester.pumpAndSettle();
}

Future<void> tapKey(WidgetTester tester, String key) async {
  final finder = find.byKey(ValueKey(key));
  if (finder.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      finder,
      300,
      scrollable: find.byType(Scrollable).first,
    );
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  final box = tester.renderObject<RenderBox>(finder);
  final center = box.localToGlobal(box.size.center(Offset.zero));
  final viewHeight =
      tester.view.physicalSize.height / tester.view.devicePixelRatio;
  if (center.dy < 0 || center.dy >= viewHeight) {
    await tester.drag(
      find.byType(Scrollable).first,
      Offset(0, viewHeight / 2 - center.dy),
    );
    await tester.pumpAndSettle();
  }
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

void main() {
  test(
    'import keeps only accepted snapshot fields and preserves attachments',
    () {
      final record = agentRecord({
        'id': 'c1',
        'age': 28,
        'image_ids': ['i1'],
        'analysis': {'score': 1},
        'version': 4,
      }, isCase: true);
      expect(record['case_id'], 'c1');
      expect(record['age_text'], '28');
      expect(record['image_ids'], ['i1']);
      expect(record.containsKey('analysis'), false);
      expect(record.containsKey('version'), false);
    },
  );

  testWidgets('incomplete task pauses for input and resumes with full record', (
    tester,
  ) async {
    final api = AgentApi();
    await open(tester, api, id: null, size: const Size(390, 844));
    await tapKey(tester, 'agent-create');
    await tapKey(tester, 'agent-auto');
    expect(find.text('等待补充'), findsOneWidget);
    expect(api.advanceCalls, 1);
    await tester.enterText(
      find.byKey(const ValueKey('agent-input-patient_name')),
      '小清',
    );
    await tester.enterText(
      find.byKey(const ValueKey('agent-input-age_text')),
      '22',
    );
    await tester.enterText(
      find.byKey(const ValueKey('agent-input-symptoms')),
      '眼干两天',
    );
    await tapKey(tester, 'agent-submit-input');
    expect(api.inputSent?['record']['patient_name'], '小清');
    expect(api.inputSent?['record']['image_ids'], []);
    await tapKey(tester, 'agent-auto');
    expect(find.text('等待人工核对'), findsOneWidget);
    expect(api.confirms, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'opening history restores a ready run without automatically advancing',
    (tester) async {
      final api = AgentApi();
      await open(tester, api, id: null);
      await tester.tap(find.byTooltip('历史任务'));
      await tester.pumpAndSettle();
      await tapKey(tester, 'agent-history-r1');
      expect(find.text('整理眼科资料'), findsOneWidget);
      expect(api.advanceCalls, 0);
      await tapKey(tester, 'agent-step');
      expect(api.advanceCalls, 1);
      expect(find.text('等待人工核对'), findsOneWidget);
    },
  );

  testWidgets(
    'edited draft must be saved before explicit confirmation uses new hash',
    (tester) async {
      final api = AgentApi()..run = runFixture(status: 'waiting_review');
      await open(tester, api);
      await tester.enterText(
        find.byKey(const ValueKey('agent-section-preliminary_diagnosis')),
        '已核对用户输入，仍需补充检查',
      );
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('agent-confirm')))
            .onPressed,
        isNull,
      );
      await tapKey(tester, 'agent-save-draft');
      expect(
        api.draftSent?['sections']['preliminary_diagnosis'],
        '已核对用户输入，仍需补充检查',
      );
      await tapKey(tester, 'agent-confirm');
      expect(api.confirms, 0);
      await tester.tap(find.text('已核对，归档'));
      await tester.pumpAndSettle();
      expect(api.confirmed?['draft_hash'], 'hash-edited');
      expect(api.confirms, 1);
      expect(find.text('已确认归档'), findsOneWidget);
      await tapKey(tester, 'agent-report');
      expect(find.text('已确认的资料'), findsOneWidget);
      expect(find.text('导出 Markdown'), findsOneWidget);
    },
  );

  testWidgets(
    '409 preserves unsaved text and blocks confirm until reload and save',
    (tester) async {
      final api = AgentApi()
        ..run = runFixture(status: 'waiting_review')
        ..conflictDraft = true;
      await open(tester, api);
      await tester.enterText(
        find.byKey(const ValueKey('agent-section-past_history')),
        '本地待保存的补充史',
      );
      await tapKey(tester, 'agent-save-draft');
      expect(find.textContaining('本地输入已保留'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('agent-confirm')))
            .onPressed,
        isNull,
      );
      await tapKey(tester, 'agent-reload');
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('agent-section-past_history')),
            )
            .controller!
            .text,
        '本地待保存的补充史',
      );
      await tapKey(tester, 'agent-save-draft');
      expect(api.draftSent?['version'], 2);
      expect(api.draftSent?['sections']['past_history'], '本地待保存的补充史');
      expect(api.confirms, 0);
    },
  );

  testWidgets(
    'HPO phenotype dialog shows bilingual label and source provenance',
    (tester) async {
      final api = AgentApi()
        ..run = {
          ...runFixture(status: 'waiting_review'),
          'phenotypes': [
            {
              'hpo_id': 'HP:0007663',
              'label': '视力下降',
              'english_name': 'Decreased visual acuity',
              'category': '视功能',
              'matched_term': '左眼视物模糊',
              'check_points': '核对裸眼与矫正视力。',
              'source': 'Human Phenotype Ontology (HPO)',
              'source_url': 'https://hpo.jax.org/data/phenotypes/HP:0007663',
            },
          ],
        };
      await open(tester, api);

      await tester.tap(find.byType(ActionChip).first);
      await tester.pumpAndSettle();
      expect(find.text('中文名称：视力下降'), findsOneWidget);
      expect(find.text('English: Decreased visual acuity'), findsOneWidget);
      expect(find.text('HPO: HP:0007663'), findsOneWidget);
      expect(find.text('专科分类：视功能'), findsOneWidget);
      expect(find.text('原文匹配：左眼视物模糊'), findsOneWidget);
      expect(
        find.text('https://hpo.jax.org/data/phenotypes/HP:0007663'),
        findsOneWidget,
      );
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('agent-phenotype-dialog')),
        findsNothing,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'QC location buttons jump to and highlight each referenced section',
    (tester) async {
      final artifact = artifactFixture();
      artifact['quality'] = {
        ...agentMap(artifact['quality']),
        'conflicts': [
          {
            'id': 'conflict_two_fields',
            'severity': 'Blocker',
            'title': '左右眼记录不一致',
            'detail': '主诉与眼科检查记录的字段需要核对。',
            'locations': [
              {
                'field_path': 'symptoms',
                'section': 'chief_complaint',
                'field_label': '主诉',
              },
              {
                'field_path': 'examination',
                'section': 'ophthalmic_examination',
                'field_label': '眼科专科检查',
              },
            ],
          },
        ],
      };
      final api = AgentApi()
        ..run = {...runFixture(status: 'waiting_review'), 'artifact': artifact};
      await open(tester, api, size: const Size(390, 844));

      for (final section in ['chief_complaint', 'ophthalmic_examination']) {
        await tapKey(
          tester,
          'agent-conflict-locate-conflict_two_fields-$section',
        );
        final fieldFinder = find.byKey(ValueKey('agent-section-$section'));
        await tester.ensureVisible(fieldFinder);
        await tester.pumpAndSettle();
        final field = tester.widget<TextField>(fieldFinder);
        expect(field.decoration!.filled, isTrue);
        expect(field.decoration!.fillColor, const Color(0xFFFFF2C9));
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'legacy QC field names still resolve to ten-section editor fields',
    (tester) async {
      final artifact = artifactFixture();
      artifact['quality'] = {
        ...agentMap(artifact['quality']),
        'conflicts': [
          {
            'id': 'conflict_legacy_field',
            'title': '眼压记录需核对',
            'detail': '请核对原始测量记录。',
            'fields': ['examination'],
          },
        ],
      };
      final api = AgentApi()
        ..run = {...runFixture(status: 'waiting_review'), 'artifact': artifact};
      await open(tester, api);

      await tapKey(
        tester,
        'agent-conflict-locate-conflict_legacy_field-ophthalmic_examination',
      );
      final examination = tester.widget<TextField>(
        find.byKey(const ValueKey('agent-section-ophthalmic_examination')),
      );
      expect(examination.decoration!.fillColor, const Color(0xFFFFF2C9));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'unknown QC location metadata does not create a broken jump action',
    (tester) async {
      final artifact = artifactFixture();
      artifact['quality'] = {
        ...agentMap(artifact['quality']),
        'conflicts': [
          {
            'id': 'conflict_unknown_field',
            'title': '扩展字段需要人工核对',
            'detail': '来源提供了当前版本无法映射的字段。',
            'section': 'future_section',
            'field': 'future_field',
          },
        ],
      };
      final api = AgentApi()
        ..run = {...runFixture(status: 'waiting_review'), 'artifact': artifact};
      await open(tester, api);

      expect(
        find.byKey(
          const ValueKey(
            'agent-conflict-locate-conflict_unknown_field-future_section',
          ),
        ),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('agent-conflict-conflict_unknown_field')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('failed initial run read cannot advance or confirm', (
    tester,
  ) async {
    final api = AgentApi()..failLoad = true;
    await open(tester, api);
    expect(find.textContaining('任务读取失败'), findsOneWidget);
    expect(find.byKey(const ValueKey('agent-auto')), findsNothing);
    expect(find.byKey(const ValueKey('agent-confirm')), findsNothing);
    expect(api.posts, isEmpty);
    api.failLoad = false;
    await tapKey(tester, 'agent-reload');
    expect(find.byKey(const ValueKey('agent-auto')), findsOneWidget);
    expect(api.advanceCalls, 0);
  });

  testWidgets('failed task retries explicitly and waits before advancing', (
    tester,
  ) async {
    final api = AgentApi()
      ..run = {...runFixture(status: 'failed'), 'error': '模型服务暂不可用'};
    await open(tester, api);
    expect(find.text('模型服务暂不可用'), findsOneWidget);
    await tapKey(tester, 'agent-retry');
    expect(api.posts.last, '/agent/runs/r1/retry');
    expect(api.advanceCalls, 0);
    expect(find.byKey(const ValueKey('agent-auto')), findsOneWidget);
  });

  testWidgets('cancel ignores a late advance response', (tester) async {
    final api = AgentApi()..delayedAdvance = Completer<Map<String, dynamic>>();
    await open(tester, api);
    await tester.tap(find.byKey(const ValueKey('agent-auto')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('agent-cancel')));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('确认取消'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    api.delayedAdvance!.complete(runFixture(status: 'waiting_review'));
    await tester.pumpAndSettle();
    expect(find.text('已取消'), findsOneWidget);
    expect(find.byKey(const ValueKey('agent-confirm')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'pausing automatic execution finishes current step without another call',
    (tester) async {
      final api = AgentApi()
        ..delayedAdvance = Completer<Map<String, dynamic>>();
      await open(tester, api);
      await tester.tap(find.byKey(const ValueKey('agent-auto')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('agent-pause')));
      await tester.pump();
      api.delayedAdvance!.complete({...runFixture(), 'version': 3});
      await tester.pumpAndSettle();
      expect(api.advanceCalls, 1);
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('agent-auto')))
            .onPressed,
        isNotNull,
      );
      expect(tester.takeException(), isNull);
    },
  );

  for (final size in [const Size(360, 780), const Size(1440, 1000)]) {
    testWidgets('review layout remains readable at ${size.width}', (
      tester,
    ) async {
      final api = AgentApi()..run = runFixture(status: 'waiting_review');
      await open(tester, api, size: size);
      await tester.ensureVisible(find.byKey(const ValueKey('agent-confirm')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('用户输入快照'), findsOneWidget);
    });
  }

  testWidgets(
    'long edited mobile form returns to confirmed status after delayed save and archive',
    (tester) async {
      final api = AgentApi()
        ..run = runFixture(status: 'waiting_review')
        ..responseDelay = const Duration(milliseconds: 250);
      api.run['artifact']['sections'] = {
        for (final e in agentSectionLabels.entries)
          e.key: List.filled(30, '${e.value}中保留原始资料并标记未核实内容。').join('\n'),
      };
      api.run['events'] = [
        for (var i = 1; i <= 24; i++)
          {
            'seq': i,
            'type': 'tool_completed',
            'tool': 'check_record',
            'title': '检查资料$i',
            'status': 'ready',
            'input_summary': '输入摘要',
            'output_summary': '检查完成',
          },
      ];
      await open(tester, api, size: const Size(390, 844));
      final followUp = find.byKey(
        const ValueKey('agent-section-follow_up_plan'),
      );
      await tester.ensureVisible(followUp);
      await tester.pumpAndSettle();
      await tester.enterText(followUp, '人工补充后续资料准备内容');
      await tester.pump();
      final list = tester.widget<ListView>(
        find.byKey(const ValueKey('agent-scroll')),
      );
      expect(list.controller!.position.pixels, greaterThan(1000));
      await tapKey(tester, 'agent-save-draft');
      expect(api.draftSent?['sections']['follow_up_plan'], '人工补充后续资料准备内容');
      await tapKey(tester, 'agent-confirm');
      await tester.tap(find.text('已核对，归档'));
      await tester.pumpAndSettle();
      expect(api.run['status'], 'completed');
      expect(list.controller!.position.pixels, 0);
      expect(find.text('已确认归档').hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('agent-report')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );
}
