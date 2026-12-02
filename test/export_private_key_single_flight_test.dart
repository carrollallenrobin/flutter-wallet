import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wallet/features/wallet/security_password/set_security_password_page.dart';
import 'package:wallet/features/wallet/wallet_management/pages/export_private_key/view.dart';
import 'package:wallet/providers/core/service_provider.dart';
import 'package:wallet_core/wallet_core.dart';

// 导出私钥选链：点卡片 → 查「是否已设置安全码」（await）→ push 安全码页。
// 那段 await 里卡片仍然可点，重复进入会叠出两个安全码页。

/// 只关心「安全码闸门被敲了几次」。`hasPassword` 何时返回由测试控制，
/// 好卡在 push 之前那一小段 await 里再点一次。
class _CountingSecurityPasswordService implements SecurityPasswordService {
  int hasPasswordCalls = 0;
  final hasPasswordAnswer = Completer<bool>();

  @override
  Future<bool> hasPassword() {
    hasPasswordCalls++;
    return hasPasswordAnswer.future;
  }

  @override
  Future<void> setPassword(String password) async {}

  @override
  Future<bool> verify(String password) async => true;
}

const _wallet = Wallet(id: 'wallet-1', name: '测试钱包', addresses: {'ethereum-sepolia': '0x1111111111111111111111111111111111111111', 'polygon-amoy': '0x1111111111111111111111111111111111111111'});

Future<void> _pumpExportPage(WidgetTester tester, _CountingSecurityPasswordService service) {
  return tester.pumpWidget(
    ProviderScope(
      overrides: [securityPasswordServiceProvider.overrideWithValue(service)],
      child: MaterialApp(
        home: Scaffold(
          body: Navigator(
            onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => const ExportPrivateKeyPage(wallet: _wallet)),
          ),
        ),
      ),
    ),
  );
}

/// 各链卡片上的点击回调，按列表顺序。
List<VoidCallback?> _chainCardTaps(WidgetTester tester) => tester.widgetList<InkWell>(find.descendant(of: find.byType(Card), matching: find.byType(InkWell))).map((inkWell) => inkWell.onTap).toList();

void main() {
  testWidgets('同一帧内点了两条不同的链：安全码闸门只进一次', (tester) async {
    final service = _CountingSecurityPasswordService();
    await _pumpExportPage(tester, service);

    final taps = _chainCardTaps(tester);
    expect(taps, hasLength(2));

    // 直接取回调连调，而不是 tester.tap 两次：后者两次之间会插进一帧重建，
    // 挡住第二次的就成了禁用态而不是 gate。点的是两张**不同**的卡片——
    // 每张卡片各一把锁的写法正是漏在这里。
    taps[0]!();
    taps[1]!();
    await tester.pump();

    expect(service.hasPasswordCalls, 1);
  });

  testWidgets('安全码流程进行中，所有链卡片一起禁用', (tester) async {
    final service = _CountingSecurityPasswordService();
    await _pumpExportPage(tester, service);

    _chainCardTaps(tester).first!();
    await tester.pump();

    expect(_chainCardTaps(tester), everyElement(isNull), reason: '没被点的那张也得锁住，它们通向同一道闸门');
  });

  testWidgets('只 push 一个安全码页', (tester) async {
    final service = _CountingSecurityPasswordService();
    await _pumpExportPage(tester, service);

    final taps = _chainCardTaps(tester);
    taps[0]!();
    taps[1]!();
    await tester.pump();

    service.hasPasswordAnswer.complete(false); // 未设置过 → 进设置页
    await tester.pumpAndSettle();

    expect(find.byType(SetSecurityPasswordPage), findsOneWidget);
  });
}
