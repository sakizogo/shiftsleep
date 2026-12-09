// N239 1/5：PreAlarmLock（pre の登録・取り消しを 1 つずつ順番に実行するロック）のテスト
//
// 入れ子の StateError は debug（assert が有効）での動き。release の「待たずにそのまま実行」はテストしない
// 長く待った・持ったときのログは、slowThresholdForTest で 50ms にして、debugPrint を差し替えて確かめる
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/services/pre_alarm_lock.dart';

void main() {
  late DebugPrintCallback originalDebugPrint;
  late List<String> lockLogs;

  setUp(() {
    PreAlarmLock.resetForTest();
    lockLogs = [];
    originalDebugPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) {
      if (message != null && message.contains('[PreAlarmLock]')) lockLogs.add(message);
    };
  });

  tearDown(() {
    debugPrint = originalDebugPrint;
    PreAlarmLock.slowThresholdForTest = null;
    PreAlarmLock.resetForTest();
  });

  test('呼んだ順に 1 つずつ実行し、前の処理が終わるまで次は始まらない', () async {
    final events = <String>[];
    final releaseA = Completer<void>();

    final a = PreAlarmLock.run('A', () async {
      events.add('A 開始');
      await releaseA.future;
      events.add('A 終了');
    });
    final b = PreAlarmLock.run('B', () async {
      events.add('B 開始');
      await Future<void>.delayed(Duration.zero);
      events.add('B 終了');
    });
    final c = PreAlarmLock.run('C', () async {
      events.add('C 開始');
      events.add('C 終了');
    });

    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(events, ['A 開始']);

    releaseA.complete();
    await Future.wait([a, b, c]);
    expect(events, ['A 開始', 'A 終了', 'B 開始', 'B 終了', 'C 開始', 'C 終了']);
  });

  test('action の戻り値をそのまま返す', () async {
    expect(await PreAlarmLock.run('値', () async => 42), 42);
    expect(await PreAlarmLock.run<String?>('null', () async => null), isNull);
  });

  test('async で投げた例外は呼び出し元に届き、次の処理は走る', () async {
    final failed = PreAlarmLock.run<int>('失敗', () async {
      await Future<void>.delayed(Duration.zero);
      throw const FormatException('async の失敗');
    });
    final next = PreAlarmLock.run('次', () async => 'ok');

    await expectLater(failed, throwsA(isA<FormatException>()));
    expect(await next, 'ok');
  });

  test('同期で投げる action でも、例外は返す Future の失敗になり、次の処理は走る', () async {
    Future<int> throwsSync() => throw const FormatException('同期の失敗');

    final failed = PreAlarmLock.run<int>('同期の失敗', throwsSync);
    final next = PreAlarmLock.run('次', () async => 'ok');

    await expectLater(failed, throwsA(isA<FormatException>()));
    expect(await next, 'ok');
  });

  test('入れ子にすると StateError になり、外側が終わればロックは空く', () async {
    Object? innerError;
    final outer = PreAlarmLock.run('外側', () async {
      try {
        await PreAlarmLock.run('内側', () async => 1);
      } catch (e) {
        innerError = e;
        rethrow;
      }
      return 0;
    });

    await expectLater(outer, throwsStateError);
    expect(innerError, isStateError);
    expect(await PreAlarmLock.run('次', () async => 2), 2);
  });

  test('入れ子の StateError は、内側を呼んだときに同期で投げる', () async {
    await PreAlarmLock.run('外側', () async {
      expect(() => PreAlarmLock.run('内側', () async => 1), throwsStateError);
    });
  });

  test('ロックの中で待たずに始めた処理が、外側が終わったあとに run しても入れ子にならない', () async {
    final release = Completer<void>();
    final laterResult = Completer<int>();

    await PreAlarmLock.run('外側', () async {
      unawaited(() async {
        await release.future;
        laterResult.complete(await PreAlarmLock.run('あと', () async => 3));
      }());
    });
    release.complete();

    expect(await laterResult.future, 3);
  });

  test('isHeldHere：中では true、外では false、外側が終わったあとの処理では false', () async {
    expect(PreAlarmLock.isHeldHere, isFalse);

    final release = Completer<void>();
    final laterHeld = Completer<bool>();
    var insideHeld = false;
    var insideAfterAwait = false;
    await PreAlarmLock.run('外側', () async {
      insideHeld = PreAlarmLock.isHeldHere;
      await Future<void>.delayed(Duration.zero);
      insideAfterAwait = PreAlarmLock.isHeldHere;
      unawaited(() async {
        await release.future;
        laterHeld.complete(PreAlarmLock.isHeldHere);
      }());
    });
    release.complete();

    expect(insideHeld, isTrue);
    expect(insideAfterAwait, isTrue);
    expect(await laterHeld.future, isFalse);
    expect(PreAlarmLock.isHeldHere, isFalse);
  });

  test('isHeldHere：ほかの実行がロックを持っている間、待っている側では false', () async {
    final releaseA = Completer<void>();
    final a = PreAlarmLock.run('A', () => releaseA.future);

    expect(PreAlarmLock.isHeldHere, isFalse);
    releaseA.complete();
    await a;
  });

  group('長く待った・持ったときのログ', () {
    test('しきい値を過ぎたら、待っている側と持っている側でそれぞれ 1 回だけ出す', () async {
      PreAlarmLock.slowThresholdForTest = const Duration(milliseconds: 50);
      final releaseA = Completer<void>();

      final a = PreAlarmLock.run('A', () => releaseA.future);
      final b = PreAlarmLock.run('B', () async {});

      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(lockLogs.where((log) => log.contains('B が 50 ms 以上待っています（実行中: A）')), hasLength(1));
      expect(lockLogs.where((log) => log.contains('A が 50 ms 以上ロックを持っています')), hasLength(1));

      releaseA.complete();
      await Future.wait([a, b]);
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(lockLogs, hasLength(2));
    });

    test('しきい値より早く終われば、ログは出さない', () async {
      PreAlarmLock.slowThresholdForTest = const Duration(milliseconds: 50);

      await PreAlarmLock.run('A', () async {});
      await PreAlarmLock.run('B', () async {});
      await Future<void>.delayed(const Duration(milliseconds: 150));

      expect(lockLogs, isEmpty);
    });
  });
}
