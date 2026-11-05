import 'dart:ui' as ui;
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:integration_test/integration_test.dart';
import 'package:qingyan_app/core/api.dart';
import 'package:qingyan_app/main.dart';

// Text is injected through Flutter's test input and the photo picker uses a fixture.
// HTTP, SQLite, WebSocket, pages and
// optional Android share sheet all use their real implementations.
class FixturePicker extends ImagePickerPlatform {
  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawColor(const Color(0xFFEAF3F0), BlendMode.src);
    final label = TextPainter(
      text: const TextSpan(
        text: 'SYNTHETIC TEST\nNOT CLINICAL DATA',
        style: TextStyle(color: Colors.black, fontSize: 25),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 480);
    label.paint(canvas, const Offset(20, 200));
    final image = await recorder.endRecording().toImage(512, 512);
    final bytes = (await image.toByteData(
      format: ui.ImageByteFormat.png,
    ))!.buffer.asUint8List();
    image.dispose();
    return XFile.fromData(
      bytes,
      name: 'synthetic-test.png',
      mimeType: 'image/png',
    );
  }
}

Future<void> waitFor(
  WidgetTester tester,
  bool Function() ready, {
  String reason = 'UI response',
  int seconds = 25,
}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (!ready() && DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 200));
  }
  expect(ready(), isTrue, reason: reason);
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> reveal(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    final pageScrollables = find.byElementPredicate((element) {
      final widget = element.widget;
      if (widget is! Scrollable ||
          (widget.axisDirection != AxisDirection.down &&
              widget.axisDirection != AxisDirection.up) ||
          ModalRoute.of(element)?.isCurrent == false) {
        return false;
      }
      var nested = false;
      element.visitAncestorElements((ancestor) {
        final ancestorWidget = ancestor.widget;
        if (ancestorWidget is EditableText ||
            (ancestorWidget is Scrollable &&
                (ancestorWidget.axisDirection == AxisDirection.down ||
                    ancestorWidget.axisDirection == AxisDirection.up))) {
          nested = true;
          return false;
        }
        return true;
      });
      return !nested;
    });
    expect(
      pageScrollables.evaluate(),
      isNotEmpty,
      reason: 'A visible page scrollable is required to reveal $finder',
    );
    final scrollable = pageScrollables.first;
    final position = tester.state<ScrollableState>(scrollable).position;
    // Lazy lists may have disposed a header above the current form position.
    // Reset the page, excluding text-input scroll views, then search downward.
    position.jumpTo(position.minScrollExtent);
    await tester.pump(const Duration(milliseconds: 300));
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        240,
        scrollable: scrollable,
        maxScrolls: 30,
      );
    }
  }
  await tester.ensureVisible(finder);
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> tap(WidgetTester tester, Finder finder) async {
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump(const Duration(milliseconds: 300));
  await reveal(tester, finder);
  await tester.tap(finder);
  await tester.pump(const Duration(milliseconds: 500));
}

void checkInput(
  TextEditingController controller,
  String expected,
  String stage,
) {
  debugPrint(
    'QINGYAN_INPUT_$stage length=${controller.text.length} expected=${expected.length}',
  );
  expect(controller.text, expected, reason: 'Input must persist at $stage');
}

Future<TextEditingController?> fill(
  WidgetTester tester,
  Finder finder,
  String text, {
  String? diagnosticLabel,
}) async {
  await reveal(tester, finder);
  final field = tester.widget(finder);
  final controller = switch (field) {
    TextField() => field.controller,
    TextFormField() => field.controller,
    _ => null,
  };
  await tester.enterText(finder, text);
  if (diagnosticLabel != null) {
    expect(controller, isNotNull);
    checkInput(controller!, text, '${diagnosticLabel}_AFTER_ENTER');
  }
  FocusManager.instance.primaryFocus?.unfocus();
  await tester.pump(const Duration(milliseconds: 300));
  if (diagnosticLabel != null) {
    checkInput(controller!, text, '${diagnosticLabel}_AFTER_BLUR');
  }
  return controller;
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Android: model settings, recoverable diagnosis, records and report snapshots',
    (tester) async {
      tester.testTextInput.register();
      addTearDown(tester.testTextInput.unregister);
      final api = Api();
      await api.initialize();
      expect(api.health['status'], 'ok');
      expect(
        api.health['image_configured'],
        false,
        reason: 'Use the local demo backend for this test',
      );
      final stamp = DateTime.now().millisecondsSinceEpoch.toString();
      final username = 'android_$stamp';
      await api.register({
        'username': username,
        'password': 'AndroidTest@2026',
        'name': 'Android验收',
        'phone': '139${stamp.substring(stamp.length - 8)}',
        'role': 'patient',
      });
      await api.logout();
      await tester.pumpWidget(QingyanApp(api: api));
      await fill(tester, find.widgetWithText(TextFormField, '用户名'), username);
      await fill(
        tester,
        find.widgetWithText(TextFormField, '密码'),
        'AndroidTest@2026',
      );
      await tap(tester, find.text('进入清眼'));
      await waitFor(
        tester,
        () => find.text('你好，Android验收').evaluate().isNotEmpty,
        reason: 'Login completes',
      );

      await tap(tester, find.byTooltip('个人与连接设置'));
      await tap(tester, find.text('模型服务接入'));
      await waitFor(
        tester,
        () => find.byKey(const ValueKey('model-url')).evaluate().isNotEmpty,
      );
      await fill(
        tester,
        find.byKey(const ValueKey('model-url')),
        'http://127.0.0.1:8000/v1',
      );
      await fill(
        tester,
        find.byKey(const ValueKey('model-name')),
        'future-model',
      );
      await tap(tester, find.text('保存配置'));
      await waitFor(
        tester,
        () => find.textContaining('配置已保存').evaluate().isNotEmpty,
      );
      final stored = await api.get('/settings/model');
      expect(stored['base_url'], 'http://127.0.0.1:8000/v1');
      expect(stored['source'], 'server');
      expect(api.health['ai_configured'], false);
      if (const bool.fromEnvironment('VERIFY_NATIVE_SHARE')) {
        debugPrint('QINGYAN_MODEL_SETTINGS_READY');
        await tester.pump(const Duration(seconds: 3));
      }
      await tap(tester, find.byType(BackButton));

      await tap(tester, find.widgetWithText(NavigationDestination, '智能问诊'));
      await fill(tester, find.byType(TextField), '两天眼部干涩，想整理就诊资料。');
      await tap(tester, find.text('发送'));
      await waitFor(tester, () => find.text('停止').evaluate().isEmpty);
      var conversations = await api.get('/conversations') as List;
      final conversation = await api.get(
        '/conversations/${conversations.first['id']}',
      );
      expect((conversation['messages'] as List).length, 2);
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      await waitFor(
        tester,
        () => tester.widget<TextField>(find.byType(TextField)).enabled != false,
      );
      await fill(tester, find.byType(TextField), '双眼，无外伤，这是虚构测试。');
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '双眼，无外伤，这是虚构测试。',
      );
      await tap(tester, find.text('发送'));
      await tester.pumpAndSettle(const Duration(milliseconds: 200));
      await waitFor(
        tester,
        () => tester.widget<TextField>(find.byType(TextField)).enabled != false,
      );
      expect(
        ((await api.get(
                  '/conversations/${conversations.first['id']}',
                ))['messages']
                as List)
            .length,
        4,
      );

      await tap(tester, find.byTooltip('语音对话'));
      await tap(tester, find.text('连接检查'));
      await waitFor(
        tester,
        () => find.textContaining('实时语音未配置').evaluate().isNotEmpty,
      );
      await tap(tester, find.text('开始通话'));
      await waitFor(tester, () => find.text('暂时无法开始通话').evaluate().isNotEmpty);
      expect(find.textContaining('实时语音服务尚未配置'), findsOneWidget);
      await tap(tester, find.byType(BackButton));

      final originalPicker = ImagePickerPlatform.instance;
      ImagePickerPlatform.instance = FixturePicker();
      addTearDown(() => ImagePickerPlatform.instance = originalPicker);
      await tap(tester, find.widgetWithText(NavigationDestination, '辅助诊疗'));
      final patientName = find.widgetWithText(TextFormField, '患者姓名 *');
      await fill(tester, patientName, 'Android虚构患者');
      await tap(tester, find.text('保存草稿'));
      await waitFor(
        tester,
        () => find.textContaining('已保存 · 版本 1').evaluate().isNotEmpty,
        reason:
            'An incomplete draft is saved without required-field validation',
      );
      final drafts = await api.get('/drafts') as List;
      expect(drafts, hasLength(1));
      final draftId = drafts.single['id'];
      final partialDraft = await api.get('/drafts/$draftId');
      expect(partialDraft['patient_name'], 'Android虚构患者');
      expect(partialDraft['age_text'], isEmpty);
      expect(partialDraft['symptoms'], isEmpty);
      expect(partialDraft['image_ids'], isEmpty);
      expect(partialDraft['case_id'], isNull);
      expect(partialDraft['step'], 0);
      expect(await api.get('/cases'), isEmpty);

      // Replace an unsaved edit to prove recovery reads the persisted draft.
      await fill(tester, patientName, '未保存的临时修改');
      await tap(tester, find.text('患者记录与草稿'));
      await waitFor(tester, () => find.text('继续编辑').evaluate().isNotEmpty);
      expect(find.text('尚未填写症状'), findsOneWidget);
      debugPrint('QINGYAN_DRAFTS_READY');
      await tester.pump(const Duration(seconds: 2));
      await fill(
        tester,
        find.byKey(const ValueKey('records-search')),
        'Android虚构患者',
      );
      await tap(tester, find.text('继续编辑'));
      await waitFor(tester, () => find.text('当前资料尚未保存').evaluate().isNotEmpty);
      await tap(tester, find.text('放弃修改并继续'));
      await waitFor(
        tester,
        () =>
            patientName.evaluate().isNotEmpty &&
            tester.widget<TextFormField>(patientName).controller!.text ==
                'Android虚构患者',
        reason: 'The partial draft replaces unsaved form contents',
      );
      expect(
        tester
            .widget<TextFormField>(find.widgetWithText(TextFormField, '年龄 *'))
            .controller!
            .text,
        isEmpty,
      );
      await fill(tester, find.widgetWithText(TextFormField, '年龄 *'), '23');
      await tap(tester, find.byType(DropdownButtonFormField<String>));
      await tap(tester, find.text('男').last);
      await fill(
        tester,
        find.widgetWithText(TextFormField, '主要症状 *'),
        '双眼干涩两天，仅为自动验收数据',
      );
      await fill(tester, find.widgetWithText(TextFormField, '既往病史与用药'), '无');
      await fill(
        tester,
        find.widgetWithText(TextFormField, '相关检查信息'),
        '未做临床检查；本次仅使用合成图片验收。',
      );
      await tap(tester, find.text('下一步'));
      await tap(tester, find.text('上传眼底图像'));
      await waitFor(
        tester,
        () => find.text('512 × 512').evaluate().isNotEmpty,
        reason: 'Real multipart upload',
      );
      await tap(tester, find.text('提交并分析'));
      await waitFor(tester, () => find.text('图像分析结果').evaluate().isNotEmpty);
      await tap(tester, find.text('保存草稿'));
      await waitFor(
        tester,
        () => find.textContaining('已保存 · 版本 2').evaluate().isNotEmpty,
        reason:
            'The existing draft retains uploaded images and analysis progress',
      );
      final analyzedDraft = await api.get('/drafts/$draftId');
      expect((await api.get('/drafts') as List), hasLength(1));
      expect(analyzedDraft['version'], 2);
      expect(analyzedDraft['step'], 2);
      expect(analyzedDraft['images'], hasLength(1));
      final imageId = (analyzedDraft['image_ids'] as List).single;
      expect(analyzedDraft['images'].single['id'], imageId);
      expect(analyzedDraft['images'].single['width'], 512);
      expect(analyzedDraft['images'].single['height'], 512);
      final caseId = analyzedDraft['case_id'];
      expect(caseId, isNotNull);
      expect(analyzedDraft['linked_case']['id'], caseId);
      expect(analyzedDraft['linked_case']['analysis']['mode'], 'demo');

      await tap(tester, find.text('患者记录与草稿'));
      await waitFor(tester, () => find.text('继续编辑').evaluate().isNotEmpty);
      await tap(tester, find.text('患者病例'));
      await waitFor(tester, () => find.text('查看病例').evaluate().isNotEmpty);
      await tap(tester, find.text('查看病例'));
      await waitFor(tester, () => find.text('患者病例详情').evaluate().isNotEmpty);
      expect(find.text('检查附件（1）'), findsOneWidget);
      expect(find.textContaining('512 × 512 像素'), findsOneWidget);
      await tap(tester, find.byTooltip('关闭病例'));
      await tap(tester, find.text('草稿'));
      await tap(tester, find.text('继续编辑'));
      final saveDraftButton = find.ancestor(
        of: find.text('保存草稿'),
        matching: find.byWidgetPredicate((widget) => widget is OutlinedButton),
      );
      await waitFor(
        tester,
        () =>
            find.text('图像分析结果').evaluate().isNotEmpty &&
            saveDraftButton.evaluate().isNotEmpty &&
            tester.widget<OutlinedButton>(saveDraftButton).onPressed != null,
        reason:
            'Restoring the analyzed draft returns to its saved analysis step',
      );
      debugPrint('QINGYAN_RESTORED_READY');
      await tester.pump(const Duration(seconds: 2));
      expect(await api.get('/cases'), hasLength(1));
      await tap(tester, find.text('上一步'));
      expect(find.text('512 × 512'), findsOneWidget);
      expect(find.byTooltip('移除此图像'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Image && widget.image is MemoryImage,
        ),
        findsOneWidget,
        reason: 'The recovered attachment is downloaded and rendered',
      );
      await tap(tester, find.text('检查资料'));
      await waitFor(tester, () => find.text('资料完整性检查').evaluate().isNotEmpty);
      await tester.ensureVisible(find.text('资料完整性检查'));
      await tester.pump(const Duration(milliseconds: 300));
      debugPrint('QINGYAN_REVIEW_READY');
      await tester.pump(const Duration(seconds: 2));
      expect(find.text('补充问诊 · 待补充'), findsOneWidget);
      expect(find.text('图像分析来源 · 待处理'), findsOneWidget);
      expect(find.text('来源：本地演示'), findsOneWidget);
      // A missing-field action should preserve the linked analysis and open follow-up.
      await tap(tester, find.byKey(const ValueKey('review-field-supplement')));
      const supplement = '双眼不适，持续两天，无外伤；虚构验收记录。';
      const disease = '眼部不适资料整理，待医生评估';
      final supplementController = (await fill(
        tester,
        find.widgetWithText(TextField, '补充问诊记录'),
        supplement,
        diagnosticLabel: 'SUPPLEMENT',
      ))!;
      final diseaseController = (await fill(
        tester,
        find.widgetWithText(TextField, '关注疾病或评估方向'),
        disease,
        diagnosticLabel: 'DISEASE',
      ))!;
      checkInput(supplementController, supplement, 'SUPPLEMENT_AFTER_DISEASE');
      await reveal(tester, find.text('生成报告'));
      checkInput(supplementController, supplement, 'SUPPLEMENT_BEFORE_REPORT');
      checkInput(diseaseController, disease, 'DISEASE_BEFORE_REPORT');
      await tap(tester, find.text('生成报告'));
      await waitFor(tester, () => find.text('本次报告已生成').evaluate().isNotEmpty);
      final reports = await api.get('/reports') as List;
      expect(reports.length, 1);
      expect(reports.single['patient_name'], 'Android虚构患者');
      final id = reports.single['id'];
      final report = await api.get('/reports/$id');
      expect(report['case_id'], caseId);
      expect(report['schema_version'], 2);
      expect(report['supplement'], supplement);
      expect(report['disease'], disease);
      expect(report['mode'], 'demo');
      final review = report['review'] as Map;
      final reviewItems = review['items'] as List;
      expect(
        reviewItems.singleWhere(
          (item) => item['field'] == 'supplement',
        )['status'],
        'recorded',
      );
      expect(
        reviewItems.singleWhere(
          (item) => item['field'] == 'image_ids',
        )['status'],
        'recorded',
      );
      expect(
        reviewItems.singleWhere(
          (item) => item['field'] == 'analysis',
        )['status'],
        'pending',
        reason: 'Demo analysis must not count as verified clinical evidence',
      );
      expect(review['complete_count'], lessThan(review['total_count']));
      final evidence = review['evidence'] as List;
      expect(
        evidence.map((item) => item['source']),
        containsAll([
          'user_input',
          'uploaded_files',
          'local_demo',
          'local_template',
        ]),
      );
      final savedCase = await api.get('/cases/$caseId');
      expect(savedCase['image_ids'], [imageId]);
      expect((savedCase['reports'] as List).single['id'], id);
      for (final format in ['html', 'markdown']) {
        final content = await api.dio.get(
          '${api.baseUrl}/api/reports/$id/export?format=$format',
          options: Options(
            headers: {'Authorization': 'Bearer ${api.token}'},
            responseType: ResponseType.plain,
          ),
        );
        expect(content.data, contains('Android虚构患者'));
        expect(content.data, contains(supplement));
        expect(content.data, contains('资料完整性检查'));
        expect(content.data, contains('资料来源'));
      }
      await tap(tester, find.widgetWithText(NavigationDestination, '报告档案'));
      await waitFor(
        tester,
        () => find.text('Android虚构患者 · 辅助问诊报告').evaluate().isNotEmpty,
      );
      await tap(tester, find.text('查看报告'));
      expect(find.text('诊疗报告'), findsOneWidget);
      if (const bool.fromEnvironment('VERIFY_NATIVE_SHARE')) {
        await tap(tester, find.text('导出可打印报告'));
        debugPrint('QINGYAN_NATIVE_SHARE_READY');
        // The host verification script captures the Android share sheet and
        // dismisses it with Back. No share destination or recipient is selected.
        await waitFor(
          tester,
          () => find.text('导出可打印报告').evaluate().isNotEmpty,
          reason: 'Android share sheet dismissed by host',
          seconds: 50,
        );
      }
      await tap(tester, find.byTooltip('关闭报告'));
      await tap(tester, find.byTooltip('删除报告'));
      await tap(tester, find.text('确认删除'));
      await waitFor(tester, () => find.text('还没有生成报告').evaluate().isNotEmpty);
      expect(await api.get('/reports'), isEmpty);
      expect(tester.takeException(), isNull);
      debugPrint('QINGYAN_ANDROID_FLOW_PASSED');
    },
  );
}
