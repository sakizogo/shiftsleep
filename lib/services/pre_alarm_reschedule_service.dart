// 出勤前アラーム（pre）を DB のシフトから登録し直す（N128 で設定画面の _reschedulePreAlarms から移した）
//
// 設定画面（ON に戻す N123・音の保存 N124・分数の変更 N125）と、
// ホーム画面（「アラームとリマインダー」が許可されたとき N128）から呼ぶ
// 知らせるのは呼び出し元。アラームが OFF かどうかも呼び出し元で確かめる
// （scheduleAlarmForShift は OFF だと成功扱いの null を返し、件数を誤って数えるため）
// N257 4/5：登録する前に、控えにある pre のうち DB の出勤日でない日の分を取り消す（掃除）
// N258 3/5：「起きる」で取り消した pre（欄の日付・鳴る時刻が同じもの）は登録し直さない
// N239 2/5：PreAlarmLock の中で実行する（確定などと同時に走って、古いシフト・分数で登録し直さないため）
//   - reschedule：ロックの外から呼ぶ。ロック待ちでまだ何も読んでいない実行があれば、それを共有する。
//     読み始めた実行しかなければ、そのあとにもう 1 回走らせる（その間に来た呼び出しはその 1 回を共有する）
//   - rescheduleInLock：ロックの中から呼ぶ（取り消し → 登録し直しを 1 つのロックで行う呼び出し元用）。共有しない
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiftsleep/constants/calendar_range.dart';
import 'package:shiftsleep/constants/shift_enums.dart';
import 'package:shiftsleep/models/shift_pattern_model.dart';
import 'package:shiftsleep/repositories/shift_repository.dart';
import 'package:shiftsleep/services/alarm_reschedule.dart';
import 'package:shiftsleep/services/alarm_service.dart';
import 'package:shiftsleep/services/confirm_alarm_plan.dart';
import 'package:shiftsleep/services/pre_alarm_cleanup.dart';
import 'package:shiftsleep/services/pre_alarm_lock.dart';  // N239 2/5
import 'package:shiftsleep/services/shift_load.dart';
import 'package:shiftsleep/services/wake_cancelled_pre.dart';  // N258 3/5

/// 登録し直した結果
/// - count：登録できた件数
/// - errorCode：EXACT_ALARM_DENIED を優先したエラーコード（なければ null）
/// - readFailed：設定・シフト・パターンのどれかを読めなかった
/// - alarmDisabled：分数が 0 以下（無効）
typedef PreAlarmRescheduleResult = ({int count, String? errorCode, bool readFailed, bool alarmDisabled});

class PreAlarmRescheduleService {
  /// shiftMapFromRows に渡す休日パターン（シフト管理画面の _defaultDayOffPattern と同じ中身）
  static final ShiftPatternModel dayOffPattern = ShiftPatternModel(
    id: 'default_dayoff',
    patternName: '休日',
    patternType: ShiftType.dayOff,
    colorIndex: 0,
  );

  /// N239 2/5：ロック待ちで、まだ何も読んでいない登録し直し（この間に呼ばれたら共有する）
  /// ロックを取った直後（_reschedule を呼ぶ前）に、自分のときだけ null に戻す
  static Future<PreAlarmRescheduleResult>? _pending;

  /// N239 2/5：テストで、ロック待ちの登録し直しを忘れる（テストが途中で失敗しても次のテストに残さないため）
  @visibleForTesting
  static void resetForTest() => _pending = null;

  /// N257 4/5：テストで偽物の DB に差し替える（null なら本物）
  static ShiftRepository? _shiftRepositoryForTest;

  @visibleForTesting
  static set shiftRepositoryForTest(ShiftRepository? repository) => _shiftRepositoryForTest = repository;

  /// N257 4/5：テストで控えの ID の読み出しを差し替える（null なら AlarmService.savedAlarmIds。
  /// flutter test は Android ではないため、本物は常に空を返す）
  static Future<List<int>?> Function()? _savedAlarmIdsForTest;

  @visibleForTesting
  static set savedAlarmIdsForTest(Future<List<int>?> Function()? read) => _savedAlarmIdsForTest = read;

  /// DB の昨日〜CalendarRange の終わりの出勤日の pre を登録し直し、結果を返す（N180 3/3 で昨日から）
  /// 分数・音は DB から読み直す（行がなければ 30 分・'default'）。同じ ID で登録するので、登録済みの pre は上書きされる
  /// N239 2/5：PreAlarmLock の中で実行する。ロックの外から呼ぶ
  /// - ロック待ちでまだ何も読んでいない実行があれば、新しく走らせずにその結果（同じ Future）を返す
  /// - 実行中（もう読み始めている）なら共有しない。そのあとにもう 1 回走らせ、その間の呼び出しはその 1 回を共有する
  ///   （保存の前の分数・音を読んだ実行の結果を返さないため）
  /// - ロックの中から呼ぶと、ロック待ちの実行を待って固まるため、debug では AssertionError。
  ///   release では rescheduleInLock と同じく、待たずにそのまま実行する
  static Future<PreAlarmRescheduleResult> reschedule() {
    if (PreAlarmLock.isHeldHere) {
      assert(false, 'PreAlarmRescheduleService.reschedule をロックの中から呼びました。rescheduleInLock を使ってください');
      debugPrint('⚠️ [PreAlarmReschedule] ロックの中から reschedule が呼ばれたため、待たずにそのまま実行します');
      return _reschedule();
    }
    final pending = _pending;
    if (pending != null) {
      debugPrint('⏳ [PreAlarmReschedule] ロック待ちの登録し直しがあるため、その結果を待ちます');
      return pending;
    }
    late final Future<PreAlarmRescheduleResult> future;
    // action はロックを取ってから（future に入れたあとで）走る
    future = PreAlarmLock.run('reschedule', () {
      // 読み始める：ここからあとの呼び出しは、この実行を共有せず次の 1 回にする
      if (identical(_pending, future)) _pending = null;
      return _reschedule();
    });
    _pending = future;
    return future;
  }

  /// N239 2/5：ロックの中から呼ぶ（取り消し → 登録し直しを 1 つのロックで行う呼び出し元用）
  /// ロック待ちの実行とは共有せず、その場で実行する。ロックの外から呼ぶと debug では AssertionError
  static Future<PreAlarmRescheduleResult> rescheduleInLock() {
    assert(PreAlarmLock.isHeldHere, 'PreAlarmRescheduleService.rescheduleInLock はロックの中から呼んでください');
    return _reschedule();
  }

  static Future<PreAlarmRescheduleResult> _reschedule() async {
    final shiftRepository = _shiftRepositoryForTest ?? ShiftRepository();
    final now = DateTime.now();
    final yesterday = DateTime(now.year, now.month, now.day - 1);
    var minutesBefore = 30;
    var selectedAlarmSound = 'default';
    var targets = <({DateTime date, TimeOfDay startTime, DateTime startAt, DateTime preAt})>[];
    // N257 4/5：掃除で残す日（preAt で絞る前の、昨日〜lastDate の出勤日すべて。null なら掃除しない）
    // 鳴る時刻を過ぎたがまだ届いていない pre を、targets に入らないからといって消さないため
    List<DateTime>? keepDates;
    var readFailed = false;
    try {
      final settings = await shiftRepository.getAppSettings('test_user');
      minutesBefore = settings?.alarmTimeBeforeShift ?? 30;
      selectedAlarmSound = settings?.selectedAlarmSound ?? 'default';
      if (minutesBefore > 0) {
        final rows = await shiftRepository.getShiftsForDateRange(yesterday, CalendarRange.lastDate);
        final patterns = await shiftRepository.getAllPatterns();
        targets = preAlarmRescheduleTargets(
          rows,
          patterns,
          dayOffPattern,
          minutesBefore,
          now,
          CalendarRange.lastDate,
        );
        keepDates = [
          for (final shift in confirmAlarmPlan(
            const [],
            shiftMapFromRows(rows, patterns, dayOffPattern),
            yesterday,
            CalendarRange.lastDate,
          ).schedule)
            shift.date,
        ];
      }
    } catch (e) {
      debugPrint('❌ [PreAlarmReschedule] 設定・シフト・パターンを読めませんでした: $e');
      readFailed = true;
    }

    final codes = <String?>[];
    // N257 4/5：読めたとき（分数が 1 以上・D5）だけ、登録する前に掃除する。失敗したら SCHEDULE_FAILED（D6）
    if (!readFailed && keepDates != null) {
      if (!await _cleanUpStalePreAlarms(shiftRepository, keepDates)) codes.add('SCHEDULE_FAILED');
    }
    // N258 3/5：起きて取り消した pre は登録しない（見送りは codes に入れない＝件数にも ⚠️ にも入れない）
    // 記録を読めない・壊れているときは null（今までどおり登録する）。過ぎた記録は消さない（読む側が無視する）
    var skippedByWake = 0;
    if (!readFailed) {
      final wakeCancelled = targets.isEmpty ? null : await _readWakeCancelledPre();
      for (final target in targets) {
        if (isPreCancelledOnWake(wakeCancelled, target.date, target.preAt, now)) {
          debugPrint('⏭️ [PreAlarmReschedule] 起きて取り消した pre のため登録しません（欄 ${target.date}、鳴る ${target.preAt}）');
          skippedByWake++;
          continue;
        }
        try {
          // N180 3/3：pre だけを、実際の開始（startAt）から登録する（確定と同じ）。ID は登録した日
          codes.add(await AlarmService.schedulePreAlarm(
            shiftDate: target.date,
            startAt: target.startAt,
            minutes: minutesBefore,
            selectedAlarmSound: selectedAlarmSound,
          ));
        } catch (e) {
          debugPrint('❌ [PreAlarmReschedule] pre を登録できませんでした (${target.date}): $e');
          codes.add('SCHEDULE_FAILED');
        }
      }
    }
    final result = summarizeRescheduleResults(codes);
    debugPrint('🔔 [PreAlarmReschedule] pre を ${result.count}/${targets.length - skippedByWake}件 登録し直しました'
        '（起床で見送り $skippedByWake件、音: $selectedAlarmSound、エラー: ${result.errorCode}）');
    return (
      count: result.count,
      errorCode: result.errorCode,
      readFailed: readFailed,
      alarmDisabled: minutesBefore <= 0,
    );
  }

  /// N258 3/5：起きて取り消した pre の記録（wakeCancelledPreKey）を読む
  /// 記録がない・壊れている・読めない（例外）→ null（呼び出し元は今までどおり登録する）。例外は外に出さない
  static Future<WakeCancelledPre?> _readWakeCancelledPre() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(wakeCancelledPreKey);
      if (raw == null) return null;
      final memory = decodeWakeCancelledPre(raw);
      if (memory == null) {
        debugPrint('⚠️ [PreAlarmReschedule] 起きて取り消した pre の記録が壊れていたため無視します');
      }
      return memory;
    } catch (e) {
      debugPrint('❌ [PreAlarmReschedule] 起きて取り消した pre の記録を読めませんでした（今までどおり登録します）: $e');
      return null;
    }
  }

  /// N257 4/5：控えにある pre のうち、keepDates に入らない日の分を取り消す
  /// - 控えを読めなかったら（null）何も取り消さない
  /// - D8：取り消す直前にその日のシフトを読み直し、出勤日になっていたら取り消さない（確定と同時に走ったとき、
  ///   確定で入れたばかりの pre を消さないため）。読み直せなかったときも取り消さない
  /// - 1 件失敗しても最後まで続ける
  /// 戻り値 true=全部済んだ（出勤日でのスキップを含む）／ false=控えを読めなかった・取り消せなかった・読み直せなかった
  static Future<bool> _cleanUpStalePreAlarms(ShiftRepository shiftRepository, List<DateTime> keepDates) async {
    final savedIds = await (_savedAlarmIdsForTest ?? AlarmService.savedAlarmIds)();
    if (savedIds == null) {
      debugPrint('⚠️ [PreAlarmReschedule] 控えを読めなかったため、古い pre は取り消しません');
      return false;
    }
    final staleIds = stalePreAlarmIds(savedIds, keepDates);
    var cancelled = 0;
    var skipped = 0;
    var failed = 0;
    for (final id in staleIds) {
      final date = preAlarmDateFromId(id)!;
      final bool isWorkDay;
      try {
        isWorkDay = await _isWorkDayNow(shiftRepository, date);
      } catch (e) {
        debugPrint('❌ [PreAlarmReschedule] $date のシフトを読み直せなかったため、pre（$id）は取り消しません: $e');
        failed++;
        continue;
      }
      if (isWorkDay) {
        debugPrint('⏭️ [PreAlarmReschedule] $date は今は出勤日のため、pre（$id）の取り消しをスキップします');
        skipped++;
        continue;
      }
      try {
        if (await AlarmService.cancelPreAlarm(date)) {
          cancelled++;
        } else {
          failed++;
        }
      } catch (e) {
        debugPrint('❌ [PreAlarmReschedule] pre（$id）を取り消せませんでした: $e');
        failed++;
      }
    }
    debugPrint('🧹 [PreAlarmReschedule] 古い pre の掃除：対象 ${staleIds.length}件 / 取り消し $cancelled件 / '
        'スキップ $skipped件 / 失敗 $failed件');
    return failed == 0;
  }

  /// N257 4/5（D8）：その日のシフトを DB から読み直し、pre を登録する出勤日か（confirmAlarmPlan の schedule と同じ判定）
  /// 読めなければ例外をそのまま外に出す
  static Future<bool> _isWorkDayNow(ShiftRepository shiftRepository, DateTime date) async {
    final rows = await shiftRepository.getShiftsForDateRange(date, date);
    if (rows.isEmpty) return false;
    final patterns = await shiftRepository.getAllPatterns();
    final plan = confirmAlarmPlan(const [], shiftMapFromRows(rows, patterns, dayOffPattern), date, date);
    return plan.schedule.isNotEmpty;
  }
}
