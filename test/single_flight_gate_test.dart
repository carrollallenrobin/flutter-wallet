import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wallet/core/interaction/single_flight_gate.dart';

/// 把 action 的完成时机交给测试控制，好在「飞行中」这个瞬间做断言。
/// 不用 `Future.delayed` 是因为那样只能靠等待时长去猜，慢机器上会飘。
class _ControlledAction {
  final List<Completer<void>> completers = [];

  int get calls => completers.length;

  Future<void> call() {
    final completer = Completer<void>();
    completers.add(completer);
    return completer.future;
  }

  void finishLast() => completers.last.complete();

  void failLast() => completers.last.completeError(StateError('action 内部炸了'));
}

void main() {
  test('飞行期间的重复调用被丢弃，不排队也不补发', () async {
    final gate = SingleFlightGate();
    final action = _ControlledAction();

    unawaited(gate.run(action.call));
    unawaited(gate.run(action.call));
    unawaited(gate.run(action.call));

    expect(action.calls, 1);
    expect(gate.isRunning, isTrue);

    action.finishLast();
    await Future<void>.delayed(Duration.zero);

    expect(gate.isRunning, isFalse);
    expect(action.calls, 1, reason: '被丢弃的两次不应该在结束后补跑');
  });

  test('结束后可以再次触发', () async {
    final gate = SingleFlightGate();
    final action = _ControlledAction();

    unawaited(gate.run(action.call));
    action.finishLast();
    await Future<void>.delayed(Duration.zero);

    unawaited(gate.run(action.call));

    expect(action.calls, 2);
  });

  test('action 抛异常后照样复位，不会永久卡死', () async {
    final gate = SingleFlightGate();
    final action = _ControlledAction();
    final reported = <Object>[];
    final previousOnError = FlutterError.onError;
    FlutterError.onError = (details) => reported.add(details.exception);
    addTearDown(() => FlutterError.onError = previousOnError);

    unawaited(gate.run(action.call));
    action.failLast();
    await Future<void>.delayed(Duration.zero);

    expect(gate.isRunning, isFalse);
    // 异常不被吞掉，但走 FlutterError 而不是裸的 zone 异常——后者没人接得住
    // （调用方多半是 VoidCallback，run 返回的 Future 被丢弃）。
    expect(reported.single, isStateError);

    unawaited(gate.run(action.call));
    expect(action.calls, 2);
  });

  test('onStateChanged 在置位与复位后各回调一次', () async {
    final gate = SingleFlightGate();
    final action = _ControlledAction();
    final observedStates = <bool>[];

    unawaited(gate.run(action.call, onStateChanged: () => observedStates.add(gate.isRunning)));
    expect(observedStates, [true]);

    action.finishLast();
    await Future<void>.delayed(Duration.zero);

    expect(observedStates, [true, false]);
  });

  test('被丢弃的调用不会触发 onStateChanged', () async {
    final gate = SingleFlightGate();
    final action = _ControlledAction();
    var changeCount = 0;

    unawaited(gate.run(action.call, onStateChanged: () => changeCount++));
    unawaited(gate.run(action.call, onStateChanged: () => changeCount++));

    expect(changeCount, 1, reason: '第二次整个被丢弃，不该引起多余的 rebuild');
  });
}
