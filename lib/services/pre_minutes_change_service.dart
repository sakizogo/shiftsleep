// 設定の保存で出勤前アラーム（pre）の分数が変わったときに、pre を合わせる（N125）
// （N239 5a で settings_screen_latest.dart の _applyPreMinutesChange から移した。動きは変えていない）
//
// 分数が変わっていてアラームが ON なら、DB の昨日〜CalendarRange の終わりの pre を取り消し、
// 新しい分数が 1 以上なら登録し直す。main には触らない。分数が同じ・OFF なら none
// 先にシフトの行を読み、読めなければ何も取り消さない（取り消したのに登録できなかった、を防ぐ）
// 知らせる（SnackBar）のは呼び出し元（settingsSaveMessages）。分数の DB への保存も呼び出し元で、これより前に行う
// ログのタグは [Settings] のまま（移す前と同じ文言で探せるように）
// N239 5b（D10）：ON の確認 → シフトを読む → 取り消し →（1 以上なら）登録し直し を、1 つの PreAlarmLock の中で行う
//   （0 にしたとき＝取り消すだけのときも同じ）。古い分数を読んだ reschedule・確定が、取り消しのあとに登録すると、
//   0 にしたのに鳴り続ける・古い分数に戻るため。ロックを取れば、それらが終わってから取り消すので、最後は新しい分数になる
//   登録し直しはロックの中なので rescheduleInLock を使う。分数が同じ（none）ならロックを取らずに返す
//   分数の DB への保存はロックの外（呼び出し元で先に行う。分数を読むものはロックの中か保存のあとに走るため）
import 'package:flutter/foundation.dart';
import 'package:shiftsleep/constants/calendar_range.dart';
import 'package:shiftsleep/repositories/shift_repository.dart';
import 'package:shiftsleep/services/alarm_reschedule.dart';
import 'package:shiftsleep/services/alarm_service.dart';
import 'package:shiftsleep/services/pre_alarm_lock.dart';  // N239 5b
import 'package:shiftsleep/services/pre_alarm_reschedule_service.dart';
import 'package:shiftsleep/services/pre_cancel_warning.dart';  // N257 5/5

/// 分数の変更で pre に行ったことと、その結果
/// - action：none（何もしない）・cancelAndReschedule（取り消して登録し直す）・cancelOnly（0 にしたので取り消すだけ）
/// - count：登録し直せた件数
/// - errorCode：登録し直しのエラーコード（EXACT_ALARM_DENIED を優先。なければ null）
/// - readFailed：シフトを読めなかった・取り消せなかった・登録し直しで読めなかった
typedef PreMinutesChangeResult = ({PreMinutesAction action, int count, String? errorCode, bool readFailed});

class PreMinutesChangeService {
  PreMinutesChangeService._();

  /// 前の分数（DB。行がなければ 30）から新しい分数に変わったときに、pre を合わせる
  /// N239 5b：分数が変わっていれば PreAlarmLock の中で行う（ロックの外から呼ぶ。前の処理が終わるまで待つ）
  static Future<PreMinutesChangeResult> apply(
    int oldMinutes,
    int newMinutes, {
    required ShiftRepository repository,
  }) async {
    const none = (action: PreMinutesAction.none, count: 0, errorCode: null, readFailed: false);
    final action = preMinutesAction(oldMinutes, newMinutes);
    if (action == PreMinutesAction.none) return none;
    return PreAlarmLock.run(
      'preMinutesChange',
      () => _applyInLock(action, oldMinutes, newMinutes, repository),
    );
  }

  /// N239 5b：apply の中身（ロックの中で実行する）
  static Future<PreMinutesChangeResult> _applyInLock(
    PreMinutesAction action,
    int oldMinutes,
    int newMinutes,
    ShiftRepository repository,
  ) async {
    const none = (action: PreMinutesAction.none, count: 0, errorCode: null, readFailed: false);
    // H3：ON の確認もロックの中（待っている間に変わっても、今の状態で決める）
    if (!await AlarmService.isAlarmEnabled()) {
      debugPrint('🔕 [Settings] アラームOFFのため、分数の変更（$oldMinutes→$newMinutes分）で pre は合わせません');
      return none;
    }

    final now = DateTime.now();
    // N180 3/3：昨日の欄から（前日の欄の 0:00〜4:59 開始の pre は今日鳴ることがあるため）
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    final List<DateTime> cancelDates;
    try {
      final rows = await repository.getShiftsForDateRange(yesterday, CalendarRange.lastDate);
      cancelDates = preAlarmCancelDates(rows, yesterday, CalendarRange.lastDate);
    } catch (e) {
      debugPrint('❌ [Settings] 分数の変更：シフトを読めなかったため、pre は取り消しません: $e');
      return (action: action, count: 0, errorCode: null, readFailed: true);
    }

    // N257 5/5（N237）：false（取り消しの失敗）も例外も数える（1 日失敗しても最後まで続ける）
    final cancelFailedDays = await cancelPreAlarmsCountingFailures(cancelDates, AlarmService.cancelPreAlarm);
    final cancelFailed = cancelFailedDays > 0;
    if (cancelFailed) debugPrint('❌ [Settings] 分数の変更：pre を $cancelFailedDays日分 取り消せませんでした');
    debugPrint('🔕 [Settings] 分数の変更（$oldMinutes→$newMinutes分）：pre を ${cancelDates.length}日分 取り消しました（失敗あり: $cancelFailed）');

    if (action == PreMinutesAction.cancelOnly) {
      return (action: action, count: 0, errorCode: null, readFailed: cancelFailed);
    }
    // N239 5b：取り消しと同じロックの中で登録し直す（ロックの中から reschedule() を呼ぶと debug では assert で止まる）
    final result = await PreAlarmRescheduleService.rescheduleInLock();
    return (
      action: action,
      count: result.count,
      errorCode: result.errorCode,
      readFailed: result.readFailed || cancelFailed,
    );
  }
}
