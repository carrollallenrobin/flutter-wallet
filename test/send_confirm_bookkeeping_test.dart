import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wallet/domain/account_balance.dart';
import 'package:wallet/domain/transaction_record.dart';
import 'package:wallet/features/wallet/send/confirm/view.dart';
import 'package:wallet/providers/core/prefs_provider.dart';
import 'package:wallet/providers/core/service_provider.dart';
import 'package:wallet/providers/modules/asset/balance_provider.dart';
import 'package:wallet/providers/modules/transaction/evm_fee_provider.dart';
import 'package:wallet/providers/modules/transaction/recent_address_provider.dart';
import 'package:wallet/providers/modules/transaction/transaction_history_provider.dart';
import 'package:wallet/providers/modules/wallet/wallet_provider.dart';
import 'package:wallet_core/chains.dart';
import 'package:wallet_core/wallet_core.dart';

// 确认页在「广播已发出」之后的记账。
//
// 广播不可撤销，所以它之后的记账不能依赖页面还活着：用户在等待的那几秒里离开，
// 交易照样上链，历史里却没有这笔——这是本文件要守住的那个缺口。

const _chain = SupportedChains.ethereumSepolia;
const _senderAddress = '0x1111111111111111111111111111111111111111';
const _recipientAddress = '0x2222222222222222222222222222222222222222';
const _broadcastHash = '0xbroadcast';

/// 广播何时返回由测试说了算：好卡在「已提交、节点还没回」那一段去做别的事。
class _PendingBroadcastWalletService extends WalletService {
  _PendingBroadcastWalletService()
    : super(
        transferServices: const {},
        catalog: TokenCatalog.merge(chains: SupportedChains.all, remote: const []),
      );

  int sendCalls = 0;
  final broadcast = Completer<TransferResult>();

  @override
  Future<TransferResult> sendTransaction(SendTransactionRequest request, Wallet wallet) {
    sendCalls++;
    return broadcast.future;
  }

  void completeBroadcast() => broadcast.complete((hash: _broadcastHash, sentAmount: '0.5', status: TransactionStatus.pending, validUntilBlock: 4242));
}

/// 确认页挂在一个可以被整个摘掉的宿主下面。
///
/// 摘掉走的是「父级不再构建它」而不是 pop：提交期间页面自己会用 PopScope 挡返回，
/// 而这里要模拟的恰恰是 PopScope 挡不住的那类卸载（路由重定向、上层重建）。
class _Host extends StatelessWidget {
  const _Host({required this.isPageShown});

  final ValueNotifier<bool> isPageShown;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: ValueListenableBuilder<bool>(
        valueListenable: isPageShown,
        builder: (context, shown, _) => shown
            ? const SendConfirmPage(
                asset: ListedAsset(chain: _chain),
                toAddress: _recipientAddress,
                amount: '0.5',
              )
            : const SizedBox.shrink(),
      ),
    );
  }
}

/// 记不进历史的 notifier：用来验证「广播成功之后的善后失败」不会被说成「发送失败」。
class _UnwritableHistoryNotifier extends TransactionHistoryNotifier {
  @override
  void record(TransactionRecord record) => throw StateError('历史写不进去');
}

/// 跑 [body]，收集期间经 [FlutterError.reportError] 上报的错误。
///
/// 善后步骤失败时页面会上报而不是抛出；测试绑定默认把任何上报都当成用例失败，
/// 所以这里临时接管。必须在用例结束前还原——绑定会检查 onError 有没有被人换掉。
Future<List<FlutterErrorDetails>> _collectReportedErrors(Future<void> Function() body) async {
  final reported = <FlutterErrorDetails>[];
  final original = FlutterError.onError;
  FlutterError.onError = reported.add;
  try {
    await body();
  } finally {
    FlutterError.onError = original;
  }
  return reported;
}

Future<ProviderContainer> _pumpConfirmPage(WidgetTester tester, _PendingBroadcastWalletService service, ValueNotifier<bool> isPageShown, {bool isHistoryWritable = true}) async {
  SharedPreferences.setMockInitialValues({});
  const wallet = Wallet(id: 'wallet-1', name: '测试钱包', addresses: {'ethereum-sepolia': _senderAddress});

  final container = ProviderContainer(
    overrides: [
      sharedPrefsProvider.overrideWithValue(await SharedPreferences.getInstance()),
      walletServiceProvider.overrideWithValue(service),
      activeWalletProvider.overrideWithValue(wallet),
      // 估费与余额都会打网络、还带轮询定时器，与本文件要测的记账无关，直接给定值。
      evmFeeProvider.overrideWith((ref, key) => (quotes: null, stale: false)),
      balanceProvider.overrideWith((ref, key) async => const AccountBalance(address: _senderAddress, amount: '1', symbol: 'ETH')),
      if (!isHistoryWritable) transactionHistoryProvider.overrideWith(_UnwritableHistoryNotifier.new),
    ],
  );
  addTearDown(container.dispose);

  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: _Host(isPageShown: isPageShown),
    ),
  );
  await tester.pump();
  return container;
}

void main() {
  testWidgets('广播等待期间页面被卸载：交易照样记入历史与最近地址', (tester) async {
    final service = _PendingBroadcastWalletService();
    final isPageShown = ValueNotifier(true);
    final container = await _pumpConfirmPage(tester, service, isPageShown);

    // 页面标题也叫「确认发送」，按文字找会撞上，所以按按钮类型找。
    await tester.tap(find.byType(FilledButton));
    await tester.pump();
    expect(service.sendCalls, 1);

    // 节点还没回，页面先没了。
    isPageShown.value = false;
    await tester.pump();
    expect(find.byType(SendConfirmPage), findsNothing);

    service.completeBroadcast();
    await tester.pump();

    final record = container.read(transactionHistoryProvider).single;
    expect(record.transactionHash, _broadcastHash);
    expect(record.walletId, 'wallet-1');
    expect(record.fromAddress, _senderAddress);
    expect(record.toAddress, _recipientAddress);
    expect(record.amount, '0.5');
    // 失效高度只有广播那一刻知道，丢了这条记录日后就判不出过期。
    expect(record.validUntilBlock, 4242);

    expect(container.read(recentAddressesOfChainProvider(_chain.id)), [_recipientAddress]);
    expect(tester.takeException(), isNull, reason: '卸载后不能再碰页面自己的 ref');
  });

  testWidgets('提交期间挡住返回手势，且重复触发不会再发一笔', (tester) async {
    final service = _PendingBroadcastWalletService();
    await _pumpConfirmPage(tester, service, ValueNotifier(true));

    PopScope<Object?> popScope() => tester.widget(find.byWidgetPredicate((widget) => widget is PopScope));
    FilledButton sendButton() => tester.widget(find.byType(FilledButton));

    expect(popScope().canPop, isTrue, reason: '没在提交时照常可返回');

    // 取下回调连调两次，模拟按钮重建成禁用态之前的同一帧内两次触发——
    // 走 tester.tap 的话两次之间会插进一帧，挡住第二次的就成了禁用态而不是首行守卫。
    final onPressed = sendButton().onPressed!;
    onPressed();
    onPressed();
    await tester.pump();

    expect(service.sendCalls, 1);
    expect(popScope().canPop, isFalse, reason: 'iOS 侧滑 / Android 返回键不经过左上角那个已禁用的按钮');
    expect(sendButton().onPressed, isNull);
  });

  testWidgets('广播失败后复位：可以返回，也可以重试', (tester) async {
    final service = _PendingBroadcastWalletService();
    final container = await _pumpConfirmPage(tester, service, ValueNotifier(true));

    // 页面标题也叫「确认发送」，按文字找会撞上，所以按按钮类型找。
    await tester.tap(find.byType(FilledButton));
    await tester.pump();

    service.broadcast.completeError(Exception('余额不足'));
    await tester.pump();

    final PopScope<Object?> popScope = tester.widget(find.byWidgetPredicate((widget) => widget is PopScope));
    expect(popScope.canPop, isTrue);
    expect(tester.widget<FilledButton>(find.byType(FilledButton)).onPressed, isNotNull);
    expect(container.read(transactionHistoryProvider), isEmpty, reason: '没发出去的交易不该进历史');

    // 失败提示是个带定时器的浮层，等它自己收掉，免得定时器挂到测试结束。
    await tester.pumpAndSettle(const Duration(seconds: 3));
  });

  // 以下两条守的是同一件事：**广播已经成功之后**，无论善后哪一步出岔子，
  // 都不能弹「发送失败」、也不能把发送键放开——那会诱导用户再转一笔。
  group('广播成功之后的善后失败', () {
    FilledButton sendButton(WidgetTester tester) => tester.widget(find.byType(FilledButton));

    testWidgets('结果页没打开：告知已发出，发送键锁死，但允许返回', (tester) async {
      final service = _PendingBroadcastWalletService();
      final container = await _pumpConfirmPage(tester, service, ValueNotifier(true));

      // 本文件的宿主没有装 GoRouter，跳转结果页必然抛——正好是要测的那种失败。
      final reported = await _collectReportedErrors(() async {
        await tester.tap(find.byType(FilledButton));
        await tester.pump();
        service.completeBroadcast();
        await tester.pump();
      });

      expect(find.textContaining('发送失败'), findsNothing);
      expect(find.text('交易已发出，可在交易记录中查看'), findsOneWidget);

      expect(sendButton(tester).onPressed, isNull, reason: '钱已经出去了，这一页不许再发一次');
      expect(find.text('已发送'), findsOneWidget);
      final PopScope<Object?> popScope = tester.widget(find.byWidgetPredicate((widget) => widget is PopScope));
      expect(popScope.canPop, isTrue, reason: '提交已结束，不该把人困在这一页');

      expect(container.read(transactionHistoryProvider).single.transactionHash, _broadcastHash);
      expect(reported.single.context.toString(), contains('跳转结果页'), reason: '不抛给用户，但要上报得出是哪一步');

      await tester.pumpAndSettle(const Duration(seconds: 3));
    });

    testWidgets('历史记不进去：不说成发送失败，也不连累别的善后步骤', (tester) async {
      final service = _PendingBroadcastWalletService();
      final container = await _pumpConfirmPage(tester, service, ValueNotifier(true), isHistoryWritable: false);

      final reported = await _collectReportedErrors(() async {
        await tester.tap(find.byType(FilledButton));
        await tester.pump();
        service.completeBroadcast();
        await tester.pump();
      });

      expect(find.textContaining('发送失败'), findsNothing);
      expect(sendButton(tester).onPressed, isNull);
      expect(service.sendCalls, 1);

      // 各步互不牵连：历史那一步抛了，排在它前后的步骤照做。
      expect(container.read(recentAddressesOfChainProvider(_chain.id)), [_recipientAddress]);
      expect(reported.map((details) => details.context.toString()), contains(contains('记入交易历史')));

      await tester.pumpAndSettle(const Duration(seconds: 3));
    });
  });
}
