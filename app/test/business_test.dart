import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingyan_app/core/api.dart';
import 'package:qingyan_app/core/models.dart';
import 'package:qingyan_app/features/chat_page.dart';
import 'package:qingyan_app/features/diagnosis_page.dart';
import 'package:qingyan_app/features/reports_page.dart';
import 'package:qingyan_app/features/resources_page.dart';

class TestApi extends Api {
  final deleted = <String>[];
  final posted = <String>[];
  @override
  Future<dynamic> get(String path) async {
    if (path == '/reports') {
      return [
        {
          'id': 'r1',
          'title': '演示患者的眼健康报告',
          'patient_name': '演示患者',
          'created_at': '2026-11-04T12:00:00Z',
          'mode': 'demo',
          'summary': '测试报告摘要',
        },
      ];
    }
    return <dynamic>[];
  }

  @override
  Future<dynamic> delete(String path) async {
    deleted.add(path);
    return {};
  }

  @override
  Future<dynamic> post(String path, [Map<String, dynamic>? data]) async {
    posted.add(path);
    throw ApiException('测试：服务暂不可用');
  }
}

Widget host(Widget child) => MaterialApp(
  theme: ThemeData(useMaterial3: true),
  home: Scaffold(body: child),
);

void main() {
  testWidgets(
    'segmentation renders inline PNG, opens zoom, and rejects remote URLs',
    (tester) async {
      const mask =
          'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEklEQVR4nGNkmFbBwMDAxAAGAAxaARLPU6+9AAAAAElFTkSuQmCC';
      await tester.pumpWidget(
        host(
          const SingleChildScrollView(
            child: SegmentationPreview(maskBase64: mask),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('病灶分割掩膜'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('segmentation-preview')));
      await tester.pumpAndSettle();
      expect(find.byType(InteractiveViewer), findsOneWidget);
      await tester.tap(find.byTooltip('关闭掩膜'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        host(
          const SegmentationPreview(maskBase64: 'https://example.com/mask.png'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsNothing);
      expect(find.text('分割掩膜格式无效或超出大小限制，未显示图像。'), findsOneWidget);
    },
  );

  test('patient follow-up adapts to missing history and examination', () {
    const draft = PatientDraft(
      name: ' 演示患者 ',
      age: 20,
      sex: '未知',
      symptoms: '眼部干涩',
      history: '',
      examination: '',
      imageIds: ['image1'],
    );
    expect(draft.toJson()['patient_name'], '演示患者');
    expect(draft.followupQuestions.any((q) => q.contains('什么时候')), true);
    expect(draft.followupQuestions.any((q) => q.contains('药物')), true);
    expect(draft.followupQuestions.any((q) => q.contains('眼压')), true);
    const full = PatientDraft(
      name: '甲',
      age: 21,
      sex: '男',
      symptoms: '视力模糊两天',
      history: '无',
      examination: '已检查',
      imageIds: [],
    );
    expect(
      full.followupQuestions.length,
      lessThan(draft.followupQuestions.length),
    );
  });

  test(
    'analysis parser preserves explicit demo status and bounds progress',
    () {
      final result = AnalysisResult.fromJson({
        'mode': 'demo',
        'classification': [
          {'label': '示例', 'score': 2},
        ],
        'segmentation': {'status': 'not_performed', 'description': '未执行'},
      });
      expect(result.mode, 'demo');
      expect(result.classifications.single.score, 1);
      expect(result.segmentationStatus, 'not_performed');
    },
  );

  testWidgets(
    'chat renders all input actions without overflow on a 360px screen',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(host(ChatPage(api: TestApi())));
      await tester.pumpAndSettle();
      expect(find.byTooltip('语音转文字'), findsOneWidget);
      expect(find.byTooltip('上传图像'), findsOneWidget);
      expect(find.text('发送'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'patient form prevents empty submissions and accepts validated values',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = TestApi();
      await tester.pumpWidget(host(DiagnosisPage(api: api)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.text('请输入患者姓名'), findsOneWidget);
      expect(find.text('请输入 0–120 的整数'), findsOneWidget);
      expect(api.posted, isEmpty);
      await tester.enterText(
        find.widgetWithText(TextFormField, '患者姓名 *'),
        '演示患者',
      );
      await tester.enterText(find.widgetWithText(TextFormField, '年龄 *'), '21');
      await tester.enterText(
        find.widgetWithText(TextFormField, '主要症状 *'),
        '两天眼部干涩',
      );
      await tester.tap(find.text('下一步'));
      await tester.pumpAndSettle();
      expect(find.text('上传眼部检查图像'), findsOneWidget);
      await tester.tap(find.text('提交并分析'));
      await tester.pumpAndSettle();
      expect(find.text('请先上传至少一张眼底或 OCT 图像。'), findsOneWidget);
      expect(api.posted, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('cancel deletion does not remove a report; confirmation does', (
    tester,
  ) async {
    final api = TestApi();
    await tester.pumpWidget(host(ReportsPage(api: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('删除报告'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保留'));
    await tester.pumpAndSettle();
    expect(api.deleted, isEmpty);
    await tester.tap(find.byTooltip('删除报告'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('确认删除'));
    await tester.pumpAndSettle();
    expect(api.deleted, ['/reports/r1']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'treatment validates empty questions and displays service failure',
    (tester) async {
      final api = TestApi();
      await tester.pumpWidget(host(ResourcesPage(api: api)));
      await tester.pumpAndSettle();
      await tester.tap(find.text('治疗建议'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('查询建议'));
      await tester.pumpAndSettle();
      expect(api.posted, isEmpty);
      expect(find.text('请至少输入 2 个字描述你想了解的问题。'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '复诊需要准备什么？');
      await tester.tap(find.text('查询建议'));
      await tester.pumpAndSettle();
      expect(api.posted, ['/treatments']);
      expect(find.text('测试：服务暂不可用'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
