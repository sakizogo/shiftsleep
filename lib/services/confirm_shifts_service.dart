// 「シフトを確定」の DB への書き込みと、出勤前アラーム（pre）の取り消し・登録
// （N239 3/5 で shift_detail_screen.dart の _saveShiftsAndScheduleAlarms から移した。動きは変えていない）
//
// 設定を読む → replaceAllShifts（全件削除と作り直しを 1 つのトランザクション）→ 古い行の日の pre を取り消す
// → 新しい出勤日の pre を登録する
// 知らせる（SnackBar）・画面を戻すのは呼び出し元。結果は ConfirmShiftsResult で返す
// N239 3/5：print は debugPrint に変えた（文言は同じ。release では N26 で print・debugPrint とも止めている）
// N239 4/5：設定の読み込みから登録のループまでを PreAlarmLock の中で実行する
//   reschedule と同時に走ると、reschedule が確定の前のシフトを読んで確定のあとに登録し直し、
//   休みにした日の pre が鳴る・時刻を変えた日の pre が古い時刻に戻るため
//   G1：onSaved は、confirm を呼んだときの Zone で呼ぶ（ロックの Zone で呼ぶと、onSaved から待たずに始まる処理が
//   確定の印を持ったまま動き、そこからロックを使うと、確定がまだ持っている間は入れ子と判定されるため）
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiftsleep/constants/calendar_range.dart';
import 'package:shiftsleep/models/shift_pattern_model.dart';
import 'package:shiftsleep/repositories/shift_repository.dart';
import 'package:shiftsleep/services/alarm_service.dart';
import 'package:shiftsleep/services/confirm_alarm_plan.dart';
import 'package:shiftsleep/services/pre_alarm_lock.dart';  // N239 4/5
import 'package:shiftsleep/services/pre_cancel_warning.dart';  // N257 5/5
import 'package:shiftsleep/services/wake_cancelled_pre.dart';  // N258 4/5

/// 確定がどこまで進んだか
/// - settingsReadFailed：設定を読めなかった（シフト・アラームには触っていない）
/// - saveFailed：DB に書けなかった（確定前の行に戻っている。アラームには触っていない）
/// - saved：DB に書けた（アラームの取り消し・登録の結果は alarmErrorCode・preCancelFailedDays）
enum ConfirmShiftsStatus { settingsReadFailed, saveFailed, saved }

/// 確定の結果
/// - saveError：saveFailed のときの例外（それ以外は null）
/// - alarmErrorCode：登録の失敗（EXACT_ALARM_DENIED を優先。なければ null）
/// - preCancelFailedDays：pre を取り消せなかった日数（N257 5/5）
/// - skippedByWake：起きて取り消した pre のため登録しなかった件数（N258 4/5）
typedef ConfirmShiftsResult = ({
  ConfirmShiftsStatus status,
  Object? saveError,
  String? alarmErrorCode,
  int preCancelFailedDays,
  int skippedByWake,
});

class ConfirmShiftsService {
  ConfirmShiftsService._();

  /// patternMap と有休・半休の差分（vacationChanges）で DB を書き直し、書けたら pre を取り消し・登録する
  /// onSaved：DB に書けた直後、アラームの前に呼ぶ（N140：未確定をなくす）。同期で終わるものを渡す
  /// N239 4/5：PreAlarmLock の中で実行する（ロックの外から呼ぶ。前の処理が終わるまで待つ）
  static Future<ConfirmShiftsResult> confirm({
    required ShiftRepository repository,
    required Map<DateTime, ShiftPatternModel?> patternMap,
    List<({DateTime date, double? days})> vacationChanges = const [],
    VoidCallback? onSaved,
  }) {
    // G1：ロックに入る前に取る（onSaved はこの Zone で呼ぶ。Zone.root はテストの FakeAsync から外れるため使わない）
    final callerZone = Zone.current;
    return PreAlarmLock.run(
      'confirm',
      () => _confirmInLock(
        repository: repository,
        patternMap: patternMap,
        vacationChanges: vacationChanges,
        onSaved: onSaved,
        callerZone: callerZone,
      ),
    );
  }

  /// N239 4/5：confirm の中身（ロックの中で実行する）
  static Future<ConfirmShiftsResult> _confirmInLock({
    required ShiftRepository repository,
    required Map<DateTime, ShiftPatternModel?> patternMap,
    required List<({DateTime date, double? days})> vacationChanges,
    required VoidCallback? onSaved,
    required Zone callerZone,
  }) async {
    // ✅ ShiftPre: 出勤前アラームの設定値を1回だけ取得（行がなければ既定の30分）
    // N118：読めなかったら確定ごとやめる（シフト・アラームには触らず、未確定は ShiftDraftStore に残る）
    // N124：音も同じ設定から読む（行がなければ 'default'）
    final int alarmTimeBeforeShift;
    final String selectedAlarmSound;
    try {
      final alarmSettings = await repository.getAppSettings('test_user');
      alarmTimeBeforeShift = alarmSettings?.alarmTimeBeforeShift ?? 30;
      selectedAlarmSound = alarmSettings?.selectedAlarmSound ?? 'default';
    } catch (e) {
      debugPrint('Error loading settings before saving shifts: $e');
      return _notSaved(ConfirmShiftsStatus.settingsReadFailed);
    }

    // N117：全件削除と作り直しを 1 つのトランザクションで行う（失敗したら確定前の行に戻る）
    // アラームはこれが成功してから動かす（失敗したらアラームには一切触らない）
    // N140 3/4：有休・半休の未確定も同じトランザクションで書く（押した時点の差分）
    final List<({String shiftDate, String? patternId})> oldShifts;
    try {
      oldShifts = await repository.replaceAllShifts(patternMap, vacationChanges: vacationChanges);
    } catch (e) {
      debugPrint('Error saving shifts: $e');
      return _notSaved(ConfirmShiftsStatus.saveFailed, saveError: e);
    }

    debugPrint('✅ DB保存完了');
    // N140：アラームの結果に関係なく、DB に書けたら未確定はなくなる
    // G1：confirm を呼んだときの Zone で呼ぶ（ロックの印を持たせない）
    if (onSaved != null) callerZone.run(onSaved);

    // N117：古い行の日の pre を取り消し、新しい出勤日の pre を登録する（どちらも今日〜CalendarRange の終わり）
    // N180 3/3：昨日から（前日の欄の 0:00〜4:59 開始の pre は今日鳴ることがあるため）
    final confirmedAt = DateTime.now();
    final plan = confirmAlarmPlan(
      oldShifts,
      patternMap,
      DateTime(confirmedAt.year, confirmedAt.month, confirmedAt.day - 1),
      CalendarRange.lastDate,
    );
    String? alarmErrorCode;  // ✅ Step2-2: 取り消し・登録の失敗を記録（EXACT_ALARM_DENIED を優先）

    // ✅ H3: pre だけを取り消す（main＝起床アラームは残す）。1 日失敗しても最後まで続ける
    // N257 5/5（N237）：false（取り消しの失敗）も例外も数え、登録の ⚠️ とは別の ⚠️ で知らせる
    final preCancelFailedDays = await cancelPreAlarmsCountingFailures(plan.cancel, AlarmService.cancelPreAlarm);
    debugPrint('🔕 古いシフトの出勤前アラーム（pre）を取り消し: ${plan.cancel.length}件（失敗 $preCancelFailedDays件）');

    // ✅ ========== Phase 3.2 追加: アラームをスケジュール ==========
    debugPrint('⏰ アラームスケジュール開始...');
    // N258 4/5：起きて取り消した pre（欄の日付・鳴る時刻が同じもの）は登録しない
    // 見送りは alarmErrorCode に入れない（⚠️ を出さない）。SnackBar も変えない
    var skippedByWake = 0;
    // N117：シフトは保存できているので、ここで例外が起きても「保存に失敗」にはせず、アラームの ⚠️ で知らせる
    try {
      // ✅ ShiftPre: 出勤前アラームの設定値は確定の前に読んだもの（N118）を使う
      // ✅ ShiftPre: 出勤前アラームが「無効（0）」なら登録しない
      if (alarmTimeBeforeShift <= 0) {
        debugPrint('ℹ️ 出勤前アラームが無効（0）のため、シフト勤務アラームは登録しません');
      } else {
        // 記録を読めない・壊れているときは null（今までどおり登録する）
        final wakeCancelled = plan.schedule.isEmpty ? null : await _readWakeCancelledPre();
        for (final shift in plan.schedule) {
          if (confirmPreSkippedByWake(wakeCancelled, shift.date, shift.startAt, alarmTimeBeforeShift, confirmedAt)) {
            debugPrint('⏭️ [ShiftDetail] 起きて取り消した pre のため登録しません'
                '（欄 ${shift.date}、鳴る ${shift.startAt.subtract(Duration(minutes: alarmTimeBeforeShift))}）');
            skippedByWake++;
            continue;
          }
          debugPrint('🔔 アラームスケジュール: ${shift.date}, 出勤時刻: ${shift.startTime.hour}:${shift.startTime.minute}');

          // N180 3/3：pre だけを、実際の開始（startAt。0:00〜4:59 開始は翌日）から登録する。ID は登録した日
          final errorCode = await AlarmService.schedulePreAlarm(
            shiftDate: shift.date,
            startAt: shift.startAt,
            minutes: alarmTimeBeforeShift,  // ✅ ShiftPre: 5分前固定を廃止し、設定値を使用
            selectedAlarmSound: selectedAlarmSound,  // N124：設定の音（確定の前に読んだもの）
          );
          if (errorCode != null && alarmErrorCode != 'EXACT_ALARM_DENIED') {
            alarmErrorCode = errorCode;
          }
        }
      }
      // ✅ Step1-B: 過去時刻はスキップされ得るため「完了」と断定しない
      debugPrint('📨 アラーム登録処理を実行完了（${plan.schedule.length - skippedByWake}件、起床で見送り $skippedByWake件） ※登録/スキップの結果は [AlarmService] ログを参照');
    } catch (e) {
      debugPrint('Error scheduling shift alarms: $e');
      if (alarmErrorCode != 'EXACT_ALARM_DENIED') alarmErrorCode = 'SCHEDULE_FAILED';
    }

    return (
      status: ConfirmShiftsStatus.saved,
      saveError: null,
      alarmErrorCode: alarmErrorCode,
      preCancelFailedDays: preCancelFailedDays,
      skippedByWake: skippedByWake,
    );
  }

  /// DB に書く前にやめたときの結果（アラームには触っていない）
  static ConfirmShiftsResult _notSaved(ConfirmShiftsStatus status, {Object? saveError}) => (
        status: status,
        saveError: saveError,
        alarmErrorCode: null,
        preCancelFailedDays: 0,
        skippedByWake: 0,
      );

  /// N258 4/5：起きて取り消した pre の記録（wakeCancelledPreKey）を読む（reschedule の _readWakeCancelledPre と同じ中身）
  /// 記録がない・壊れている・読めない（例外）→ null（呼び出し元は今までどおり登録する）。例外は外に出さない
  static Future<WakeCancelledPre?> _readWakeCancelledPre() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(wakeCancelledPreKey);
      if (raw == null) return null;
      final memory = decodeWakeCancelledPre(raw);
      if (memory == null) {
        debugPrint('⚠️ [ShiftDetail] 起きて取り消した pre の記録が壊れていたため無視します');
      }
      return memory;
    } catch (e) {
      debugPrint('❌ [ShiftDetail] 起きて取り消した pre の記録を読めませんでした（今までどおり登録します）: $e');
      return null;
    }
  }
}
