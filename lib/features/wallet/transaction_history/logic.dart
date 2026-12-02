import 'package:wallet_core/chains.dart';

import '../../../domain/transaction_record.dart';

// 交易历史纯逻辑：与状态/UI 无关，便于单测与复用。

/// 一条记录该显示成什么符号。
///
/// [TransactionRecord.symbol] 存的是**交易发生当时**的符号快照，原则上直接显示即可。
/// 但 Solana 是个例外：`getTransaction` 的余额条目只给 mint，给不出符号，所以
/// `SolanaTransactionHistoryService` 只能拿 mint 前四位兜底（显示成 `4zMM` 这种）。
/// 已经落盘的那些记录不会自己变好，于是渲染时再查一次目录把它们救回来。
///
/// 查不到就回退 [TransactionRecord.symbol]，快照语义因此没有丢：目录里没有的代币、
/// 被用户隐藏的代币，历史照样显示得出来——这正是当初要把符号冗余存一份的理由。
String displaySymbolOf(TransactionRecord record, TokenCatalog catalog) {
  final identifier = record.tokenIdentifier;
  if (identifier == null) return record.symbol; // 原生币的符号来自链配置，一定是对的
  return catalog.findToken(record.chainId, identifier)?.symbol ?? record.symbol;
}

/// 本地保留的交易记录上限。超出后丢弃最旧的——历史越久价值越低，
/// 而 SharedPreferences 存的是单个 JSON 字符串，不设上限迟早撑爆。
///
/// 这个数同时也是「能往回翻多深」：翻页拉回来的都是更旧的记录，上限卡在哪儿，
/// 用户就只能翻到哪儿——再往前翻，新拉的那页会在 merge 时立刻被截掉。
const int maximumTransactionHistoryCount = 500;

/// 按提交时刻倒序（最新在前）。时刻相同的按 identity 兜底，保证排序稳定。
List<TransactionRecord> sortByTimeDescending(Iterable<TransactionRecord> records) {
  final sorted = records.toList();
  sorted.sort((first, second) {
    final byTime = second.submittedAt.compareTo(first.submittedAt);
    return byTime != 0 ? byTime : second.identity.compareTo(first.identity);
  });
  return List.unmodifiable(sorted);
}

/// 把一批新记录并入已有列表：同 identity 的以 [incoming] 为准，最后倒序 + 截断。
///
/// 「以新为准」是给远程合并用的——链上查回来的状态一定比本地广播时记下的更权威。
/// 但 [submittedAt] 保留本地的：本机知道自己何时按下发送，远程只知道打包时刻。
///
/// **例外：原生币口径的记录不得改写一笔已知的代币转账。** 一笔 ERC-20 转账在
/// Etherscan 上有两副面孔，哈希相同：`tokentx` 里是「5 USDC 转给收款人」，`txlist`
/// 里是包着它的那次合约调用——「0 ETH 转给代币合约」。两者撞在同一个 identity 上，
/// 谁后到谁赢；而它们各翻各的页、`tokentx` 的索引还常常慢半拍，后到的完全可能是
/// `txlist` 那条。照单全收的话，历史里这笔转账就成了「0 ETH → 合约地址」。
///
/// 所以遇到「已有的是代币、新来的是原生币」时，「转的是什么、给谁、多少」保留已有的，
/// 只收下新记录里属于**整笔交易**的事实：状态、手续费、区块、上链时刻。状态尤其要收——
/// 失败的代币转账不产生 Transfer 事件，压根不会出现在 `tokentx` 里，`txlist` 是唯一
/// 能告诉我们「这笔失败了」的来源。
///
/// 这条规则与到达顺序无关：反过来「已有的是原生币、新来的是代币」走的是照常覆盖，
/// 结果同样是代币那一面留下。
List<TransactionRecord> mergeTransactions(Iterable<TransactionRecord> existing, Iterable<TransactionRecord> incoming, {int maximum = maximumTransactionHistoryCount}) {
  final merged = {for (final record in existing) record.identity: record};
  for (final fresh in incoming) {
    final local = merged[fresh.identity];
    if (local == null) {
      merged[fresh.identity] = fresh;
      continue;
    }

    // 已有的是代币转账、新来的却是原生币口径：新来的只是外层那次合约调用，
    // 它的金额 / 收款方 / 符号描述的不是这笔转账本身。
    final isNativeEnvelopeOfKnownTokenTransfer = !local.isNativeCoin && fresh.isNativeCoin;

    // 把 fresh 叠在 local 上，而不是逐字段手搓一个新记录——手搓过一次就漏了
    // validUntilBlock，往后每加一个字段都要再漏一次。copyWith 的「给了才换」正好
    // 是这里要的语义：远程给得出的字段以远程为准，远程给不出的（validUntilBlock
    // 只有本机广播时知道）保留本地的，而不是被 null 抹掉。
    // 同一语义顺带表达了上面那条例外：不想被覆盖的字段传 null 即可。
    merged[fresh.identity] = local.copyWith(
      transactionHash: fresh.transactionHash,
      walletId: fresh.walletId,
      chainId: fresh.chainId,
      tokenIdentifier: fresh.tokenIdentifier,
      symbol: isNativeEnvelopeOfKnownTokenTransfer ? null : fresh.symbol,
      fromAddress: isNativeEnvelopeOfKnownTokenTransfer ? null : fresh.fromAddress,
      toAddress: isNativeEnvelopeOfKnownTokenTransfer ? null : fresh.toAddress,
      amount: isNativeEnvelopeOfKnownTokenTransfer ? null : fresh.amount,
      direction: isNativeEnvelopeOfKnownTokenTransfer ? null : fresh.direction,
      validUntilBlock: fresh.validUntilBlock,
      feeAmount: fresh.feeAmount,
      blockNumber: fresh.blockNumber,
      confirmedAt: fresh.confirmedAt,
      status: fresh.status,
    );
  }
  return List.unmodifiable(sortByTimeDescending(merged.values).take(maximum));
}

/// 按钱包 / 链 / 收发方向筛选。条件为 null 表示该维度不限。
List<TransactionRecord> filterTransactions(Iterable<TransactionRecord> records, {String? walletId, String? chainId, TransactionDirection? direction}) {
  return List.unmodifiable(
    records.where((record) {
      if (walletId != null && record.walletId != walletId) return false;
      if (chainId != null && record.chainId != chainId) return false;
      if (direction != null && record.direction != direction) return false;
      return true;
    }),
  );
}

/// 按「本地日历日」分组，日期倒序、组内也倒序。列表用它渲染日期分隔标题。
///
/// 键取当天零点：同一天的不同时刻必须落进同一组，直接拿 [DateTime] 当键会因为
/// 时分秒不同而每条一组。
Map<DateTime, List<TransactionRecord>> groupByDay(Iterable<TransactionRecord> records) {
  final grouped = <DateTime, List<TransactionRecord>>{};
  for (final record in sortByTimeDescending(records)) {
    final submitted = record.submittedAt.toLocal();
    final day = DateTime(submitted.year, submitted.month, submitted.day);
    grouped.putIfAbsent(day, () => []).add(record);
  }
  return Map.unmodifiable(grouped);
}

/// 地址缩略展示：`0x1234…abcd`。太短的地址原样返回，缩了反而看不出是什么。
String shortenAddress(String address, {int headLength = 6, int tailLength = 4}) {
  final trimmed = address.trim();
  if (trimmed.length <= headLength + tailLength + 1) return trimmed;
  return '${trimmed.substring(0, headLength)}…${trimmed.substring(trimmed.length - tailLength)}';
}

/// 待回填状态的记录：只有 pending 需要再查链，且一次最多查 [maximum] 条，
/// 避免历史很长时下拉刷新打出几百个 RPC 请求。
List<TransactionRecord> pendingRecordsToRefresh(Iterable<TransactionRecord> records, {int maximum = 20}) {
  return List.unmodifiable(sortByTimeDescending(records).where((record) => record.status == TransactionStatus.pending).take(maximum));
}
