import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:qingyan_app/core/api.dart';
import 'package:qingyan_app/features/model_settings_page.dart';

class SettingsApi extends Api {
  Map<String, dynamic>? saved, tested;
  bool unavailable = false;
  @override
  Future<dynamic> get(String path) async {
    if (unavailable) throw ApiException('读取失败');
    return {'source': 'demo', 'base_url': '', 'model': '', 'has_api_key': true};
  }

  @override
  Future<dynamic> patch(String path, Map<String, dynamic> data) async {
    saved = data;
    return {...data, 'has_api_key': true};
  }

  @override
  Future<dynamic> post(String path, [Map<String, dynamic>? data]) async {
    tested = data;
    throw ApiException('连接测试失败，请检查服务地址');
  }

  @override
  Future<void> refreshHealth() async {}
}

void main() {
  testWidgets('mobile model settings preserve secret and save inactive draft', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = SettingsApi();
    await tester.pumpWidget(MaterialApp(home: ModelSettingsPage(api: api)));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('model-url')),
      'http://localhost:8000/v1',
    );
    await tester.enterText(
      find.byKey(const ValueKey('model-name')),
      'my-model',
    );
    await tester.ensureVisible(find.text('保存配置'));
    await tester.tap(find.text('保存配置'));
    await tester.pumpAndSettle();
    expect(api.saved?['source'], 'demo');
    expect(api.saved?.containsKey('api_key'), false);
    expect(api.tested, isNull);
    await tester.ensureVisible(find.text('测试连接'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('测试连接'));
    await tester.pumpAndSettle();
    expect(api.tested?['model'], 'my-model');
    expect(find.text('连接测试失败，请检查服务地址'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed initial read cannot overwrite an existing config', (
    tester,
  ) async {
    final api = SettingsApi()..unavailable = true;
    await tester.pumpWidget(MaterialApp(home: ModelSettingsPage(api: api)));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '保存配置'))
          .onPressed,
      isNull,
    );
    api.unavailable = false;
    await tester.tap(find.text('重新读取已保存配置'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, '保存配置'))
          .onPressed,
      isNotNull,
    );
  });
}
