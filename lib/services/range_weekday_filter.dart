// 範囲指定の曜日の絞り込み（N219）
//
// 開始日〜終了日のうち、選んだ曜日の日だけを返す（土日休みの人が毎月の土日を 1 日ずつ入れなくて済むように）
// - 曜日は DateTime.weekday（1=月 … 7=日）
// - 曜日は「登録する欄の日付」で判定する。0:00〜4:59 開始の勤務を前日の欄に登録する決まり（N180）と同じ考え方で、
//   実際に働き始める日の曜日ではない
// - 祝日は扱わない
// - Flutter に依存しない

/// 曜日のチップに出す文字（月〜日の順。添字 0 が weekday 1）
const List<String> weekdayShortLabels = ['月', '火', '水', '木', '金', '土', '日'];

/// 毎日（月〜日）
const Set<int> everyWeekday = {
  DateTime.monday,
  DateTime.tuesday,
  DateTime.wednesday,
  DateTime.thursday,
  DateTime.friday,
  DateTime.saturday,
  DateTime.sunday,
};

/// 平日（月〜金）
const Set<int> weekdaysMonToFri = {
  DateTime.monday,
  DateTime.tuesday,
  DateTime.wednesday,
  DateTime.thursday,
  DateTime.friday,
};

/// 土日
const Set<int> weekendDays = {DateTime.saturday, DateTime.sunday};

/// 曜日が 1 つも選ばれていないときの説明（［範囲適用］を押せない理由）
const String noWeekdaySelectedHint = '曜日を 1 つ以上選んでください';

/// 期間の中に、選んだ曜日の日が 1 日もないときの知らせ
const String noMatchingWeekdayMessage = '⚠️ 選んだ曜日の日が期間の中にありません';

/// 曜日の読み上げ（「月曜日」など）
String weekdayFullLabel(int weekday) => '${weekdayShortLabels[weekday - 1]}曜日';

/// 開始日〜終了日（両端を含む）のうち、weekdays に入っている曜日の日を古い順に返す
/// - 時刻は捨てて日付だけにする
/// - 開始日が終了日より後なら空（画面では先に止めている）
/// - weekdays が空なら空
List<DateTime> datesInRangeOnWeekdays(DateTime start, DateTime end, Set<int> weekdays) {
  final first = DateTime(start.year, start.month, start.day);
  final last = DateTime(end.year, end.month, end.day);
  if (weekdays.isEmpty || first.isAfter(last)) return const [];
  final result = <DateTime>[];
  // Duration(days: 1) を足すと夏時間のある地域で時刻がずれるので、日を数えて作る
  for (var i = 0;; i++) {
    final date = DateTime(first.year, first.month, first.day + i);
    if (date.isAfter(last)) break;
    if (weekdays.contains(date.weekday)) result.add(date);
  }
  return result;
}
