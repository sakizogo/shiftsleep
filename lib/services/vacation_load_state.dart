// N118 3/4 3b：有給設定画面で有給設定を読み込めなかったときの扱い
// N118 3/4 3c＋3d：有給使用画面・有給の統計カードも同じ VacationLoadState を使う
//
// 読み込めるまで（最初の読み込み中・失敗中）は、画面の値を変える・保存する・自動生成する・自動計算に戻す操作を
// 押せなくする。空の入力欄のまま保存して、DB の持ち越し・入社日などを上書きしないため
// 一部だけ読めなかったときも、全体を「読み込めなかった」として扱う（読めた値だけを出さない）
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shiftsleep/models/vacation_model.dart';
import 'package:shiftsleep/repositories/vacation_repository.dart';  // N246
import 'package:shiftsleep/services/vacation_allocation.dart';
import 'package:shiftsleep/services/vacation_days_text.dart';  // N246

/// 有給設定画面・有給使用画面・有給の統計カードの読み込みの状態
/// - loading：最初の読み込み中（保存などのあとの読み直しでは戻さない）
/// - failed：読み込みに失敗した（画面は全体を ❌ と［再読み込み］、カードは「—」と［再読み込み］にする）
/// - loaded：読み込めた（行がなかったときも含む）
enum VacationLoadState { loading, failed, loaded }

/// 画面の値を変える・保存する・自動生成する・自動計算に戻す操作を押せるか
/// （［設定を保存］・［付与スケジュールを自動生成］・［自動計算に戻す］・入社日と初回付与日の選択・入力欄）
bool canEditVacationSettings(VacationLoadState state) =>
    state == VacationLoadState.loaded;

/// ［再読み込み］を押せるか（再読み込み中は押せない）
bool canReloadVacationSettings({required bool reloading}) => !reloading;

/// 読み込めなかったときの画面の 1 行目
const vacationSettingsLoadFailedTitle = '❌ 有給設定を読み込めませんでした';

/// 読み込めなかったときの画面の本文
const vacationSettingsLoadFailedBody =
    '保存されている入社日・持ち越し・初回付与日などを確かめられないため、'
    '読み込めるまで設定の変更・保存・自動生成はできません。［再読み込み］を押してください';

/// 再読み込みの結果の知らせ（color が null なら既定の色）
({String text, Color? color}) vacationSettingsReloadMessage({required bool succeeded}) {
  if (succeeded) {
    return (text: '✅ 有給設定を読み込みました', color: null);
  }
  return (
    text: '⚠️ まだ有給設定を読み込めません。しばらくしてからもう一度お試しください',
    color: Colors.orange,
  );
}

// ========== N118 3/4 3c：有給使用画面 ==========

/// ［使用記録を追加］を出すか・記録の追加と削除・使用日の選択を押せるか（読み込めたときだけ）
bool canAddVacationUsage(VacationLoadState state) => state == VacationLoadState.loaded;

/// 有給使用画面を読み込めなかったときの 1 行目
const vacationUsageLoadFailedTitle = '❌ 有給使用記録を読み込めませんでした';

/// 有給使用画面を読み込めなかったときの本文
const vacationUsageLoadFailedBody =
    '残日数・使用履歴を確かめられないため、読み込めるまで使用記録の追加・削除はできません。'
    '［再読み込み］を押してください';

/// N246：有給使用画面の統計カードの 3 つの文字（付与・うち使用・残り）
/// summary が null（付与が 1 件もない）なら付与・使用は 0.0 として出す。残りは calculateRemainingDays の値
({String granted, String used, String remaining}) vacationUsageStatsTexts({
  required VacationSummary? summary,
  required double remainingDays,
}) {
  return (
    granted: vacationDaysText(summary?.totalGranted ?? 0.0),
    used: vacationDaysText(summary?.totalUsed ?? 0.0),
    remaining: vacationDaysText(remainingDays),
  );
}

/// 有給使用画面の再読み込みの結果の知らせ（color が null なら既定の色）
({String text, Color? color}) vacationUsageReloadMessage({required bool succeeded}) {
  if (succeeded) {
    return (text: '✅ 有給使用記録を読み込みました', color: null);
  }
  return (
    text: '⚠️ まだ有給使用記録を読み込めません。しばらくしてからもう一度お試しください',
    color: Colors.orange,
  );
}

// ========== N118 3/4 3d：有給の統計カード ==========

/// 統計カードを読み込めなかったときの文言（カードの中に［再読み込み］と一緒に出す）
const vacationStatsLoadFailedText = '❌ 有給の統計を読み込めませんでした';

/// 統計カードの日数の表示。読めなかった（null）なら「—」。0 は「0.0日」（失敗と 0 日を分ける）
String vacationStatsDaysText(double? days) =>
    days == null ? '—' : vacationDaysText(days);

/// 内訳の行・消滅予定のカードを出すか（読み込めたときだけ。D4：失敗中は出さない）
bool showVacationStatsDetails(VacationLoadState state) => state == VacationLoadState.loaded;

/// N255：有給消滅予定のカードを出す、失効までの日数（当日を含む。D3）
const int expiringCardDaysThreshold = 90;

/// N255：Map の失効日（年・月・日）・残り・失効までの日数（年・月・日だけで数える。today の時刻は見ない）
/// expiryDate がない・読めない・daysRemaining が数でない・失効日を過ぎている → null
({DateTime expiry, num days, int left})? _expiringInfo(Map<String, dynamic>? next, DateTime today) {
  final dateText = next?['expiryDate'];
  final days = next?['daysRemaining'];
  if (dateText is! String || days is! num) return null;
  final parsed = DateTime.tryParse(dateText);
  if (parsed == null) return null;
  final expiry = DateTime(parsed.year, parsed.month, parsed.day);
  final left = expiry.difference(DateTime(today.year, today.month, today.day)).inDays;
  if (left < 0) return null;
  return (expiry: expiry, days: days, left: left);
}

/// N255：失効日の書き方（2027年9月30日。カードと控えめな 1 行で共通）
String _expiryDateText(DateTime d) => '${d.year}年${d.month}月${d.day}日';

/// N254：有給消滅予定のカードを出すか（消える日数が 0 より大きいときだけ。N89 の expiryDateForWarning とそろえる）
/// N255：失効まで 0〜expiringCardDaysThreshold 日（当日を含む）のときだけ。それより先は nextExpiryNoteText の 1 行
/// next は getNextExpiringAccrual の結果（null は消滅予定なし）。expiryDate・daysRemaining が読めなければ出さない
bool showExpiringCard(Map<String, dynamic>? next, DateTime today) {
  final info = _expiringInfo(next, today);
  return info != null && info.days > 0 && info.left <= expiringCardDaysThreshold;
}

/// N255：有給消滅予定のカードの文言（例：2027年9月30日までに有休6.0日が消滅します（あと 302 日））
/// - 年は Map の expiryDate（'2027-09-30'）から読む。日数は年・月・日だけで数える（today の時刻は見ない）
/// - 失効日の当日は「（本日まで）」（N90 の「本日が有給を使える最後の日です」とそろえる）
/// - expiryDate がない・読めない・daysRemaining が数でない・失効日を過ぎている → null（カードを出さない）
/// - 期間では区切らない（区切るのは showExpiringCard）
String? expiringCardText(Map<String, dynamic>? next, DateTime today) {
  final info = _expiringInfo(next, today);
  if (info == null) return null;
  final untilText = info.left == 0 ? '（本日まで）' : '（あと ${info.left} 日）';
  return '${_expiryDateText(info.expiry)}までに有休${vacationDaysText(info.days)}が消滅します$untilText';
}

/// N255：カードを出さない期間（失効まで expiringCardDaysThreshold 日より先）の控えめな 1 行（D4）
/// 例：次の失効：2028年9月30日に 10.0日（あと 664 日）。残りが 0 以下・読めない・90 日以内なら null
String? nextExpiryNoteText(Map<String, dynamic>? next, DateTime today) {
  final info = _expiringInfo(next, today);
  if (info == null || info.days <= 0 || info.left <= expiringCardDaysThreshold) return null;
  return '次の失効：${_expiryDateText(info.expiry)}に ${vacationDaysText(info.days)}（あと ${info.left} 日）';
}

/// 読んだ値から入力欄に入れる値を作る
/// - hiredDate・annualDaysText：vacation_settings の行があるときだけ。行がなければ null（欄はそのまま）
/// - carriedOverText：行がなくても入れる（P8：空のまま保存して持ち越しを 0 にしない）
///   0 以下か、対象の付与が失効していれば ''（N80：画面を開いただけでは DB に書かない）
/// - carriedOverBaseDate：対象の付与があって有効なあいだだけ（説明に添える）
/// - firstAccrualDateText：行がなくても入れる（P8）。未登録なら null（欄はそのまま）
({
  DateTime? hiredDate,
  String? annualDaysText,
  String carriedOverText,
  DateTime? carriedOverBaseDate,
  String? firstAccrualDateText,
}) vacationFormValues({
  required VacationSettings? settings,
  required double carriedOverDays,
  required CarryOver? carryOver,
  required bool hasCarryOverTarget,
  required bool carryOverExpired,
  required DateTime? firstAccrualDate,
}) {
  return (
    hiredDate: settings?.hiredDate,
    annualDaysText: settings?.annualDays.toString(),
    carriedOverText:
        carriedOverDays > 0 && !carryOverExpired ? _carriedOverFieldText(carriedOverDays) : '',
    carriedOverBaseDate:
        carryOver != null && hasCarryOverTarget && !carryOverExpired ? carryOver.baseDate : null,
    firstAccrualDateText:
        firstAccrualDate == null ? null : DateFormat('yyyy年M月d日').format(firstAccrualDate),
  );
}

/// N253：持ち越しの欄の文字（整数なら「5」、小数なら「2.5」。D3）
/// 0.5 刻みでない昔の値（2.3 など）も丸めずに出す（保存は入口ではじく）
String _carriedOverFieldText(double days) =>
    days.isFinite && days == days.truncateToDouble() ? days.toInt().toString() : days.toString();

/// 有給設定画面に未保存の変更があるか（N165 3b。D2-A：あれば［⚡ 付与スケジュールを自動生成］は合わせ直さない）
/// loaded は読み込んだときの vacationFormValues の結果、current は今の入力欄の値
/// - 入社日：年・月・日で比べる（時刻の違いは無視）。読み込み時に null（行がない）で今も null なら同じ
/// - 付与日数・持ち越し・初回付与日：前後の空白を除いた文字で比べる。読み込み時に null（欄をそのままにした）なら '' とみなす
bool hasUnsavedVacationChanges({
  required ({
    DateTime? hiredDate,
    String? annualDaysText,
    String carriedOverText,
    DateTime? carriedOverBaseDate,
    String? firstAccrualDateText,
  }) loaded,
  required ({
    DateTime? hiredDate,
    String annualDaysText,
    String carriedOverText,
    String firstAccrualDateText,
  }) current,
}) {
  bool sameDate(DateTime? a, DateTime? b) {
    if (a == null || b == null) return a == null && b == null;
    return a.year == b.year && a.month == b.month && a.day == b.day;
  }

  bool sameText(String? a, String b) => (a ?? '').trim() == b.trim();

  return !sameDate(loaded.hiredDate, current.hiredDate) ||
      !sameText(loaded.annualDaysText, current.annualDaysText) ||
      !sameText(loaded.carriedOverText, current.carriedOverText) ||
      !sameText(loaded.firstAccrualDateText, current.firstAccrualDateText);
}
