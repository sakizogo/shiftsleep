// N226：有給使用記録の画面で、出勤のシフトがある日に有休（1.0 日）を記録するときの、シフトの置き換え
//
// カレンダーで有休を入れたとき（N78）と同じく、その日のシフトを有休のパターンに置き換え、出勤前アラーム（pre）を取り消す
// 置き換えるかは確認のダイアログで選んでもらう（［やめる］［有休だけ記録する］［置き換える］）
// ここには、確認を出すかの判定と文言だけを置く。DB・アラーム・画面には依存しない
import 'package:shiftsleep/constants/shift_enums.dart';
import 'package:shiftsleep/models/shift_pattern_model.dart';

/// 有休（1.0 日）のパターンの id（DB の初期データ・シフト管理画面の _defaultVacation1Day と同じ）
const String vacationFullPatternId = 'default_vacation_1day';

/// 確認のダイアログで選ばれたこと
enum VacationUsageShiftChoice {
  /// ［やめる］・ダイアログの外を押した：何も記録しない
  cancel,

  /// ［有休だけ記録する］：シフトには触らずに有休だけを記録する（今までの動き。pre は残る）
  recordOnly,

  /// ［置き換える］：シフトを有休のパターンに置き換えて有休を記録し、その日の pre を取り消す
  replace,
}

/// 確認のダイアログを出すか
/// - 1.0 日のときだけ（半休は出勤のシフトと共存させる。N100）
/// - その日のシフトのパターンが出勤（work）のときだけ
///   シフトなし（null）・休日・有休・半休・削除済み（N104。種類は休日）のパターンでは出さない
/// - 出勤のパターンなら、開始時刻がなくても出す（シフトの見た目をカレンダーとそろえるため）
bool shouldAskReplaceWithVacation({
  required double daysUsed,
  required ShiftPatternModel? pattern,
}) {
  if (daysUsed != 1.0 || pattern == null) return false;
  return !pattern.isDeleted && pattern.patternType == ShiftType.work;
}

/// 使用日が今日か（日付だけで比べる）。今日なら文言で出勤前アラームの取り消しにふれる
bool isVacationUsageToday(DateTime usageDate, DateTime now) =>
    usageDate.year == now.year && usageDate.month == now.month && usageDate.day == now.day;

String _monthDay(DateTime date) => '${date.month}/${date.day}';

/// 確認のダイアログのタイトル
const String replaceWithVacationDialogTitle = '出勤のシフトがある日です';

/// 確認のダイアログのボタン
const String replaceWithVacationCancelLabel = 'やめる';
const String replaceWithVacationRecordOnlyLabel = '有休だけ記録する';
const String replaceWithVacationReplaceLabel = '置き換える';

/// 確認のダイアログの本文
/// 今日は出勤前アラームの取り消しにふれる。過去の日は、カレンダーの表示が変わることにふれる
String replaceWithVacationDialogBody(
  DateTime date,
  String patternName, {
  required bool isToday,
}) {
  final head = '${_monthDay(date)} は『$patternName』のシフトが入っています。';
  return isToday
      ? '$headシフトを有休に置き換えて、この日の出勤前アラームを取り消しますか？'
      : '$headシフトを有休に置き換えますか？（カレンダーにも有休と表示されます）';
}

/// 置き換えて有休を記録できたときの文言
String vacationReplacedMessage(DateTime date, {required bool isToday}) =>
    '✅ 有給使用を記録し、${_monthDay(date)} のシフトを有休に置き換えました'
    '${isToday ? '（出勤前アラームを取り消しました）' : ''}';

/// 有休を記録できなかったとき（置き換え・有休だけの記録のどちらも。何も変わっていない）
/// 例外の中身は文言に入れず、debugPrint にだけ出す
const String vacationRecordFailedText = '❌ 有給使用を記録できませんでした。もう一度お試しください';

/// ダイアログを出しているあいだに、その日のシフトが変わっていたとき（何も変えていない）
const String vacationReplaceShiftChangedText =
    '❌ この日のシフトが変わっていたため、記録しませんでした。もう一度記録してください';

/// 置き換えて記録できたが、その日の pre を取り消せなかったとき（✅ のあとに続けて出す）
/// アラームを OFF にすると控えの予約がまとめて取り消され、ON に戻すと出勤日だけが登録し直される
const String vacationReplacePreCancelFailedText =
    '⚠️ 出勤前アラームを取り消せませんでした。設定画面でアラームを OFF にしてから ON に戻してください';
