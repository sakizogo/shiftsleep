// 起床アラームを決めて登録する（N19）
//
// 「今から寝る」と、睡眠中の起床時刻の変更・「設定を保存」から呼ぶ
// 判定は wake_alarm_choice.dart の純粋な関数。知らせるのは呼び出し元（wakeAlarmMessages）
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiftsleep/models/app_settings.dart';
import 'package:shiftsleep/models/shift_pattern_model.dart';
import 'package:shiftsleep/repositories/shift_repository.dart';
import 'package:shiftsleep/services/alarm_service.dart';
import 'package:shiftsleep/services/manual_wake_service.dart';
import 'package:shiftsleep/services/next_shift.dart';
import 'package:shiftsleep/services/wake_alarm_choice.dart';
import 'package:shiftsleep/services/wake_cancelled_pre.dart';  // N258 2/5

class WakeAlarmRegistrationService {
  static ShiftRepository _shiftRepository = ShiftRepository();

  /// テストで偽物の DB に差し替える
  @visibleForTesting
  static set shiftRepositoryForTest(ShiftRepository repository) => _shiftRepository = repository;

  /// 手動起床と今日のシフトから登録するアラームを決めて登録する
  /// - アラームが OFF なら何もしない
  /// - 手動起床がなければ main には触らない
  /// - pre だけのときは、pre を登録できてから古い main を取り消す（失敗しても 0 本にしないため）
  /// - 登録の失敗は結果で返す。手動起床の読み込みの例外だけは呼び出し元に投げる
  /// vibrateOnMain：main を登録できたら 1 秒バイブ（「今から寝る」だけ）
  /// settingsReadFailed：settings は読めなかったときの既定値（N118 2b：手動起床があれば必ず main も登録する）
  static Future<WakeAlarmRegistrationResult> register({
    required DateTime now,
    required AppSettings settings,
    required bool vibrateOnMain,
    bool settingsReadFailed = false,
  }) async {
    // N258 2/5（D2）：眠るので、起きて取り消した pre の記録を消す（N19 の保険の pre を、あとの登録し直しでも残すため）
    // 呼ばれるのは睡眠中だけ（「今から寝る」・睡眠中の設定の保存・毎日の切り替え）。OFF の確認より前に消す
    // 「今から寝る」はアラームが OFF だとここを通らないので、SleepButton でも先に消す
    await forgetWakeCancelledPre();
    final manualWakeAt = await ManualWakeService.getActive();

    if (!await AlarmService.isAlarmEnabled()) {
      debugPrint('🔕 [WakeAlarmRegistration] アラームOFFのため登録しません');
      return WakeAlarmRegistrationResult(
        now: now,
        plan: WakeAlarmPlan.none,
        manualWakeAt: manualWakeAt,
        alarmDisabled: true,
        settingsReadFailed: settingsReadFailed,
      );
    }

    final minutesBefore = settings.alarmTimeBeforeShift;
    final read = await _readTodayPattern(now, minutesBefore);
    final preAlarmAt = todayPreAlarmAt(now: now, minutesBefore: minutesBefore, pattern: read.pattern);
    final plan = planWakeAlarms(
      manualWakeAt: manualWakeAt,
      shiftPreAlarmAt: preAlarmAt,
      keepMain: settingsReadFailed,
    );
    debugPrint('⏰ [WakeAlarmRegistration] $plan（手動: $manualWakeAt、出勤前: $preAlarmAt）');

    String? mainError;
    if (plan.includesMain) {
      try {
        mainError = await ManualWakeService.scheduleAlarm(
          target: manualWakeAt!,
          preAlarmMinutes: minutesBefore,
          selectedAlarmSound: settings.selectedAlarmSound,
          vibrate: vibrateOnMain,
        );
      } catch (e) {
        debugPrint('❌ [WakeAlarmRegistration] main を登録できませんでした: $e');
        mainError = _unexpectedErrorText;
      }
    }

    String? preError;
    if (plan.includesPre) {
      try {
        // N180 3/3：pre だけを、今日の欄の実際の開始（0:00〜4:59 開始は翌日）から登録する。ID は今日の欄
        final today = DateTime(now.year, now.month, now.day);
        final errorCode = await AlarmService.schedulePreAlarm(
          shiftDate: today,
          startAt: shiftStartDateTime(today, read.pattern!.startTime!),
          minutes: minutesBefore,
          selectedAlarmSound: settings.selectedAlarmSound,
        );
        preError = AlarmService.alarmErrorMessage(errorCode);
      } catch (e) {
        debugPrint('❌ [WakeAlarmRegistration] pre を登録できませんでした: $e');
        preError = _unexpectedErrorText;
      }
    }

    if (plan == WakeAlarmPlan.preOnly && manualWakeAt != null && preError == null) {
      try {
        await ManualWakeService.cancelTodayAndTomorrow();
      } catch (e) {
        // 古い main が残っても早く鳴るだけで、pre は登録できているので知らせない
        debugPrint('❌ [WakeAlarmRegistration] 古い main を取り消せませんでした: $e');
      }
    }

    return WakeAlarmRegistrationResult(
      now: now,
      plan: plan,
      manualWakeAt: manualWakeAt,
      preAlarmAt: preAlarmAt,
      minutesBefore: minutesBefore,
      mainError: mainError,
      preError: preError,
      shiftsReadFailed: read.failed,
      settingsReadFailed: settingsReadFailed,
      patternMissing: read.missing,
      todayWorkStartAt: todayWorkStartAt(now: now, pattern: read.pattern),
    );
  }

  /// N258 2/5：起きて取り消した pre の記録（wakeCancelledPreKey）を消す（眠るとき。D2）
  /// register の最初と、「今から寝る」（SleepButton。アラームの ON / OFF にかかわらず）から呼ぶ
  /// 記録がなければ何もしない。消せなくても（false・例外）例外は投げない（debugPrint だけ）
  static Future<void> forgetWakeCancelledPre() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!prefs.containsKey(wakeCancelledPreKey)) return;
      if (await prefs.remove(wakeCancelledPreKey)) {
        debugPrint('🧹 [WakeAlarmRegistration] 起きて取り消した pre の記録を消しました');
      } else {
        debugPrint('⚠️ [WakeAlarmRegistration] 起きて取り消した pre の記録を消せませんでした（false）');
      }
    } catch (e) {
      debugPrint('❌ [WakeAlarmRegistration] 起きて取り消した pre の記録を消せませんでした: $e');
    }
  }

  /// 今日のシフトのパターンを読む。シフトなし・休日 → pattern が null
  /// 読めなかったら failed（呼び出し元で「シフトなし」として進め、知らせる）
  /// N118 2b：行はあるのにパターンが見つからない（削除済み）→ missing（pre なしで進め、知らせる）
  /// 出勤前アラームが無効（0）なら、シフトは読まない
  static Future<({ShiftPatternModel? pattern, bool failed, bool missing})> _readTodayPattern(
      DateTime now, int minutesBefore) async {
    if (minutesBefore <= 0) return (pattern: null, failed: false, missing: false);
    try {
      final today = DateTime(now.year, now.month, now.day);
      final rows = await _shiftRepository.getShiftsForDateRange(today, today);
      if (rows.isEmpty) return (pattern: null, failed: false, missing: false);

      final patternId = rows.first['pattern_id'] as String;
      if (patternId == 'default_dayoff') return (pattern: null, failed: false, missing: false);

      final pattern = await _shiftRepository.getPatternById(patternId);
      if (pattern == null) {
        debugPrint('⚠️ [WakeAlarmRegistration] 今日のシフトのパターンが見つかりません（削除済み）: $patternId');
      }
      return (pattern: pattern, failed: false, missing: pattern == null);
    } catch (e) {
      debugPrint('❌ [WakeAlarmRegistration] 今日のシフトを読めませんでした: $e');
      return (pattern: null, failed: true, missing: false);
    }
  }

  static const String _unexpectedErrorText =
      '⚠️ 起床アラームを登録できませんでした。『起きる』→『今から寝る』をやり直してください';
}
