// N257 5/5（N237）：出勤前アラーム（pre）の取り消しの失敗を数え、知らせる文言を決める
//
// AlarmService.cancelPreAlarm は、取り消せない（ネイティブの例外）と false を返す（対象なしは true）
// 戻り値を見ないと ⚠️ が出ないまま pre が残るため、確定・カレンダーでの削除・設定から数える
// 取り消しの関数は引数で受ける（テストで偽物を渡すため）。DB・アラームには直接依存しない

/// dates の日ごとに cancel を呼び、失敗した日数を返す
/// false も例外も失敗として数え、途中で失敗しても最後の日まで続ける
Future<int> cancelPreAlarmsCountingFailures(
  Iterable<DateTime> dates,
  Future<bool> Function(DateTime date) cancel,
) async {
  var failed = 0;
  for (final date in dates) {
    try {
      if (!await cancel(date)) failed++;
    } catch (_) {
      failed++;
    }
  }
  return failed;
}

/// pre を取り消せなかったときの文言（1 日なら日数を出さない。有給使用記録の vacationReplacePreCancelFailedText と同じ）
/// OFF で控えの予約をまとめて取り消し、ON で reschedule（古い pre の掃除を含む）が走るので、OFF → ON を案内する
String preCancelFailedText(int failedDays) {
  const tail = '設定画面でアラームを OFF にしてから ON に戻してください';
  if (failedDays <= 1) return '⚠️ 出勤前アラームを取り消せませんでした。$tail';
  return '⚠️ $failedDays日分の出勤前アラームを取り消せませんでした。$tail';
}
