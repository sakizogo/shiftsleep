// 出勤前アラーム（pre）の登録・取り消しを、1 つずつ順番に実行するためのロック（N239 1/5）
//
// シフトの確定と PreAlarmRescheduleService.reschedule が同時に走ると、reschedule が確定の前のシフトを読んで
// 確定のあとに登録し直し、休みにした日の pre が鳴る・時刻を変えた日の pre が古い時刻に戻ることがある。
// それを防ぐため、pre を読む・取り消す・登録する一連の処理をこのロックの中で実行する
//
// - run：前の処理が終わってから action を実行し、その結果（例外も）をそのまま返す。呼んだ順に実行する
//   前の処理が例外で終わっても、次の処理は止まらない
// - 入れ子（ロックの中から run を呼ぶ）は固まるため、debug では StateError を投げる。
//   release ではログを出し、待たずにそのまま実行する（外側はその処理を await しているので、順番は崩れない）
// - タイムアウトは付けない（鍵を外すと、走っている処理とロックの外の処理が並んで走るため）。
//   10 秒を過ぎて待っている・持っているときは、ログを 1 回だけ出す
import 'dart:async';

import 'package:flutter/foundation.dart';

class PreAlarmLock {
  PreAlarmLock._();

  /// 長く待っている・持っているとみなすまでの時間
  static const Duration _defaultSlowThreshold = Duration(seconds: 10);

  /// テストで短くする（null なら 10 秒）
  static Duration? _slowThresholdForTest;

  @visibleForTesting
  static set slowThresholdForTest(Duration? threshold) => _slowThresholdForTest = threshold;

  static Duration get _slowThreshold => _slowThresholdForTest ?? _defaultSlowThreshold;

  /// 実行中の action の Zone に入れる、実行ごとの印のキー
  static final Object _ownerKey = Object();

  /// 最後に並んだ処理が終わったら完了する Future（失敗はしない）
  static Future<void> _tail = Future<void>.value();

  /// 今ロックを持っている実行の印と名前（持っていなければ null）
  static Object? _holder;
  static String? _holderLabel;

  /// 今の処理が、このロックの中（今ロックを持っている実行の action）から呼ばれているか
  /// 印まで比べるので、ロックの中で待たずに始めた処理が、外側の処理が終わったあとに呼んでも false になる
  static bool get isHeldHere {
    final holder = _holder;
    return holder != null && identical(Zone.current[_ownerKey], holder);
  }

  /// 前の処理が終わってから action を実行し、その結果（例外も）をそのまま返す
  /// label はログに出す名前（誰が待っている・持っているか）
  static Future<T> run<T>(String label, Future<T> Function() action) {
    if (isHeldHere) {
      // 入れ子：待つと外側の処理が終わらず固まる
      assert(() {
        throw StateError('PreAlarmLock：$label をロックの中から呼びました（実行中: $_holderLabel）。入れ子にはできません');
      }());
      debugPrint('⚠️ [PreAlarmLock] $label をロックの中から呼んだため、待たずにそのまま実行します（実行中: $_holderLabel）');
      return Future.sync(action);
    }
    final token = Object();
    final previous = _tail;
    final done = Completer<void>();
    // 同期で差し替える（呼んだ順に並ぶ）
    _tail = done.future;
    return _runAfter(label, token, previous, done, action);
  }

  static Future<T> _runAfter<T>(
    String label,
    Object token,
    Future<void> previous,
    Completer<void> done,
    Future<T> Function() action,
  ) async {
    final threshold = _slowThreshold;
    final waitTimer = Timer(threshold, () {
      debugPrint('⏳ [PreAlarmLock] $label が ${_durationText(threshold)}以上待っています（実行中: ${_holderLabel ?? 'なし'}）');
    });
    try {
      await previous;
    } finally {
      waitTimer.cancel();
    }

    _holder = token;
    _holderLabel = label;
    final holdTimer = Timer(threshold, () {
      debugPrint('⏳ [PreAlarmLock] $label が ${_durationText(threshold)}以上ロックを持っています');
    });
    try {
      // 同期で投げる action も、ほかの例外と同じく返す Future の失敗にする
      return await runZoned(() => Future.sync(action), zoneValues: {_ownerKey: token});
    } finally {
      holdTimer.cancel();
      // resetForTest のあとに終わった古い実行が、新しい実行の印を消さないように
      if (identical(_holder, token)) {
        _holder = null;
        _holderLabel = null;
      }
      done.complete();
    }
  }

  static String _durationText(Duration duration) =>
      duration.inMilliseconds % 1000 == 0 ? '${duration.inSeconds} 秒' : '${duration.inMilliseconds} ms ';

  /// テストで、待ち行列と持っている実行の印を空にする（テストが途中で失敗してもロックを残さないため）
  @visibleForTesting
  static void resetForTest() {
    _tail = Future<void>.value();
    _holder = null;
    _holderLabel = null;
  }
}
