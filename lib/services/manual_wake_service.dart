import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vibration/vibration.dart';

import 'alarm_service.dart';

/// N4/N10/N11: 手動起床時刻を管理する
/// - 設定画面で起床時刻を選んだとき save()（今夜だけの予約 + 最後に選んだ時刻を保存）
/// - 「この設定を毎日使用する」は setDaily() / isDaily()
/// - 「今から寝る」で getActive() → 今夜だけの予約、なければ毎日設定の時刻を返す
///   （シフト基準と比べて早い方を登録するのは呼び出し側）
/// - 「起きる」で clear() → 今夜だけの予約のみ削除（最後に選んだ時刻と毎日設定は残す）
class ManualWakeService {
  /// 今夜だけの予約（ISO8601 日時）
  static const String activeKey = 'shiftsleep_manual_wake_at';

  /// 最後に選んだ時刻（"HH:mm"、clear() では消さない）
  static const String timeKey = 'shiftsleep_manual_wake_time';

  /// 毎日使用フラグ（bool、clear() では消さない）
  static const String dailyKey = 'shiftsleep_manual_wake_daily';

  /// 指定時刻が次に来る日時（今日のその時刻が過ぎていれば明日）
  static DateTime nextOccurrence(TimeOfDay time, {DateTime? from}) {
    final now = from ?? DateTime.now();
    final today = DateTime(now.year, now.month, now.day, time.hour, time.minute);
    return today.isAfter(now) ? today : today.add(const Duration(days: 1));
  }

  /// 手動起床時刻を保存（今夜だけ有効）
  static Future<void> save(TimeOfDay time) async {
    final target = nextOccurrence(time);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(activeKey, target.toIso8601String());
    await prefs.setString(timeKey, _format(time));
    print('[ManualWake] 💾 手動起床時刻を保存: $target');
  }

  /// 毎日使用フラグを返す（未保存なら false）
  static Future<bool> isDaily() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(dailyKey) ?? false;
  }

  /// 毎日使用フラグを保存（time があれば最後に選んだ時刻も保存）
  static Future<void> setDaily(bool enabled, {TimeOfDay? time}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(dailyKey, enabled);
    if (time != null) {
      await prefs.setString(timeKey, _format(time));
    }
    print('[ManualWake] 🔁 毎日使用: ${enabled ? 'ON' : 'OFF'}');

    // ✅ N17: OFF にしたら毎日設定から登録した予約を消す（今夜だけの予約があれば有効なまま残す）
    if (!enabled) {
      if (prefs.getString(activeKey) == null) {
        print('[ManualWake] 🧹 今夜だけの予約がないため、毎日設定の手動起床アラームをキャンセル');
        await cancelTodayAndTomorrow();
      } else {
        print('[ManualWake] ⏭️ 今夜だけの予約があるため、手動起床アラームはキャンセルしない');
      }
    }
  }

  /// ✅ N17: 今日と明日の手動起床アラーム（main）をキャンセルする
  /// 手動起床は最大24時間先なので、登録日付は今日か明日のどちらか
  /// N19：戻り値 true=両方とも取り消せた
  static Future<bool> cancelTodayAndTomorrow() async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final tomorrow = today.add(const Duration(days: 1));
    final todayCancelled = await AlarmService.cancelMainAlarm(today);
    final tomorrowCancelled = await AlarmService.cancelMainAlarm(tomorrow);
    print('[ManualWake] 🧹 今日と明日の手動起床アラームをキャンセル: ${_formatDate(today)} / ${_formatDate(tomorrow)}');
    return todayCancelled && tomorrowCancelled;
  }

  /// 有効な手動起床時刻を返す
  /// ① 今夜だけの予約が未来ならそれ（過去なら削除）
  /// ② なければ毎日使用 ON かつ最後に選んだ時刻があれば、その次の発生日時
  /// ③ どちらもなければ null
  static Future<DateTime?> getActive() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(activeKey);
    if (saved != null) {
      final target = DateTime.tryParse(saved);
      if (target != null && target.isAfter(DateTime.now())) {
        print('[ManualWake] ✅ 有効な手動起床時刻: $target');
        return target;
      }
      await prefs.remove(activeKey);
      print('[ManualWake] 🗑️ 期限切れの手動起床時刻を削除: $saved');
    }

    final daily = prefs.getBool(dailyKey) ?? false;
    final time = _parse(prefs.getString(timeKey));
    if (daily && time != null) {
      final target = nextOccurrence(time);
      print('[ManualWake] 🔁 毎日設定から手動起床時刻: $target');
      return target;
    }
    return null;
  }

  /// 今夜だけの予約を削除（「起きる」押下時）。最後に選んだ時刻と毎日設定は残す
  static Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(activeKey);
    print('[ManualWake] 🗑️ 手動起床時刻をクリア（毎日設定は残す）');
  }

  static String _format(TimeOfDay time) =>
      '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}';

  static String _formatDate(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  /// "HH:mm" を TimeOfDay に変換（不正値は null）
  static TimeOfDay? _parse(String? value) {
    if (value == null) return null;
    final parts = value.split(':');
    if (parts.length != 2) return null;
    final hour = int.tryParse(parts[0]);
    final minute = int.tryParse(parts[1]);
    if (hour == null || minute == null) return null;
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) return null;
    return TimeOfDay(hour: hour, minute: minute);
  }

  /// 手動起床時刻でアラームを登録し、成功したら1秒バイブ（N19：vibrate が false なら鳴らさない）
  /// 戻り値：エラーメッセージ（成功時は null）
  static Future<String?> scheduleAlarm({
    required DateTime target,
    required int preAlarmMinutes,
    required String selectedAlarmSound,
    bool vibrate = true,
  }) async {
    final shiftDate = DateTime(target.year, target.month, target.day);

    // 起床アラーム（main）だけを取り消してから登録（pre は残す）
    // ✅ N17: 前回が別の日付で登録されていても残らないよう、今日と明日の main を取り消す
    await cancelTodayAndTomorrow();

    final errorCode = await AlarmService.scheduleAlarmForShift(
      shiftDate: shiftDate,
      alarmTime: TimeOfDay(hour: target.hour, minute: target.minute),
      preAlarmEnabled: false,
      preAlarmMinutes: preAlarmMinutes,
      selectedAlarmSound: selectedAlarmSound,
      isManualWake: true,  // ✅ N9: 通知文言を「起床時間です」にする
    );
    print('[ManualWake] 📨 手動起床アラームを登録: $target ※結果は [AlarmService] ログを参照');

    final error = AlarmService.alarmErrorMessage(errorCode);
    if (error == null) {
      // ✅ N20: 過去時刻はスキップされても成功扱い（null）で返るため、バイブの前に確認する
      if (!target.isAfter(DateTime.now())) {
        print('[ManualWake] ⏭️ 起床時刻を過ぎていたためアラーム未登録（バイブなし）: $target');
        return '⚠️ 起床時刻 ${target.hour}:${target.minute.toString().padLeft(2, '0')} を過ぎていたため、アラームを設定できませんでした';
      }
      if (vibrate) await _vibrate();
    }
    return error;
  }

  static Future<void> _vibrate() async {
    try {
      if (await Vibration.hasVibrator()) {
        await Vibration.vibrate(duration: 1000);
        print('[ManualWake] 📳 バイブ（1秒）');
      }
    } catch (e) {
      print('[ManualWake] ⚠️ バイブ失敗: $e');
    }
  }
}