import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:qingyan_app/core/api.dart';
import 'package:qingyan_app/main.dart';

class LoginTestApi extends Api {
  String? submitted;
  @override
  Future<void> initialize() async {
    health = {'status': 'ok', 'mode': 'demo'};
  }

  @override
  Future<void> login(String username, String password) async {
    submitted = '$username|$password';
  }
}

void main() {
  testWidgets('Empty credentials are rejected before request', (tester) async {
    final api = LoginTestApi();
    await api.initialize();
    await tester.pumpWidget(QingyanApp(api: api));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('进入清眼'));
    await tester.tap(find.text('进入清眼'));
    await tester.pumpAndSettle();
    expect(find.text('用户名至少 3 个字符'), findsOneWidget);
    expect(find.text('密码至少 8 个字符'), findsOneWidget);
    expect(api.submitted, isNull);
  });
  testWidgets('Demo shortcut fills fields and submits entered credentials', (
    tester,
  ) async {
    final api = LoginTestApi();
    await api.initialize();
    await tester.pumpWidget(QingyanApp(api: api));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('填入演示账户 →'));
    await tester.tap(find.text('填入演示账户 →'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('进入清眼'));
    await tester.tap(find.text('进入清眼'));
    await tester.pumpAndSettle();
    expect(api.submitted, 'student|Demo@2026');
    expect(tester.takeException(), isNull);
  });
  testWidgets('Narrow mobile login does not overflow', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final api = LoginTestApi();
    await api.initialize();
    await tester.pumpWidget(QingyanApp(api: api));
    await tester.pumpAndSettle();
    expect(find.text('欢迎来到清眼'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  test(
    'Reject malformed server addresses and preserve existing session',
    () async {
      SharedPreferences.setMockInitialValues({});
      final api = Api();
      await api.initialize();
      api.token = 'existing';
      await expectLater(
        api.configure('file:///tmp'),
        throwsA(isA<ApiException>()),
      );
      expect(api.token, 'existing');
    },
    timeout: const Timeout(Duration(seconds: 30)),
  );
}
