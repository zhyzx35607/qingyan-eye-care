import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingyan_app/core/api.dart';
import 'package:qingyan_app/features/records_page.dart';
import 'package:qingyan_app/widgets/record_review.dart';

Map<String, dynamic> reviewFixture() => {
  'complete_count': 1,
  'total_count': 3,
  'items': [
    {'field': 'symptoms', 'label': '主要症状', 'status': 'recorded'},
    {
      'field': 'history',
      'label': '既往史',
      'status': 'missing',
      'message': '请补充既往病史',
    },
    {'field': 'analysis', 'label': '图像分析', 'status': 'pending'},
  ],
  'evidence': [
    {
      'label': '症状描述',
      'source': 'user_input',
      'detail': '保存于本次病例',
      'mode': 'recorded',
    },
    {
      'label': '图像结果',
      'source': 'local_demo',
      'detail': '仅用于演示流程',
      'mode': 'demo',
    },
    {'label': '模型服务', 'source': '自有模型', 'mode': 'not_configured'},
  ],
};

class RecordsApi extends Api {
  final requested = <String>[];
  final deleted = <String>[];
  bool draftsUnavailable = false;
  bool timelineUnavailable = false;
  Completer<dynamic>? draftRead;
  List<Map<String, dynamic>> drafts = [
    {
      'id': 'd1',
      'patient_name': '张明',
      'symptoms': '持续眼部干涩',
      'updated_at': '2026-11-05T10:00:00Z',
      'version': 3,
      'step': 1,
    },
    {
      'id': 'd2',
      'patient_name': '',
      'symptoms': '视物模糊',
      'updated_at': '2026-11-05T09:00:00Z',
      'version': 1,
      'step': 0,
    },
  ];
  Map<String, dynamic> get caseDetail => {
    'id': 'c1',
    'patient_name': '李佳',
    'age': 24,
    'sex': '女',
    'symptoms': List.filled(8, '眼部干涩，记录症状变化与持续时间。').join(),
    'history': '无已知眼科病史',
    'examination': '检查资料由用户录入',
    'image_ids': ['i1'],
    'images': [
      {
        'id': 'i1',
        'name': '左眼检查.png',
        'modality': 'fundus',
        'width': 640,
        'height': 480,
      },
    ],
    'review': reviewFixture(),
    'timeline': {
      'visits': [
        {
          'case_id': 'c1',
          'created_at': '2026-11-05T10:00:00Z',
          'measurements': {
            'iop_mm_hg': {'right': 17.0},
            'visual_acuity_decimal': {'right': 0.8},
          },
        },
      ],
    },
    'timeline_notice': '趋势仅使用明确标注的检查值。',
    'reports': [
      {'id': 'r1', 'title': '首次诊疗报告'},
    ],
  };

  @override
  Future<dynamic> get(String path) async {
    requested.add(path);
    switch (path) {
      case '/drafts':
        if (draftsUnavailable) throw ApiException('草稿读取失败，请重试');
        return drafts;
      case '/cases':
        return [
          {
            'id': 'c1',
            'patient_name': '李佳',
            'symptoms': '眼部干涩',
            'created_at': '2026-11-05T10:00:00Z',
          },
        ];
      case '/drafts/d1':
        return draftRead == null
            ? {...drafts.first, 'age_text': '24', 'supplement': '服务端最新草稿'}
            : await draftRead!.future;
      case '/cases/c1':
        final detail = caseDetail;
        if (timelineUnavailable) {
          detail.remove('timeline');
          detail.remove('timeline_notice');
        }
        return detail;
      case '/reports/r1':
        return {
          'id': 'r1',
          'title': '首次诊疗报告',
          'created_at': '2026-11-05T10:00:00Z',
          'mode': 'demo',
          'markdown': '# 已归档报告\n\n来自病例报告接口。',
        };
      default:
        throw StateError('Unexpected request $path');
    }
  }

  @override
  Future<dynamic> delete(String path) async {
    deleted.add(path);
    drafts = drafts
        .where((record) => '/drafts/${record['id']}' != path)
        .toList();
    return {};
  }
}

Future<void> openRecords(
  WidgetTester tester,
  Api api, {
  ValueChanged<dynamic>? onResult,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: FilledButton(
              onPressed: () async {
                final result = await Navigator.push(
                  context,
                  MaterialPageRoute<dynamic>(
                    builder: (_) => RecordsPage(api: api),
                  ),
                );
                onResult?.call(result);
              },
              child: const Text('打开记录'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('打开记录'));
  await tester.pumpAndSettle();
}

void narrowScreen(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 720);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

void main() {
  testWidgets(
    'records search by symptoms, retain unnamed drafts, and switch to cases',
    (tester) async {
      narrowScreen(tester);
      final api = RecordsApi();
      await openRecords(tester, api);
      expect(find.text('患者记录与草稿'), findsOneWidget);
      expect(find.text('未命名患者'), findsOneWidget);
      expect(find.text('步骤：检查图像 · 版本 3'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('records-search')),
        '干涩',
      );
      await tester.pumpAndSettle();
      expect(find.text('张明'), findsOneWidget);
      expect(find.text('未命名患者'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('records-search')),
        '不存在',
      );
      await tester.pumpAndSettle();
      expect(find.text('没有匹配的记录'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('records-search')),
        '李佳',
      );
      await tester.tap(find.text('患者病例'));
      await tester.pumpAndSettle();
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Text && widget.data == '李佳',
        ),
        findsOneWidget,
      );
      expect(find.text('查看病例'), findsOneWidget);
      expect(api.requested, ['/drafts', '/cases']);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('later draft steps match the diagnosis workflow', (tester) async {
    final api = RecordsApi();
    api.drafts[0]['step'] = 2;
    api.drafts[1]['step'] = 3;
    await openRecords(tester, api);
    expect(find.text('步骤：分析结果 · 版本 3'), findsOneWidget);
    expect(find.text('步骤：问诊报告 · 版本 1'), findsOneWidget);
  });

  testWidgets('a failed draft load does not hide cases and can be retried', (
    tester,
  ) async {
    final api = RecordsApi()..draftsUnavailable = true;
    await openRecords(tester, api);
    expect(find.text('草稿读取失败，请重试'), findsOneWidget);
    await tester.tap(find.text('患者病例'));
    await tester.pumpAndSettle();
    expect(find.text('李佳'), findsOneWidget);
    await tester.tap(find.text('草稿'));
    await tester.pumpAndSettle();
    api.draftsUnavailable = false;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('张明'), findsOneWidget);
    expect(find.text('草稿读取失败，请重试'), findsNothing);
    expect(api.requested.where((p) => p == '/drafts').length, 2);
  });

  testWidgets(
    'draft resume fetches latest detail and blocks duplicate selection',
    (tester) async {
      final api = RecordsApi()..draftRead = Completer<dynamic>();
      dynamic result;
      await openRecords(tester, api, onResult: (value) => result = value);
      await tester.tap(find.text('继续编辑').first);
      await tester.pump();
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, '继续编辑').first,
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('继续编辑').first);
      await tester.pump();
      expect(api.requested.where((p) => p == '/drafts/d1').length, 1);
      api.draftRead!.complete({
        'id': 'd1',
        'version': 4,
        'symptoms': '服务端最新草稿',
      });
      await tester.pumpAndSettle();
      expect(result['kind'], 'draft');
      expect(result['record']['version'], 4);
      expect(result['record']['symptoms'], '服务端最新草稿');
      expect(find.text('打开记录'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'cancelled draft deletion is preserved; confirmed deletion updates the list',
    (tester) async {
      final api = RecordsApi();
      await openRecords(tester, api);
      await tester.tap(find.byTooltip('删除草稿').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('保留'));
      await tester.pumpAndSettle();
      expect(api.deleted, isEmpty);
      expect(find.text('张明'), findsOneWidget);
      await tester.tap(find.byTooltip('删除草稿').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('确认删除'));
      await tester.pumpAndSettle();
      expect(api.deleted, ['/drafts/d1']);
      expect(find.text('张明'), findsNothing);
      expect(find.text('未命名患者'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'empty drafts show a recoverable state and refresh reloads saved data',
    (tester) async {
      final api = RecordsApi();
      final saved = api.drafts;
      api.drafts = [];
      await openRecords(tester, api);
      expect(find.text('暂无诊疗草稿'), findsOneWidget);
      api.drafts = saved;
      await tester.tap(find.byTooltip('刷新记录'));
      await tester.pumpAndSettle();
      expect(find.text('张明'), findsOneWidget);
      expect(find.text('暂无诊疗草稿'), findsNothing);
    },
  );

  testWidgets(
    'case details scroll on mobile, open an existing report, and return the full case',
    (tester) async {
      narrowScreen(tester);
      final api = RecordsApi();
      dynamic result;
      await openRecords(tester, api, onResult: (value) => result = value);
      await tester.tap(find.text('患者病例'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看病例'));
      await tester.pumpAndSettle();
      expect(find.text('患者病例详情'), findsOneWidget);
      expect(find.text('继续诊疗'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('case-detail-narrow-layout')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('case-detail-trend')), findsOneWidget);
      expect(find.text('眼压（mmHg）'), findsOneWidget);
      await tester.ensureVisible(find.text('左眼检查.png\n眼底图像 · 640 × 480 像素'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.ensureVisible(find.text('查看报告：首次诊疗报告'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('查看报告：首次诊疗报告'));
      await tester.pumpAndSettle();
      expect(api.requested, contains('/reports/r1'));
      expect(find.text('已归档报告'), findsOneWidget);
      await tester.tap(find.byTooltip('关闭报告'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('继续诊疗'));
      await tester.pumpAndSettle();
      expect(result['kind'], 'case');
      expect(result['record']['id'], 'c1');
      expect(result['record']['images'].single['id'], 'i1');
      expect(result['record']['review']['complete_count'], 1);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'case detail switches to two columns at tablet and desktop widths',
    (tester) async {
      for (final size in [const Size(800, 900), const Size(1440, 1000)]) {
        tester.view.physicalSize = size;
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        final api = RecordsApi();
        await openRecords(tester, api);
        await tester.tap(find.text('患者病例'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('查看病例'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('case-detail-wide-layout')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('case-detail-trend')), findsOneWidget);
        expect(find.text('已有报告（1）'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.tap(find.byTooltip('关闭病例'));
        await tester.pumpAndSettle();
      }
    },
  );

  testWidgets('case detail keeps core fields when no timeline is returned', (
    tester,
  ) async {
    narrowScreen(tester);
    final api = RecordsApi()..timelineUnavailable = true;
    await openRecords(tester, api);
    await tester.tap(find.text('患者病例'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看病例'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('case-detail-narrow-layout')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('case-detail-trend')), findsNothing);
    expect(find.text('眼部干涩，记录症状变化与持续时间。' * 8), findsOneWidget);
    expect(find.text('资料完整性检查'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('case detail remains stacked below the two-column breakpoint', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(760, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = RecordsApi();
    await openRecords(tester, api);
    await tester.tap(find.text('患者病例'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('查看病例'));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('case-detail-narrow-layout')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('case-detail-wide-layout')), findsNothing);
    expect(find.byKey(const ValueKey('case-detail-trend')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'review preserves provenance modes and only missing items invoke editing',
    (tester) async {
      narrowScreen(tester);
      final edited = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: RecordReviewCard(
                review: reviewFixture(),
                onEditField: edited.add,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('资料完整性检查'), findsOneWidget);
      expect(find.text('已记录 1/3 项，不代表诊断准确率'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('review-field-symptoms')));
      expect(edited, isEmpty);
      await tester.tap(find.byKey(const ValueKey('review-field-history')));
      expect(edited, ['history']);
      expect(find.text('症状描述 · 已记录'), findsOneWidget);
      expect(find.text('图像结果 · 演示数据'), findsOneWidget);
      expect(find.text('模型服务 · 尚未配置'), findsOneWidget);
      expect(find.text('来源：用户录入'), findsOneWidget);
      expect(find.text('来源：本地演示'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'backend provenance labels are readable and preserve unknown values',
    (tester) async {
      narrowScreen(tester);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: RecordReviewCard(
                review: {
                  'complete_count': 0,
                  'total_count': 0,
                  'items': <dynamic>[],
                  'evidence': [
                    {
                      'label': '待上传图像',
                      'source': 'uploaded_files',
                      'mode': 'missing',
                    },
                    {
                      'label': '图像推理',
                      'source': 'image_service',
                      'mode': 'live',
                    },
                    {'label': '文本摘要', 'source': 'text_model', 'mode': 'live'},
                    {
                      'label': '模板摘要',
                      'source': 'local_template',
                      'mode': 'demo',
                    },
                    {'label': '尚无分析', 'source': 'none', 'mode': 'none'},
                    {'label': '未知方式', 'source': 'unknown', 'mode': 'unknown'},
                    {
                      'label': '扩展服务',
                      'source': 'custom_provider',
                      'mode': 'custom_mode',
                    },
                  ],
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final source in [
        '上传附件',
        '图像服务',
        '文本模型',
        '本地模板',
        '未获得来源',
        '未标注来源',
        'custom_provider',
      ]) {
        expect(find.text('来源：$source'), findsOneWidget);
      }
      expect(find.text('待上传图像 · 待补充'), findsOneWidget);
      expect(find.text('图像推理 · AI 服务结果'), findsOneWidget);
      expect(find.text('模板摘要 · 演示数据'), findsOneWidget);
      expect(find.text('尚无分析 · 尚未获得结果'), findsOneWidget);
      expect(find.text('未知方式 · 处理方式未知'), findsOneWidget);
      expect(find.text('扩展服务 · custom_mode'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
