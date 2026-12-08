// N257 3/5：reschedule で、控え（shiftsleep_native_alarms）にある古い出勤前アラーム（pre）を取り消すための純関数
//
// pre の ID は AlarmService._generateNotificationId と同じ YYYYMMDD1 の 9 桁（main は YYYYMMDD0）
// 控えの ID のうち、pre の形で、今回登録する日（keepDates）に入らないものを取り消す
// main（0 で終わる）・デバッグ用（999999990）・形の合わない ID・正しくない日付の ID には触らない
// 昨日より前の pre（鳴り終わったもの）も取り消す対象に入れる（AlarmManager になければ「対象なし」で控えから消えるだけ）
// DB・アラームには依存しない

/// pre の ID（YYYYMMDD1 の 9 桁）から、その欄の日付を返す
/// 9 桁でない・1 で終わらない・前 8 桁が正しい日付でない（2 月 30 日・13 月・0 日など）なら null
DateTime? preAlarmDateFromId(int id) {
  if (id < 100000000 || id > 999999999) return null;
  if (id % 10 != 1) return null;
  final yyyymmdd = id ~/ 10;
  final year = yyyymmdd ~/ 10000;
  final month = yyyymmdd ~/ 100 % 100;
  final day = yyyymmdd % 100;
  final date = DateTime(year, month, day);
  // DateTime は 2 月 30 日を 3 月 2 日のように繰り上げるので、そのまま戻るかで正しい日付かを確かめる
  if (date.year != year || date.month != month || date.day != day) return null;
  return date;
}

/// 控えの ID（savedIds）のうち、取り消す pre の ID を小さい順・重複なしで返す
/// - pre の形（preAlarmDateFromId が null でない）で、その日が keepDates に入らないもの
/// - keepDates は時刻を捨てて日付だけで比べる
List<int> stalePreAlarmIds(Iterable<int> savedIds, Iterable<DateTime> keepDates) {
  final keep = {for (final date in keepDates) DateTime(date.year, date.month, date.day)};
  final stale = <int>{};
  for (final id in savedIds) {
    final date = preAlarmDateFromId(id);
    if (date != null && !keep.contains(date)) stale.add(id);
  }
  return stale.toList()..sort();
}
