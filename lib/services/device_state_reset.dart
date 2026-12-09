// N222 3/4：端末ごとの状態の片付け（バックアップから戻ったとき・N209 で読み込んだとき）
//
// - 純関数 deviceStateResetPlan：理由ごとに、消すキー・残すキー・目印を消すかを決める
// - DeviceStateReset.run：片付けを行い、知らせの文言を返す（知らせるのは呼び出し元）
//   1. current_sleep_record_id を読む
//   2. キーを消す（消せなかったキーだけ、その起動の中でもう一度消す。それでも残ったら ⚠️ を足して続ける。次の起動には持ち越さない）
//   3. backupRestore なら目印を消す（キーを消し終えた時点。このあとの失敗でも、キーが残っても目印は残さない）
//   4. 進行中の睡眠の記録を消す（N142 の形に合うときだけ）
//   5. アラームを登録し直す（cancelAllSavedAlarms のあと、ON かつ「アラームとリマインダー」が許可されていれば reschedule）
//      N239 5c：5 の全体（全取り消し → ON の確認 → 許可の確認 → 登録し直し）を 1 つの PreAlarmLock の中で行う
//      （全取り消しと登録し直しの間に、確定・reschedule・分数の変更が入ると、それらが登録した pre を
//        取り消したまま残したり、古いシフト・分数で登録し直したりするため）。登録し直しは rescheduleInLock を使う
//      1〜4（キー・目印・記録の片付け）はロックの外
// - 例外は外に出さず debugPrint だけ。文言に $e は入れない
// - prefs・DB・アラーム・許可・目印は DeviceStateResetDeps で差し替えられる（テスト用）
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/material.dart' show Color, Colors, ScaffoldMessengerState, SnackBar, Text;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiftsleep/constants/colors.dart';  // N208
import 'package:shiftsleep/models/sleep_record.dart';
import 'package:shiftsleep/repositories/sleep_repository.dart';
import 'package:shiftsleep/services/alarm_permission.dart';
import 'package:shiftsleep/services/alarm_service.dart';
import 'package:shiftsleep/services/manual_wake_service.dart';
import 'package:shiftsleep/services/medical_consult_dismiss_store.dart';
import 'package:shiftsleep/services/orphan_sleep_record_service.dart';
import 'package:shiftsleep/services/pre_alarm_lock.dart';  // N239 5c
import 'package:shiftsleep/services/pre_alarm_reschedule_service.dart';
import 'package:shiftsleep/services/review_unlock.dart';
import 'package:shiftsleep/services/sleep_plan_settings_service.dart';
import 'package:shiftsleep/services/sleep_preference_service.dart';
import 'package:shiftsleep/services/sleep_style_preference_service.dart';
import 'package:shiftsleep/services/wake_cancelled_pre.dart';  // N258 5/5
import 'package:shiftsleep/services/wake_up_service.dart';

/// 片付けの理由
enum DeviceStateResetReason {
  /// Android の自動バックアップ（Google アカウント・機種変更時の転送）から戻ったとき
  backupRestore,

  /// N209 でファイルから記録を読み込んだとき
  dataImport,
}

/// 理由ごとの片付けの中身
typedef DeviceStateResetPlan = ({List<String> keysToRemove, List<String> keysToKeep, bool clearRestoreMarker});

/// どちらの理由でも消すキー（前の端末・前の状態での途中の状態）
/// 睡眠中の 3 つ・通知の「停止」の時刻・手動起床のその回の予約
const List<String> _inProgressStateKeys = [
  SleepPreferenceService.sleepStartTimeKey,
  SleepPreferenceService.shiftIdKey,
  SleepPreferenceService.currentSleepRecordIdKey,
  WakeUpService.alarmStoppedAtKey,
  ManualWakeService.activeKey,
];

/// backupRestore のときだけ消すキー（今の端末のものなので、dataImport では残す）
/// 許可の説明を出したか・前回の許可の状態・審査用の解放・起きて取り消した pre（N258 5/5）
/// 起きて取り消した pre：前の端末の記録が残ると、新しい端末でその pre だけ登録し直されないため消す。
/// dataImport では今の端末で起きた記録なので残す（読み込みのあとの登録し直しで戻さないため）
const List<String> _deviceOnlyKeys = [
  alarmPermissionIntroShownKey,
  exactAlarmGrantedLastKey,
  reviewUnlockedKey,
  wakeCancelledPreKey,
];

/// どちらの理由でも残すキー（記録・設定として引き継ぐもの）
/// is_alarm_enabled・alarm_volume_percent は公開の定数がないため文字列で書く（settings_screen_latest.dart・alarm_service.dart と同じ）
const List<String> _keysToKeep = [
  'is_alarm_enabled',
  'alarm_volume_percent',
  ManualWakeService.dailyKey,
  ManualWakeService.timeKey,
  SleepPlanSettingsService.commuteKey,
  SleepPlanSettingsService.prepKey,
  SleepPlanSettingsService.overtimeKey,
  SleepStylePreferenceService.key,
  medicalConsultDismissedAtKey,
];

/// 理由ごとに、消すキー・残すキー・目印を消すかを決める
DeviceStateResetPlan deviceStateResetPlan(DeviceStateResetReason reason) {
  switch (reason) {
    case DeviceStateResetReason.backupRestore:
      return (
        keysToRemove: const [..._inProgressStateKeys, ..._deviceOnlyKeys],
        keysToKeep: _keysToKeep,
        clearRestoreMarker: true,
      );
    case DeviceStateResetReason.dataImport:
      return (
        keysToRemove: _inProgressStateKeys,
        keysToKeep: const [..._keysToKeep, ..._deviceOnlyKeys],
        clearRestoreMarker: false,
      );
  }
}

/// アラームの登録し直しの結果
enum DeviceStateAlarmOutcome {
  /// 出勤前アラームを 1 件以上登録し直した
  registered,

  /// 登録するものがなかった（出勤日がない・分数が 0）
  nothingToRegister,

  /// アラームが OFF なので登録し直さなかった
  alarmOff,

  /// 「アラームとリマインダー」が許可されていないので登録し直さなかった（許可されたら N128 が登録し直す）
  notGranted,

  /// 登録し直せなかった（読めなかった・エラー）
  failed,
}

/// 知らせの文言（📦・⚠️）
const String deviceStateRestoredPrefix = '📦 前の端末の記録を引き継ぎました。';
const String deviceStateImportedPrefix = '📦 記録を読み込みました。';
const String deviceStateRegisteredText = '出勤前アラームはこの端末で登録し直しました（睡眠中の状態は引き継いでいません）';
const String deviceStateNothingToRegisterText = '睡眠中の状態は引き継いでいません';
const String deviceStateNotGrantedText = '出勤前アラームは『アラームとリマインダー』を許可すると登録されます';
const String deviceStateAlarmOffText = 'アラームはオフのままです（オンにすると出勤前アラームを登録します）';
const String deviceStateRescheduleFailedText = '⚠️ 出勤前アラームを登録し直せませんでした。設定画面でアラームを確認してください';
const String deviceStateKeysLeftRestoredText = '⚠️ 前の端末の状態を一部片付けられませんでした。睡眠中の表示がおかしいときは［起きる］を押してください';
const String deviceStateKeysLeftImportedText = '⚠️ 読み込む前の状態を一部片付けられませんでした。睡眠中の表示がおかしいときは［起きる］を押してください';

/// 片付けの結果
/// - keysRemoved：消すキーをすべて消せた（もう一度消しても残ったら false。そのときも片付けは続ける）
/// - markerCleared：目印を消せた（backupRestore のときだけ試す。それ以外は false）
/// - recordDeleted：進行中の睡眠の記録を消した
/// - alarmOutcome：アラームの登録し直しの結果
/// - messages：知らせの文言（warning が true ならオレンジ）。空なら知らせない
typedef DeviceStateResetResult = ({
  bool keysRemoved,
  bool markerCleared,
  bool recordDeleted,
  DeviceStateAlarmOutcome alarmOutcome,
  List<({String text, bool warning})> messages,
});

/// 知らせの文言を決める。📦 の 1 本のあとに、キーが残ったら ⚠️、登録し直しに失敗したら ⚠️ を足す
List<({String text, bool warning})> deviceStateResetMessages(
  DeviceStateResetReason reason,
  DeviceStateAlarmOutcome outcome, {
  bool keysLeft = false,
}) {
  final restored = reason == DeviceStateResetReason.backupRestore;
  final prefix = restored ? deviceStateRestoredPrefix : deviceStateImportedPrefix;
  final body = switch (outcome) {
    DeviceStateAlarmOutcome.registered => deviceStateRegisteredText,
    DeviceStateAlarmOutcome.nothingToRegister => deviceStateNothingToRegisterText,
    DeviceStateAlarmOutcome.alarmOff => deviceStateAlarmOffText,
    DeviceStateAlarmOutcome.notGranted => deviceStateNotGrantedText,
    DeviceStateAlarmOutcome.failed => deviceStateNothingToRegisterText,
  };
  return [
    (text: '$prefix$body', warning: false),
    if (keysLeft) (text: restored ? deviceStateKeysLeftRestoredText : deviceStateKeysLeftImportedText, warning: true),
    if (outcome == DeviceStateAlarmOutcome.failed) (text: deviceStateRescheduleFailedText, warning: true),
  ];
}

/// 登録し直しの結果から outcome を決める（読めなかった・エラーは failed。0 件・分が 0 は nothingToRegister）
DeviceStateAlarmOutcome deviceStateAlarmOutcomeOf(PreAlarmRescheduleResult result) {
  if (result.readFailed || result.errorCode != null) return DeviceStateAlarmOutcome.failed;
  if (result.alarmDisabled || result.count == 0) return DeviceStateAlarmOutcome.nothingToRegister;
  return DeviceStateAlarmOutcome.registered;
}

/// 片付けが使う外部（テストでは偽物に差し替える）
class DeviceStateResetDeps {
  final Future<SharedPreferences> Function() prefs;
  final SleepRepository repository;
  final Future<bool> Function() cancelAllSavedAlarms;
  final Future<bool> Function() isAlarmEnabled;
  final Future<bool> Function() isExactAlarmGranted;
  final Future<PreAlarmRescheduleResult> Function() reschedule;
  final Future<bool> Function() clearRestoreMarker;
  final DateTime Function() now;

  const DeviceStateResetDeps({
    required this.prefs,
    required this.repository,
    required this.cancelAllSavedAlarms,
    required this.isAlarmEnabled,
    required this.isExactAlarmGranted,
    required this.reschedule,
    required this.clearRestoreMarker,
    required this.now,
  });

  /// 本物
  factory DeviceStateResetDeps.real() => DeviceStateResetDeps(
        prefs: SharedPreferences.getInstance,
        repository: SleepRepository(),
        cancelAllSavedAlarms: AlarmService.cancelAllSavedAlarms,
        isAlarmEnabled: AlarmService.isAlarmEnabled,
        isExactAlarmGranted: _isExactAlarmGranted,
        reschedule: PreAlarmRescheduleService.rescheduleInLock,  // N239 5c：_reschedule のロックの中で呼ぶ
        clearRestoreMarker: AlarmService.clearRestoreMarker,
        now: DateTime.now,
      );

  /// Android のときだけ確かめる（ほかは許可ありとして扱う）。確かめられなければ許可なし
  static Future<bool> _isExactAlarmGranted() async {
    if (!Platform.isAndroid) return true;
    try {
      return await Permission.scheduleExactAlarm.isGranted;
    } catch (e) {
      debugPrint('❌ [DeviceStateReset] 「アラームとリマインダー」の許可を確かめられなかったため、許可なしにします: $e');
      return false;
    }
  }
}

class DeviceStateReset {
  /// 片付けを行い、結果を返す。例外は外に出さない
  static Future<DeviceStateResetResult> run(
    DeviceStateResetReason reason, {
    DeviceStateResetDeps? deps,  // テストで偽物に差し替える（省略すると本物）
  }) async {
    final d = deps ?? DeviceStateResetDeps.real();
    final plan = deviceStateResetPlan(reason);
    final startedAt = d.now();
    debugPrint('🧹 [DeviceStateReset] 片付けを始めます（${reason.name}）');

    // 1. 進行中の記録の ID を読む（読めなければ null。記録は N142 の片付けに任せる）
    String? currentRecordId;
    try {
      currentRecordId = (await d.prefs()).getString(SleepPreferenceService.currentSleepRecordIdKey);
    } catch (e) {
      debugPrint('❌ [DeviceStateReset] 進行中の記録の ID を読めませんでした: $e');
    }

    // 2. キーを消す。消せなかったキーだけ、その起動の中でもう一度消す（次の起動には持ち越さない）
    var keysLeft = await _removeKeys(d, plan.keysToRemove, skipMissing: true);
    if (keysLeft.isNotEmpty) {
      debugPrint('🔁 [DeviceStateReset] 消せなかったキーをもう一度消します: $keysLeft');
      keysLeft = await _removeKeys(d, keysLeft, skipMissing: false);
    }
    if (keysLeft.isNotEmpty) {
      debugPrint('⚠️ [DeviceStateReset] 消せなかったキーが残りました（片付けは続けます）: $keysLeft');
    }

    // 3. キーを消し終えたので目印を消す（キーが残っても、このあとの失敗でも目印は残さない）
    var markerCleared = false;
    if (plan.clearRestoreMarker) {
      try {
        markerCleared = await d.clearRestoreMarker();
      } catch (e) {
        debugPrint('❌ [DeviceStateReset] 目印を消せませんでした: $e');
      }
      if (!markerCleared) debugPrint('⚠️ [DeviceStateReset] 目印を消せませんでした（次の起動でもう一度片付けることになります）');
    }

    // 4. 進行中の睡眠の記録を消す（N142 の形に合うときだけ）
    final recordDeleted = await _deleteInProgressRecord(d.repository, currentRecordId, startedAt);

    // 5. アラームを登録し直す
    final alarmOutcome = await _reschedule(d);

    debugPrint('✅ [DeviceStateReset] 片付け完了（目印 $markerCleared、記録 $recordDeleted、アラーム ${alarmOutcome.name}）');
    return (
      keysRemoved: keysLeft.isEmpty,
      markerCleared: markerCleared,
      recordDeleted: recordDeleted,
      alarmOutcome: alarmOutcome,
      messages: deviceStateResetMessages(reason, alarmOutcome, keysLeft: keysLeft.isNotEmpty),
    );
  }

  /// キーを消し、消せなかったキーを返す
  /// prefs を開けなければ、渡したキーをすべて返す。1 つのキーの例外で、ほかのキーを止めない
  /// skipMissing：ないキーは消せたものとして飛ばす（1 回目だけ）。SharedPreferences.remove は
  /// 端末のファイルに書く前に手元の控えから消すので、もう一度消すときは控えにないキーも必ず消しにいく
  static Future<List<String>> _removeKeys(
    DeviceStateResetDeps d,
    List<String> keys, {
    required bool skipMissing,
  }) async {
    final SharedPreferences prefs;
    try {
      prefs = await d.prefs();
    } catch (e) {
      debugPrint('❌ [DeviceStateReset] SharedPreferences を開けませんでした: $e');
      return List.of(keys);
    }
    final left = <String>[];
    for (final key in keys) {
      try {
        if (skipMissing && !prefs.containsKey(key)) continue;
        if (!await prefs.remove(key)) {
          left.add(key);
          debugPrint('❌ [DeviceStateReset] キーを消せませんでした: $key');
        }
      } catch (e) {
        left.add(key);
        debugPrint('❌ [DeviceStateReset] キーを消すときに失敗しました: $key: $e');
      }
    }
    return left;
  }

  /// 進行中の睡眠の記録を消す。消したら true。合わない・なかった・失敗は false（失敗は N142 の片付けが次の起動で拾う）
  static Future<bool> _deleteInProgressRecord(SleepRepository repository, String? recordId, DateTime startedAt) async {
    if (recordId == null) return false;
    try {
      final SleepRecord? record = await repository.getSleepRecordById(recordId);
      if (record == null) {
        debugPrint('ℹ️ [DeviceStateReset] 進行中の記録はありませんでした: $recordId');
        return false;
      }
      final isInProgress = isOrphanSleepRecord(
        record,
        appStartedAt: startedAt,
        currentStartTimesMs: const {},
        currentRecordIds: const {},
      );
      if (!isInProgress) {
        debugPrint('ℹ️ [DeviceStateReset] 進行中の記録の形ではないため残します: $recordId');
        return false;
      }
      await repository.deleteSleepRecord(recordId);
      debugPrint('🗑️ [DeviceStateReset] 進行中の睡眠の記録を消しました: $recordId');
      return true;
    } catch (e) {
      debugPrint('❌ [DeviceStateReset] 進行中の記録を消せませんでした（次の起動で N142 の片付けが拾います）: $e');
      return false;
    }
  }

  /// 控えを取り消してから、ON かつ許可ありなら出勤前アラームを登録し直す
  /// N239 5c：全体を 1 つの PreAlarmLock の中で行う（前の処理が終わるまで待つ）。ロックの中の例外も failed
  static Future<DeviceStateAlarmOutcome> _reschedule(DeviceStateResetDeps d) async {
    try {
      return await PreAlarmLock.run('deviceStateReset', () async {
        if (!await d.cancelAllSavedAlarms()) {
          debugPrint('⚠️ [DeviceStateReset] 控えの予約を全部は取り消せませんでした（登録し直しは続けます）');
        }
        if (!await d.isAlarmEnabled()) return DeviceStateAlarmOutcome.alarmOff;
        if (!await d.isExactAlarmGranted()) return DeviceStateAlarmOutcome.notGranted;
        return deviceStateAlarmOutcomeOf(await d.reschedule());
      });
    } catch (e) {
      debugPrint('❌ [DeviceStateReset] アラームを登録し直せませんでした: $e');
      return DeviceStateAlarmOutcome.failed;
    }
  }
}

/// N222 4/4：起動時に、バックアップから戻った目印があれば片付けて、知らせの文言を返す
/// 目印がなければ何もしない（空を返す）。何が起きても例外は外に出さず空を返す（起動は止めない）
/// takeMarker・run はテストで偽物に差し替える（省略すると本物）
Future<List<({String text, bool warning})>> runDeviceStateResetIfRestored({
  Future<bool> Function()? takeMarker,
  Future<DeviceStateResetResult> Function()? run,
}) async {
  try {
    final hasMarker = await (takeMarker ?? AlarmService.takeRestoreMarker)();
    if (!hasMarker) return const [];
    final result = await (run ?? () => DeviceStateReset.run(DeviceStateResetReason.backupRestore))();
    return result.messages;
  } catch (e) {
    debugPrint('❌ [DeviceStateReset] 起動時の片付けに失敗しました（起動は続けます）: $e');
    return const [];
  }
}

/// N222 4/4：知らせの SnackBar の色と表示時間（warning はオレンジ、それ以外は ✅ と同じ緑。どちらも 6 秒）
({Color color, Duration duration}) deviceStateResetSnackBarStyle(bool warning) => warning
    ? (color: Colors.orange, duration: const Duration(seconds: 6))
    : (color: AppColors.successGreen, duration: const Duration(seconds: 6));  // N208

/// N222 4/4：知らせを順番に SnackBar で出す（前を消さずに続けて出す）
void showDeviceStateResetMessages(
  ScaffoldMessengerState messenger,
  List<({String text, bool warning})> messages,
) {
  for (final message in messages) {
    final style = deviceStateResetSnackBarStyle(message.warning);
    messenger.showSnackBar(
      SnackBar(
        content: Text(message.text),
        backgroundColor: style.color,
        duration: style.duration,
      ),
    );
  }
}
