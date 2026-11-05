import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:qingyan_app/core/api.dart';
import 'package:qingyan_app/features/diagnosis_page.dart';

const _png =
    'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEklEQVR4nGNkmFbBwMDAxAAGAAxaARLPU6+9AAAAAElFTkSuQmCC';

Map<String, dynamic> _image(String id) => {
  'id': id,
  'name': '$id.png',
  'modality': 'fundus',
  'width': 2,
  'height': 2,
};

Map<String, dynamic> _draft({
  String id = 'd1',
  int step = 0,
  List<String> imageIds = const [],
  bool analyzed = false,
}) {
  final patient = <String, dynamic>{
    'patient_name': '已保存患者',
    'age': 24,
    'sex': '女',
    'symptoms': '双眼干涩两天',
    'history': '无',
    'examination': '待补充检查',
    'image_ids': imageIds,
  };
  return {
    ...patient,
    'id': id,
    'version': 5,
    'age_text': '24',
    'step': step,
    'supplement': '患者补充：无其他情况',
    'disease': '待评估',
    'case_id': analyzed ? 'c1' : null,
    'images': imageIds.map(_image).toList(),
    'linked_case': analyzed
        ? {
            ...patient,
            'id': 'c1',
            'analysis': {
              'mode': 'demo',
              'summary': '可信关联病例中的演示分析',
              'quality': '图像格式已验证',
              'classification': <dynamic>[],
              'segmentation': {
                'status': 'not_performed',
                'description': '演示模式未执行分割',
              },
            },
          }
        : null,
    'created_at': '2026-11-05T09:00:00Z',
    'updated_at': '2026-11-05T10:00:00Z',
  };
}

class DraftApi extends Api {
  final records = <String, Map<String, dynamic>>{};
  final requested = <String>[];
  final imageRequests = <String>[];
  final posted = <Map<String, dynamic>>[];
  final postedPaths = <String>[];
  final patched = <Map<String, dynamic>>[];
  final detailReads = <String, int>{};
  List<String> listedIds = [];
  String? failingDetail;
  String? failingImage;
  bool conflict = false;
  Completer<void>? draftSave;

  @override
  Future<dynamic> get(String path) async {
    requested.add(path);
    if (path == '/drafts') {
      return listedIds.map((id) => records[id]!).toList();
    }
    if (path == '/cases') return <dynamic>[];
    if (path.startsWith('/drafts/')) {
      final id = path.split('/').last;
      final reads = detailReads.update(
        id,
        (value) => value + 1,
        ifAbsent: () => 1,
      );
      // RecordsPage reads once before returning the selection; DiagnosisPage
      // must handle a failed authoritative reread without clearing its form.
      if (id == failingDetail && reads > 1) {
        throw ApiException('详情读取失败', statusCode: 503);
      }
      if (records.containsKey(id)) return {...records[id]!};
    }
    throw StateError('Unexpected GET $path');
  }

  @override
  Future<Uint8List> imageContent(String id) async {
    imageRequests.add(id);
    if (id == failingImage) throw ApiException('附件读取失败', statusCode: 404);
    return base64Decode(_png);
  }

  @override
  Future<dynamic> post(String path, [Map<String, dynamic>? data]) async {
    postedPaths.add(path);
    if (path == '/records/review') {
      return {
        'complete_count': 0,
        'total_count': 1,
        'items': [
          {
            'field': 'image_ids',
            'label': '检查图像',
            'status': 'pending',
            'message': '尚未关联检查图像。',
          },
        ],
        'evidence': <dynamic>[],
      };
    }
    if (path != '/drafts') throw StateError('Unexpected POST $path');
    final payload = Map<String, dynamic>.from(data!);
    posted.add(payload);
    if (draftSave != null) await draftSave!.future;
    final saved = {
      ...payload,
      'id': 'new-${posted.length}',
      'version': 1,
      'updated_at': '2026-11-05T11:00:00Z',
    };
    records[saved['id'] as String] = saved;
    return saved;
  }

  @override
  Future<dynamic> upload(XFile file, String modality) async => {
    ..._image('uploaded-image'),
    'modality': modality,
  };

  @override
  Future<dynamic> patch(String path, Map<String, dynamic> data) async {
    patched.add({'path': path, ...data});
    if (conflict) throw ApiException('草稿已有新版本', statusCode: 409);
    final id = path.split('/').last;
    return {
      ...data,
      'id': id,
      'version': (data['version'] as int) + 1,
      'updated_at': '2026-11-05T11:00:00Z',
    };
  }
}

class DraftFixturePicker extends ImagePickerPlatform {
  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => XFile.fromData(
    base64Decode(_png),
    name: 'draft-test.png',
    mimeType: 'image/png',
  );
}

Future<void> _open(WidgetTester tester, DraftApi api, {String? draftId}) async {
  tester.view.physicalSize = const Size(900, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  addTearDown(api.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(useMaterial3: true),
      home: Scaffold(
        body: DiagnosisPage(
          api: api,
          initialRecord: draftId == null
              ? null
              : {
                  'kind': 'draft',
                  'record': {'id': draftId},
                },
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

Finder _field(String label) => find.widgetWithText(TextFormField, label);

String _fieldText(WidgetTester tester, String label) =>
    tester.widget<TextFormField>(_field(label)).controller!.text;

Future<void> _tap(
  WidgetTester tester,
  String text, {
  bool settle = true,
}) async {
  await tester.ensureVisible(find.text(text));
  await tester.tap(find.text(text));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    // The form retains its busy state while awaiting the conflict dialog.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }
}

void main() {
  testWidgets('image checklist shortcut cannot submit an empty patient age', (
    tester,
  ) async {
    final api = DraftApi();
    final originalPicker = ImagePickerPlatform.instance;
    ImagePickerPlatform.instance = DraftFixturePicker();
    addTearDown(() => ImagePickerPlatform.instance = originalPicker);
    await _open(tester, api);
    await tester.enterText(_field('患者姓名 *'), '待补充年龄患者');
    await tester.enterText(_field('主要症状 *'), '双眼干涩两天');
    await _tap(tester, '检查资料');
    await tester.tap(find.byKey(const ValueKey('review-field-image_ids')));
    await tester.pumpAndSettle();
    expect(find.text('上传眼部检查图像'), findsOneWidget);
    await _tap(tester, '上传眼底图像');
    expect(find.byType(Image), findsOneWidget);
    await _tap(tester, '提交并分析');

    expect(find.text('建立本次诊疗资料'), findsOneWidget);
    expect(_fieldText(tester, '年龄 *'), '');
    expect(_fieldText(tester, '患者姓名 *'), '待补充年龄患者');
    expect(_fieldText(tester, '主要症状 *'), '双眼干涩两天');
    expect(find.textContaining('请先完整填写患者姓名、0–120 岁整数年龄'), findsOneWidget);
    expect(api.postedPaths, ['/records/review']);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'protected diagnosis route blocks busy back and confirms dirty back',
    (tester) async {
      tester.view.physicalSize = const Size(900, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final api = DraftApi()..draftSave = Completer<void>();
      addTearDown(api.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: FilledButton(
                onPressed: () => Navigator.push<void>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => Scaffold(
                      appBar: AppBar(title: const Text('诊疗工作页')),
                      body: DiagnosisPage(api: api, protectRoute: true),
                    ),
                  ),
                ),
                child: const Text('从工作台进入'),
              ),
            ),
          ),
        ),
      );
      await _tap(tester, '从工作台进入');
      await tester.enterText(_field('患者姓名 *'), '保存中的患者');
      await _tap(tester, '保存草稿', settle: false);
      await tester.pageBack();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(DiagnosisPage), findsOneWidget);
      expect(find.text('正在保存或加载资料，请稍候返回。'), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);

      api.draftSave!.complete();
      await tester.pumpAndSettle();
      await tester.enterText(_field('患者姓名 *'), '尚未保存的新姓名');
      await tester.pump();
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('当前资料尚未保存'), findsOneWidget);
      await _tap(tester, '返回保存');
      expect(find.byType(DiagnosisPage), findsOneWidget);
      expect(_fieldText(tester, '患者姓名 *'), '尚未保存的新姓名');
      expect(api.patched, isEmpty);

      await tester.pageBack();
      await tester.pumpAndSettle();
      await _tap(tester, '放弃修改并继续');
      expect(find.byType(DiagnosisPage), findsNothing);
      expect(find.text('从工作台进入'), findsOneWidget);
      expect(api.posted, hasLength(1));
      expect(api.posted.single['patient_name'], '保存中的患者');
      expect(api.patched, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('partial patient form saves without required-field validation', (
    tester,
  ) async {
    final api = DraftApi();
    await _open(tester, api);
    await tester.enterText(_field('患者姓名 *'), '尚未填写完成');
    await _tap(tester, '保存草稿');

    expect(api.posted, hasLength(1));
    expect(api.posted.single['patient_name'], '尚未填写完成');
    expect(api.posted.single['age_text'], '');
    expect(api.posted.single['symptoms'], '');
    expect(api.posted.single['step'], 0);
    expect(api.posted.single['case_id'], isNull);
    expect(api.posted.single['image_ids'], isEmpty);
    expect(find.text('请输入 0–120 的整数'), findsNothing);
    expect(find.text('请至少填写 2 个字描述症状'), findsNothing);
    expect(find.textContaining('已保存 · 版本 1'), findsOneWidget);
    expect(_fieldText(tester, '患者姓名 *'), '尚未填写完成');
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'restored analyzed draft keeps attachments and trusted progress',
    (tester) async {
      final api = DraftApi();
      api.records['d1'] = _draft(step: 3, imageIds: ['i1'], analyzed: true);
      await _open(tester, api, draftId: 'd1');

      expect(find.text('补充问诊与结果整理'), findsOneWidget);
      expect(find.text('患者补充：无其他情况'), findsOneWidget);
      expect(find.textContaining('1 张图像及分析结果'), findsOneWidget);
      expect(api.imageRequests, ['i1']);
      await _tap(tester, '保存草稿');
      expect(api.patched.single['path'], '/drafts/d1');
      expect(api.patched.single['version'], 5);
      expect(api.patched.single['step'], 3);
      expect(api.patched.single['case_id'], 'c1');
      expect(api.patched.single['image_ids'], ['i1']);

      await _tap(tester, '上一步');
      expect(find.text('可信关联病例中的演示分析'), findsOneWidget);
      await _tap(tester, '上一步');
      expect(find.text('上传眼部检查图像'), findsOneWidget);
      expect(find.byType(Image), findsOneWidget);
      expect(find.text('2 × 2'), findsOneWidget);
      await _tap(tester, '上一步');
      expect(_fieldText(tester, '患者姓名 *'), '已保存患者');
      expect(_fieldText(tester, '年龄 *'), '24');
      expect(_fieldText(tester, '主要症状 *'), '双眼干涩两天');
      expect(api.posted, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('draft without linked analysis cannot restore report progress', (
    tester,
  ) async {
    final api = DraftApi();
    api.records['d1'] = _draft(step: 3, imageIds: ['i1']);
    await _open(tester, api, draftId: 'd1');

    expect(find.text('上传眼部检查图像'), findsOneWidget);
    expect(find.text('生成报告'), findsNothing);
    expect(find.byType(Image), findsOneWidget);
    await _tap(tester, '保存草稿');
    expect(api.patched.single['step'], 1);
    expect(api.patched.single['case_id'], isNull);
    expect(tester.takeException(), isNull);
  });

  for (final failure in ['HTTP', 'image']) {
    testWidgets('$failure restore failure preserves existing form and images', (
      tester,
    ) async {
      final api = DraftApi();
      api.records['original'] = _draft(
        id: 'original',
        imageIds: ['original-image'],
      );
      api.records['candidate'] = {
        ..._draft(id: 'candidate', imageIds: ['new-image', 'broken-image']),
        'patient_name': '将恢复的患者',
      };
      api.listedIds = ['candidate'];
      if (failure == 'HTTP') {
        api.failingDetail = 'candidate';
      } else {
        api.failingImage = 'broken-image';
      }
      await _open(tester, api, draftId: 'original');
      await tester.enterText(_field('患者姓名 *'), '当前未保存姓名');
      await tester.enterText(_field('主要症状 *'), '当前未保存症状');
      await _tap(tester, '患者记录与草稿');
      await _tap(tester, '继续编辑');
      expect(find.text('当前资料尚未保存'), findsOneWidget);
      await _tap(tester, '放弃修改并继续');

      expect(find.textContaining('恢复失败，当前资料已保留'), findsOneWidget);
      expect(_fieldText(tester, '患者姓名 *'), '当前未保存姓名');
      expect(_fieldText(tester, '主要症状 *'), '当前未保存症状');
      expect(_fieldText(tester, '年龄 *'), '24');
      if (failure == 'image') {
        expect(api.imageRequests, [
          'original-image',
          'new-image',
          'broken-image',
        ]);
      }
      await _tap(tester, '保存草稿');
      expect(api.patched.single['path'], '/drafts/original');
      expect(api.patched.single['version'], 5);
      expect(api.patched.single['patient_name'], '当前未保存姓名');
      expect(api.patched.single['symptoms'], '当前未保存症状');
      expect(api.patched.single['image_ids'], ['original-image']);
      expect(api.posted, isEmpty);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('409 keeps local edits and can save a separate new draft', (
    tester,
  ) async {
    final api = DraftApi()..conflict = true;
    api.records['d1'] = _draft(imageIds: ['i1']);
    await _open(tester, api, draftId: 'd1');
    await tester.enterText(_field('患者姓名 *'), '本地修改的姓名');
    await tester.enterText(_field('主要症状 *'), '本地修改的主诉');
    await _tap(tester, '保存草稿', settle: false);

    expect(find.widgetWithText(AlertDialog, '草稿已有新版本'), findsOneWidget);
    await _tap(tester, '保留当前输入');
    expect(_fieldText(tester, '患者姓名 *'), '本地修改的姓名');
    expect(_fieldText(tester, '主要症状 *'), '本地修改的主诉');
    expect(api.posted, isEmpty);
    expect(find.textContaining('有未保存修改 · 版本 5'), findsOneWidget);

    await _tap(tester, '保存草稿', settle: false);
    await _tap(tester, '另存为新草稿');
    expect(api.patched, hasLength(2));
    expect(api.patched.every((request) => request['version'] == 5), isTrue);
    expect(api.posted, hasLength(1));
    expect(api.posted.single['patient_name'], '本地修改的姓名');
    expect(api.posted.single['symptoms'], '本地修改的主诉');
    expect(api.posted.single['image_ids'], ['i1']);
    expect(api.posted.single.containsKey('version'), isFalse);
    expect(api.records['d1']!['patient_name'], '已保存患者');
    expect(api.detailReads['d1'], 1);
    expect(find.textContaining('已保存 · 版本 1'), findsOneWidget);
    expect(_fieldText(tester, '患者姓名 *'), '本地修改的姓名');
    expect(tester.takeException(), isNull);
  });
}
