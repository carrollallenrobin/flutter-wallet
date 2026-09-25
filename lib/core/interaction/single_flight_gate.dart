import 'package:flutter/foundation.dart';

/// 一把「同一时刻只允许一次在飞」的锁，挡住异步回调跑完之前的重复触发。
///
/// 要挡的是这个场景：回调里先 `await`（校验安全码、弹确认框、写盘），再产生副作用
/// （跳转 / pop / 发交易）。await 期间入口仍然可点，用户在转场动画没起来时补一下，
/// 整段流程就会走两遍。`if (!context.mounted) return` 挡不住这个：widget 一直活着，
/// 重复进入的是逻辑本身。
///
/// 刻意不做成 widget——`TextField.onSubmitted`、`GestureDetector` 这类入口没有
/// `onPressed: null` 可用，[SingleFlightButton] 管不到它们。按钮和回车共用同一个
/// gate 实例，才是同一把锁；各写一个 bool 就会漏（两个安全码页当初就是这么漏的）。
///
/// ```dart
/// final _submitGate = SingleFlightGate();
///
/// void _submit() => _submitGate.run(() async { ... }, onStateChanged: _rebuildIfMounted);
///
/// // 按钮和回车走同一把锁
/// FilledButton(onPressed: _submitGate.isRunning ? null : _submit, child: ...)
/// TextField(onSubmitted: (_) => _submit())
/// ```
class SingleFlightGate {
  bool _isRunning = false;

  /// 当前是否有一次执行在飞。用它决定按钮禁用态。
  bool get isRunning => _isRunning;

  /// 跑 [action]。上一次还没跑完就直接丢弃本次，不排队、不补发。
  ///
  /// [onStateChanged] 在置位和复位后各调一次，给调用方一个刷新 UI 的时机
  /// （StatefulWidget 里通常是 `setState`）。**它可能在 widget 已销毁后被调用**
  /// ——[action] 把自己所在的页面 pop 掉是常见写法——所以调用方必须自己查 `mounted`。
  ///
  /// [action] 抛出的异常交给 [FlutterError.reportError]，不向外抛也不静默丢弃。
  /// 不能让它自然上抛：这个方法多半是从 `VoidCallback` 里调的，返回的 Future 被丢弃，
  /// 抛出去就成了没人接的 zone 异常——测试里直接判失败，线上也绕过崩溃上报。
  /// 要给用户看提示得自己在 [action] 内部 catch。
  Future<void> run(Future<void> Function() action, {VoidCallback? onStateChanged}) async {
    if (_isRunning) return;

    _isRunning = true;
    onStateChanged?.call();
    try {
      await action();
    } catch (error, stackTrace) {
      FlutterError.reportError(FlutterErrorDetails(exception: error, stack: stackTrace, library: 'single_flight_gate', context: ErrorDescription('SingleFlightGate.run 的 action 抛出异常')));
    } finally {
      _isRunning = false;
      onStateChanged?.call();
    }
  }
}
