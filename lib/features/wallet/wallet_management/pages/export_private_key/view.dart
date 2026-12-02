import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:wallet_core/chains.dart';

import '../../../../../core/interaction/single_flight_gate.dart';
import '../../../../../core/responsive/screen_adapter.dart';

import 'package:wallet_core/wallet_core.dart';

import '../../widgets/panel/view.dart';
import '../../../../../core/navigation/panel_routes.dart';
import '../../../security_password/require_security_password.dart';
import '../private_key_view/view.dart';

/// 导出私钥：列出钱包支持的所有链，每条链一张卡片，点击进入对应链的导出流程。
class ExportPrivateKeyPage extends ConsumerStatefulWidget {
  const ExportPrivateKeyPage({super.key, required this.wallet});

  final Wallet wallet;

  @override
  ConsumerState<ExportPrivateKeyPage> createState() => _ExportPrivateKeyPageState();
}

class _ExportPrivateKeyPageState extends ConsumerState<ExportPrivateKeyPage> {
  /// 整页所有链卡片共用的一把锁。
  ///
  /// 刻意不是每张卡片各包一个 `SingleFlightButton`：那样每张卡片各有一把锁，
  /// 挡得住「同一张连点两下」，挡不住「点完 Ethereum 紧接着点 Polygon」——两次点击
  /// 落在不同的锁上，照样叠出两个安全码页。这些卡片通向的是同一道安全码闸门，
  /// 所以是同一个动作，该共用一把锁（与「按钮和回车共用同一个 gate」同理）。
  final _selectChainGate = SingleFlightGate();

  /// 重复进入会叠两个安全码页：验完上面那个，明文页会压在下面那个安全码页之上，
  /// 返回时落到一个不该还在的页面上。所以必须走 gate。
  void _selectChain(Chain chain) => _selectChainGate.run(() => _openPrivateKeyView(chain), onStateChanged: _rebuildIfMounted);

  /// 导出某条链私钥：安全码通过后才进入明文页。
  ///
  /// 锁一直持有到安全码页返回——那段时间本页被安全码页盖着，卡片本来也点不到；
  /// 真正要挡的是 push 之前查「是否已设置安全码」的那一小段 await。
  Future<void> _openPrivateKeyView(Chain chain) async {
    if (!await confirmSecurityPassword(context: context, ref: ref)) return;
    if (!mounted) return;
    Navigator.of(context).push(panelSlideRoute(PrivateKeyViewPage(wallet: widget.wallet, chain: chain)));
  }

  void _rebuildIfMounted() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final wallet = widget.wallet;
    return PanelPage(
      title: '导出私钥',
      showBack: true,
      child: ListView(
        padding: EdgeInsets.all(16.s),
        children: [for (final chain in wallet.chainsWithAddress) _ChainCard(chain: chain, address: wallet.addressFor(chain), onTap: _selectChainGate.isRunning ? null : () => _selectChain(chain))],
      ),
    );
  }
}

/// 单条链卡片：左侧图标 + 链名（主标题）/ 地址（副标题）+ 右侧箭头。
class _ChainCard extends StatelessWidget {
  const _ChainCard({required this.chain, required this.address, required this.onTap});

  final Chain chain;
  final String? address;

  /// 可空：安全码流程进行中由页面递 null 进来，原样交给 [InkWell] 变成禁用态。
  /// 不要写成 `onTap ?? () {}`——那会把禁用态吃掉。
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      margin: EdgeInsets.only(bottom: 12.s),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12.s),
        child: Padding(
          padding: EdgeInsets.all(16.s),
          child: Row(
            children: [
              _ChainIcon(chain: chain),
              SizedBox(width: 12.s),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(chain.name, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                    SizedBox(height: 2.s),
                    Text(
                      address ?? '（未派生地址）',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              SizedBox(width: 8.s),
              Icon(Icons.chevron_right, size: 20.s, color: theme.colorScheme.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }
}

/// 链图标：以链币种符号首字母生成的圆形占位图标。
class _ChainIcon extends StatelessWidget {
  const _ChainIcon({required this.chain});

  final Chain chain;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: 40.s,
      height: 40.s,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: theme.colorScheme.primaryContainer, shape: BoxShape.circle),
      child: Text(
        chain.symbol.characters.first,
        style: theme.textTheme.titleMedium?.copyWith(color: theme.colorScheme.onPrimaryContainer, fontWeight: FontWeight.bold),
      ),
    );
  }
}
