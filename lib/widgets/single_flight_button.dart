import 'package:flutter/material.dart';

import '../core/interaction/single_flight_gate.dart';

/// 点击状态判断按钮[逻辑层]
///
/// 锁本身在 [SingleFlightGate]，这里只把它接到 widget 生命周期上。非按钮入口
/// （`TextField.onSubmitted` 之类）直接用 gate，两条路共用同一份实现。
class SingleFlightButton extends StatefulWidget {
  const SingleFlightButton({super.key, required this.onPressed, required this.builder});

  /// 点击函数[传入: 异步方法]
  final Future<void> Function() onPressed;

  /// 显示按钮内容[传入]
  ///
  /// 飞行期间拿到的 `onPressed` 是 null——传给 [FilledButton] / [InkWell] 这类组件
  /// 就会自动变禁用态，不需要自己再判一次 `isRunning`。`isRunning` 只用来换文案或加转圈。
  final Widget Function(BuildContext context, VoidCallback? onPressed, bool isRunning) builder;

  @override
  State<SingleFlightButton> createState() => _SingleFlightButtonState();
}

class _SingleFlightButtonState extends State<SingleFlightButton> {
  final _gate = SingleFlightGate();

  /// 封装传入点击方法
  void _run() => _gate.run(widget.onPressed, onStateChanged: _rebuildIfMounted);

  /// gate 复位时页面可能已被 onPressed 自己 pop 掉，setState 会打在废弃的 element 上。
  void _rebuildIfMounted() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _gate.isRunning ? null : _run, _gate.isRunning);
}
