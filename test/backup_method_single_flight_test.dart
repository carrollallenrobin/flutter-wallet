import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wallet/features/wallet/wallet_management/pages/backup_method/view.dart';
import 'package:wallet/features/wallet/wallet_management/pages/cloud_backup/view.dart';
import 'package:wallet/providers/core/prefs_provider.dart';
import 'package:wallet_core/wallet_core.dart';

// 选择备份方式：「手动备份」先弹需知弹窗（await）再 push，「云备份」直接 push。
// 两张卡片是同一个动作的两个选项，必须共用一把锁——各一把锁挡不住「点完这张点那张」。

const _wallet = Wallet(id: 'wallet-1', name: '测试钱包');

Future<void> _pumpBackupMethodPage(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [sharedPrefsProvider.overrideWithValue(preferences)],
      child: MaterialApp(
        home: Scaffold(
          body: Navigator(
            onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => const BackupMethodPage(wallet: _wallet)),
          ),
        ),
      ),
    ),
  );
}

/// 页面上两张方式卡片的点击回调：[0] 手动备份，[1] 云备份。
///
/// 限定在 [BackupMethodPage] 之内找：需知弹窗里的须知条目也是 Card + InkWell，
/// 但它在另一条路由上，不是本页的后代。
List<VoidCallback?> _methodCardTaps(WidgetTester tester) => tester
    .widgetList<InkWell>(
      find.descendant(
        of: find.byType(BackupMethodPage),
        matching: find.descendant(of: find.byType(Card), matching: find.byType(InkWell)),
      ),
    )
    .map((inkWell) => inkWell.onTap)
    .toList();

void main() {
  // 都是取下回调在同一帧内连调，而不是 tester.tap 两次：后者两次之间会插进一帧重建，
  // 挡住第二次的就成了禁用态而不是 gate。

  testWidgets('先点手动备份、紧接着点云备份：只出需知弹窗，云备份页不会压进来', (tester) async {
    await _pumpBackupMethodPage(tester);

    final taps = _methodCardTaps(tester);
    expect(taps, hasLength(2));
    taps[0]!();
    taps[1]!();
    await tester.pumpAndSettle();

    expect(find.text('备份需知'), findsOneWidget);
    expect(find.byType(CloudBackupPage), findsNothing);
  });

  testWidgets('先点云备份、紧接着点手动备份：只进云备份页，不会再叠一层需知弹窗', (tester) async {
    await _pumpBackupMethodPage(tester);

    final taps = _methodCardTaps(tester);
    taps[1]!();
    taps[0]!();
    await tester.pumpAndSettle();

    expect(find.byType(CloudBackupPage), findsOneWidget);
    expect(find.text('备份需知'), findsNothing);
  });

  testWidgets('需知弹窗开着的时候，两张卡片一起禁用', (tester) async {
    await _pumpBackupMethodPage(tester);

    _methodCardTaps(tester).first!();
    await tester.pumpAndSettle();

    expect(_methodCardTaps(tester), everyElement(isNull), reason: '没被点的那张也得锁住');
  });

  testWidgets('取消需知弹窗后复位：两张卡片都能再点', (tester) async {
    await _pumpBackupMethodPage(tester);

    _methodCardTaps(tester).first!();
    await tester.pumpAndSettle();

    // 点弹窗外的遮罩把它关掉，等同于用户取消。
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();

    expect(find.text('备份需知'), findsNothing);
    expect(_methodCardTaps(tester), everyElement(isNotNull), reason: '取消后不复位，入口就永久卡死了');
  });
}
