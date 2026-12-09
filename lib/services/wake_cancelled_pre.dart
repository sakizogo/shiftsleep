// N258 1/5：「起きる」で取り消した出勤前アラーム（pre）を覚えておき、あとの登録し直しで戻さないための純関数
//
// 起きたときは、起きてから 3 時間以内に鳴る起きた日の欄の pre を取り消す（N180 2/3・wake_pre_cancel.dart）
// そのあと reschedule や確定が走ると、DB には出勤があるので同じ pre を登録し直してしまう（N258）
// そこで、取り消した pre の「欄の日付」と「鳴る時刻」の組を覚え、両方が同じ pre だけを登録しない（D1）
// - 鳴る時刻が変わった（シフトの時刻・パターン・分数の変更）ら登録する（D3・D4）
// - 鳴る時刻を過ぎたら覚えたものは意味がないので無視する（消すのは呼び出し元）
// - 鳴る時刻は分まで比べる（秒・ミリ秒は捨てる）
// SharedPreferences・DB・アラームには依存しない（読み書きは呼び出し元。コミット 2 以降）
import 'dart:convert';

/// SharedPreferences のキー（値は encodeWakeCancelledPre の JSON）
const String wakeCancelledPreKey = 'wake_cancelled_pre';

/// 起きて取り消した pre（欄の日付・鳴る時刻）
typedef WakeCancelledPre = ({DateTime date, DateTime preAt});

DateTime _dateOnly(DateTime date) => DateTime(date.year, date.month, date.day);

DateTime _minuteOnly(DateTime time) => DateTime(time.year, time.month, time.day, time.hour, time.minute);

String _dateStr(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

final RegExp _datePattern = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

/// JSON にする：{"date":"YYYY-MM-DD","preAtMs":<ミリ秒>}（date は時刻を捨てる）
String encodeWakeCancelledPre(WakeCancelledPre memory) => jsonEncode({
      'date': _dateStr(memory.date),
      'preAtMs': memory.preAt.millisecondsSinceEpoch,
    });

/// JSON から戻す
/// null・空・壊れた JSON・オブジェクトでない・項目がない・型が違う・正しくない日付（2 月 30 日など）→ null
WakeCancelledPre? decodeWakeCancelledPre(String? raw) {
  if (raw == null || raw.isEmpty) return null;
  final Object? json;
  try {
    json = jsonDecode(raw);
  } on FormatException {
    return null;
  }
  if (json is! Map<String, dynamic>) return null;
  final dateText = json['date'];
  final preAtMs = json['preAtMs'];
  if (dateText is! String || preAtMs is! int) return null;
  final match = _datePattern.firstMatch(dateText);
  if (match == null) return null;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final date = DateTime(year, month, day);
  // DateTime は 2 月 30 日を 3 月 2 日のように繰り上げるので、そのまま戻るかで正しい日付かを確かめる
  if (date.year != year || date.month != month || date.day != day) return null;
  return (date: date, preAt: DateTime.fromMillisecondsSinceEpoch(preAtMs));
}

/// 鳴る時刻を過ぎたか（preAt <= now。ちょうども過ぎたとする）。true なら呼び出し元は覚えたものを消してよい
bool isWakeCancelledPreExpired(WakeCancelledPre memory, DateTime now) => !memory.preAt.isAfter(now);

/// この pre（欄の日付 date・鳴る時刻 preAt）を、起きて取り消したので登録しないか（true=登録しない）
/// memory が null・鳴る時刻を過ぎている・日付が違う・鳴る時刻が（分まで比べて）違う → false（登録する）
/// date は時刻を捨てて比べる
bool isPreCancelledOnWake(WakeCancelledPre? memory, DateTime date, DateTime preAt, DateTime now) {
  if (memory == null || isWakeCancelledPreExpired(memory, now)) return false;
  return _dateOnly(memory.date) == _dateOnly(date) && _minuteOnly(memory.preAt) == _minuteOnly(preAt);
}

/// N258 4/5：確定で、この欄の pre を起きて取り消したので登録しないか（true=登録しない）
/// 鳴る時刻は startAt − minutes（確定の登録・コミット 2・3 と同じ式。startAt は 0:00〜4:59 開始なら翌日）
bool confirmPreSkippedByWake(WakeCancelledPre? memory, DateTime date, DateTime startAt, int minutes, DateTime now) =>
    isPreCancelledOnWake(memory, date, startAt.subtract(Duration(minutes: minutes)), now);
