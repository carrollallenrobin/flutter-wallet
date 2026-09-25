import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/responsive/screen_adapter.dart';
import '../../core/navigation/panel_routes.dart';
import '../../i18n/translations.g.dart';
import '../../providers/modules/market/currency_provider.dart';
import '../../providers/core/service_provider.dart';
import '../../router/routes.dart';
import '../../widgets/single_flight_button.dart';
import '../wallet/security_password/set_security_password_page.dart';

/// 设置面板：从屏幕顶部下滑进入的全屏毛玻璃覆盖层。
///
/// 由 [AppRoute.settings] 以透明覆盖路由推入，渲染在 [RootShell] 的悬浮导航栏之上，
/// 背景用 [BackdropFilter] 毛玻璃透出下方模糊内容。
class SettingsPanel extends StatelessWidget {
  const SettingsPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final t = context.t;
    return BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
      child: Material(
        // 透明 Material：为 ListTile 等提供 Material 祖先 + ink 效果，
        type: MaterialType.canvas,
        color: theme.colorScheme.surface.withValues(alpha: 0.1), // // 背景色仍用半透明 surface（比导航栏更不透明，保证设置项可读）。
        child: SafeArea(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 顶部栏：标题 + 关闭。
              Padding(
                padding: EdgeInsets.fromLTRB(8.s, 8.s, 8.s, 0),
                child: Row(
                  children: [
                    IconButton(icon: const Icon(Icons.close), onPressed: () => context.pop()),
                    SizedBox(width: 4.s),
                    Text(t.settings.title, style: theme.textTheme.titleLarge),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView(
                  children: [
                    _SettingsTile(icon: Icons.tune, title: t.settings.general),
                    // 主题 / 模式：打开选择页（模式：跟随系统/白天/黑夜；主题：亮色/暗色）。
                    _SettingsTile(icon: Icons.brightness_6_outlined, title: '主题 / 模式', onTap: () => context.push(AppRoute.settingsAppearance)),
                    // 币种：全应用金额折算所用的法币，行尾显示当前选择。
                    // 只用 Consumer 包这一行——整个面板是毛玻璃覆盖层，
                    // 若改成 ConsumerWidget，切币种会让整层重建。
                    Consumer(
                      builder: (context, ref, _) =>
                          _SettingsTile(icon: Icons.attach_money, title: t.currency.title, trailingText: ref.watch(currencyProvider), onTap: () => context.push(AppRoute.settingsCurrency)),
                    ),
                    // 读安全码状态是异步的，这段等待里若 tile 仍可点，连点两下会
                    // push 两个设置页——所以走 SingleFlightButton 而不是裸 onTap。
                    Consumer(
                      builder: (context, ref, _) => SingleFlightButton(
                        onPressed: () async {
                          final hasPassword = await ref.read(securityPasswordServiceProvider).hasPassword();
                          if (!context.mounted) return;
                          if (hasPassword) {
                            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('安全码已设置')));
                            return;
                          }
                          // await 到设置页关闭为止，整个子流程期间入口都锁着。
                          await Navigator.of(context).push(panelSlideRoute(const SetSecurityPasswordPage()));
                        },
                        builder: (context, onPressed, _) => _SettingsTile(icon: Icons.shield_outlined, title: t.settings.security, onTap: onPressed),
                      ),
                    ),
                    _SettingsTile(icon: Icons.info_outline, title: t.settings.about),
                    // 调试入口：查看当前主题所有颜色及对应变量。
                    _SettingsTile(icon: Icons.palette_outlined, title: '主题颜色（调试）', onTap: () => context.push(AppRoute.settingsThemeColors)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SettingsTile extends StatelessWidget {
  const _SettingsTile({required this.icon, required this.title, this.trailingText, this.onTap});

  final IconData icon;
  final String title;

  /// 箭头左侧的当前值文案（如当前币种代码）；null 时只显示箭头。
  final String? trailingText;

  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final value = trailingText;
    return ListTile(
      leading: Icon(icon),
      title: Text(title),
      // mainAxisSize.min 必须保留，否则 Row 会撑满整个 ListTile 宽度。
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (value != null) ...[Text(value, style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)), SizedBox(width: 4.s)],
          const Icon(Icons.chevron_right),
        ],
      ),
      // 不能写成 `onTap ?? () {}`：那样 SingleFlightButton 在飞行期间递来的 null
      // 会被兜底成一个空回调，tile 照样可点，禁用态就失效了。
      onTap: onTap,
    );
  }
}
