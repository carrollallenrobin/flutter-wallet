import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wallet_core/wallet_core.dart';
import 'package:wallet/features/wallet/security_password/set_security_password_page.dart';
import 'package:wallet/features/wallet/security_password/verify_security_password_page.dart';
import 'package:wallet/providers/core/service_provider.dart';

/// 计数版安全码服务：只关心「被调了几次」，不跑真正的 PBKDF2（200000 次迭代，
/// 在测试里纯属浪费）。完成时机由测试控制，好卡在「提交中」那一瞬间再点一次。
class _CountingSecurityPasswordService implements SecurityPasswordService {
  int setPasswordCalls = 0;
  int verifyCalls = 0;
  Completer<void>? pendingSet;
  Completer<bool>? pendingVerify;

  @override
  Future<bool> hasPassword() async => false;

  @override
  Future<void> setPassword(String password) {
    setPasswordCalls++;
    return (pendingSet = Completer<void>()).future;
  }

  @override
  Future<bool> verify(String password) {
    verifyCalls++;
    return (pendingVerify = Completer<bool>()).future;
  }
}

/// 两层包装都是必需的：页面成功后会 `showSnackBar`（要 Scaffold 祖先）
/// 并 `pop(true)`（要栈上还有一层可回，否则弹的是根路由）。
Widget _host(Widget page, _CountingSecurityPasswordService service) {
  return ProviderScope(
    overrides: [securityPasswordServiceProvider.overrideWithValue(service)],
    child: MaterialApp(
      home: Scaffold(
        body: Navigator(onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => page)),
      ),
    ),
  );
}

/// 直接取 widget 上的 onSubmitted 连调两次，模拟同一帧内的两次回车。
/// 不用 `testTextInput.receiveAction`，因为那样两次之间会插进一帧重建，
/// 挡住重复的就变成了「onSubmitted 被置 null」而不是 gate——那样测不到真正的守卫。
void _submitTwiceInSameFrame(WidgetTester tester) {
  final field = tester.widgetList<TextField>(find.byType(TextField)).last;
  field.onSubmitted!('');
  field.onSubmitted!('');
}

void main() {
  testWidgets('设置安全码：同一帧内两次回车只写一次', (tester) async {
    final service = _CountingSecurityPasswordService();
    await tester.pumpWidget(_host(const SetSecurityPasswordPage(), service));

    await tester.enterText(find.byType(TextField).first, '123456');
    await tester.enterText(find.byType(TextField).last, '123456');
    await tester.pump();

    _submitTwiceInSameFrame(tester);
    await tester.pump();

    expect(service.setPasswordCalls, 1, reason: 'onSubmitted 绕过了按钮禁用，只有 gate 能挡住它');
  });

  testWidgets('设置安全码：提交中按钮与回车都不可用', (tester) async {
    final service = _CountingSecurityPasswordService();
    await tester.pumpWidget(_host(const SetSecurityPasswordPage(), service));

    await tester.enterText(find.byType(TextField).first, '123456');
    await tester.enterText(find.byType(TextField).last, '123456');
    await tester.tap(find.text('确认'));
    await tester.pump();

    expect(tester.widget<FilledButton>(find.byType(FilledButton)).enabled, isFalse);
    expect(tester.widgetList<TextField>(find.byType(TextField)).last.onSubmitted, isNull);

    service.pendingSet!.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('设置安全码：校验不通过时 gate 复位，改对后仍能提交', (tester) async {
    final service = _CountingSecurityPasswordService();
    await tester.pumpWidget(_host(const SetSecurityPasswordPage(), service));

    // 两次输入不一致：走的是 action 内部的 early return，gate 也必须放开。
    await tester.enterText(find.byType(TextField).first, '123456');
    await tester.enterText(find.byType(TextField).last, '654321');
    await tester.tap(find.text('确认'));
    await tester.pump();

    expect(service.setPasswordCalls, 0);
    expect(find.text('两次输入不一致'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).enabled, isTrue, reason: '校验失败不该把按钮永久锁死');

    await tester.enterText(find.byType(TextField).last, '123456');
    await tester.tap(find.text('确认'));
    await tester.pump();

    expect(service.setPasswordCalls, 1);
    service.pendingSet!.complete();
    await tester.pumpAndSettle();
  });

  testWidgets('校验安全码：同一帧内两次回车只校验一次', (tester) async {
    final service = _CountingSecurityPasswordService();
    await tester.pumpWidget(_host(const VerifySecurityPasswordPage(), service));

    await tester.enterText(find.byType(TextField).first, '123456');
    await tester.pump();

    _submitTwiceInSameFrame(tester);
    await tester.pump();

    // 重复通过会 pop(true) 两层，把调用这道闸门的页面一起弹掉。
    expect(service.verifyCalls, 1);
  });

  testWidgets('校验安全码：输错后 gate 复位，可以重试', (tester) async {
    final service = _CountingSecurityPasswordService();
    await tester.pumpWidget(_host(const VerifySecurityPasswordPage(), service));

    await tester.enterText(find.byType(TextField).first, '000000');
    await tester.tap(find.text('确认'));
    await tester.pump();

    service.pendingVerify!.complete(false);
    await tester.pumpAndSettle();

    expect(find.text('安全码错误'), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).enabled, isTrue);

    await tester.tap(find.text('确认'));
    await tester.pump();

    expect(service.verifyCalls, 2);
    service.pendingVerify!.complete(true);
    await tester.pumpAndSettle();
  });
}
