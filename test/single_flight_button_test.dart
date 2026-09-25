import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wallet/widgets/single_flight_button.dart';

/// 把回调的完成时机交给测试控制，好在「飞行中」这个瞬间做断言。
/// 不用 `Future.delayed` 是因为那样只能靠 pump 的时长去猜，慢机器上会飘。
class _ControlledCallback {
  final List<Completer<void>> completers = [];

  int get calls => completers.length;

  Future<void> call() {
    final completer = Completer<void>();
    completers.add(completer);
    return completer.future;
  }

  void finishLast() => completers.last.complete();

  void failLast() => completers.last.completeError(StateError('回调内部炸了'));
}

/// 最小外壳：把 builder 给的两个参数原样记下来，再挂到一个真实的可点组件上。
Widget _host(_ControlledCallback callback, {void Function(VoidCallback?, bool)? onBuild}) {
  return MaterialApp(
    home: Scaffold(
      body: SingleFlightButton(
        onPressed: callback.call,
        builder: (context, onPressed, isRunning) {
          onBuild?.call(onPressed, isRunning);
          return ElevatedButton(onPressed: onPressed, child: const Text('开始'));
        },
      ),
    ),
  );
}

void main() {
  testWidgets('飞行期间的重复点击被丢弃，只触发一次', (tester) async {
    final callback = _ControlledCallback();
    await tester.pumpWidget(_host(callback));

    await tester.tap(find.text('开始'));
    await tester.pump();
    // 转场动画没起来时用户补的那几下。
    await tester.tap(find.text('开始'), warnIfMissed: false);
    await tester.tap(find.text('开始'), warnIfMissed: false);
    await tester.pump();

    expect(callback.calls, 1);
  });

  testWidgets('飞行期间 builder 拿到的 onPressed 为 null，isRunning 为 true', (tester) async {
    final callback = _ControlledCallback();
    VoidCallback? lastOnPressed;
    bool? lastIsRunning;
    await tester.pumpWidget(
      _host(
        callback,
        onBuild: (onPressed, isRunning) {
          lastOnPressed = onPressed;
          lastIsRunning = isRunning;
        },
      ),
    );

    expect(lastOnPressed, isNotNull, reason: '初始态应当可点');
    expect(lastIsRunning, isFalse);

    await tester.tap(find.text('开始'));
    await tester.pump();

    expect(lastOnPressed, isNull, reason: 'null 正是让按钮自动变禁用态的机制');
    expect(lastIsRunning, isTrue);
    // 交给使用方的禁用态确实落到了真实组件上。
    expect(tester.widget<ElevatedButton>(find.byType(ElevatedButton)).enabled, isFalse);

    callback.finishLast();
    await tester.pump();

    expect(lastOnPressed, isNotNull);
    expect(lastIsRunning, isFalse);
  });

  testWidgets('回调正常结束后可以再次触发', (tester) async {
    final callback = _ControlledCallback();
    await tester.pumpWidget(_host(callback));

    await tester.tap(find.text('开始'));
    await tester.pump();
    callback.finishLast();
    await tester.pump();

    await tester.tap(find.text('开始'));
    await tester.pump();

    expect(callback.calls, 2);
  });

  testWidgets('回调抛异常后标志位照样复位，按钮不会卡死', (tester) async {
    final callback = _ControlledCallback();
    await tester.pumpWidget(_host(callback));

    await tester.tap(find.text('开始'));
    await tester.pump();
    callback.failLast();
    await tester.pump();

    // 异常不被吞掉，但走的是 FlutterError 而不是裸的 zone 异常——
    // 后者没人接得住（手势按 VoidCallback 调用，Future 被丢弃）。
    expect(tester.takeException(), isStateError);

    await tester.tap(find.text('开始'));
    await tester.pump();

    expect(callback.calls, 2, reason: 'finally 应当已经把 _isRunning 放回 false');
  });

  testWidgets('回调把本页 pop 掉时不会对已销毁的 State setState', (tester) async {
    late BuildContext pageContext;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (innerContext) {
                    pageContext = innerContext;
                    return Scaffold(
                      body: SingleFlightButton(
                        // 典型的「做完事就关掉本页」写法：State 在 await 之后已经没了[传入点击函数]
                        onPressed: () async {
                          await Future<void>.delayed(Duration.zero);
                          Navigator.of(pageContext).pop();
                        },
                        // 显示按钮内容[onPressed: builder 中动态映射, 再传入 ElevatedButton]
                        builder: (context, onPressed, isRunning) => ElevatedButton(onPressed: onPressed, child: const Text('关闭')),
                      ),
                    );
                  },
                ),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(find.text('打开'), findsOneWidget);
  });
}
