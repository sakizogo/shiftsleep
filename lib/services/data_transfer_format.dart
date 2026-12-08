// N209 1/5：記録の書き出し・読み込み（機種変更用）のファイルの形（純関数）
//
// - 形式は JSON。中身は format・format_version・app_version・db_version・exported_at・tables・prefs
// - 入れるのは、ここに並べた列とキーだけ（user_id は入れない。読み込むときに test_user で書く）
// - buildTransferJson：DB の行と prefs の値から、書き出す JSON の文字列を作る
// - parseTransferBytes / parseTransferJson：ファイルを確かめる。1 か所でも合わなければファイル全体を断る
//   知らないテーブル・列・キーは使わずに読み飛ばし、名前だけ ignoredNames に入れる（値は入れない）
// - 古い format_version のファイルは、足りない列を既定値で埋める（今は版 1 だけ）
// - 失敗の detail は debugPrint 用（どこが合わなかったかだけ。ファイルの値は入れない）
import 'dart:convert';

import 'package:shiftsleep/services/manual_wake_service.dart';
import 'package:shiftsleep/services/medical_consult_dismiss_store.dart';
import 'package:shiftsleep/services/sleep_plan_settings_service.dart';
import 'package:shiftsleep/services/sleep_style_preference_service.dart';

/// ファイルの format の値
const String transferFormatId = 'shiftsleep-export';

/// このアプリが書き出すファイルの版
const int transferFormatVersion = 1;

/// 書き出すファイルの MIME
const String transferMimeType = 'application/json';

/// 読み込めるファイルの大きさの上限（20MB）
const int transferMaxBytes = 20 * 1024 * 1024;

/// 1 つのテーブルで読み込める行の数の上限
const int transferMaxRowsPerTable = 100000;

/// 読み込むときにそろえる user_id
const String transferUserId = 'test_user';

/// 初めて DB を作ったときに入る default_user のパターンの ID（移さない。読み込むパターンの ID と重なってはいけない）
const List<String> transferReservedPatternIds = [
  'default_off_day',
  'default_vacation_1day',
  'default_vacation_half',
];

/// 列の型
enum TransferColumnType {
  /// String
  text,

  /// int（整数の値の double も受けて int にする）
  integer,

  /// num（REAL の列と、INTEGER の列でも小数が入りうる列）
  number,

  /// num の 0.5 刻み・0 以上（持ち越しの日数。N253）。整数の値は int、それ以外は double にする
  halfDay,
}

/// 移す列
/// - nullable：null を入れてよいか（DB の列が NULL を許すか）
/// - defaultValue：ファイルに列がないときに入れる値（古い版のファイル用）。null なら、nullable の列は null、それ以外は断る
/// - isDateTime：DateTime.tryParse で読めることを確かめる
class TransferColumn {
  final String name;
  final TransferColumnType type;
  final bool nullable;
  final Object? defaultValue;
  final bool isDateTime;

  const TransferColumn.text(this.name, {this.nullable = false, this.defaultValue})
      : type = TransferColumnType.text,
        isDateTime = false;

  const TransferColumn.dateTime(this.name, {this.nullable = false})
      : type = TransferColumnType.text,
        defaultValue = null,
        isDateTime = true;

  const TransferColumn.integer(this.name, {this.nullable = false, this.defaultValue})
      : type = TransferColumnType.integer,
        isDateTime = false;

  const TransferColumn.number(this.name, {this.nullable = false, this.defaultValue})
      : type = TransferColumnType.number,
        isDateTime = false;

  const TransferColumn.halfDay(this.name, {this.nullable = false, this.defaultValue})
      : type = TransferColumnType.halfDay,
        isDateTime = false;
}

/// 移すテーブル（maxRows は 1 行だけのテーブル用。null なら transferMaxRowsPerTable まで）
/// uniqueDayColumn：日付ごとに 1 行のテーブルで、日付（年・月・日）が重ならないことを確かめる列
class TransferTable {
  final String name;
  final List<TransferColumn> columns;
  final int? maxRows;
  final String? uniqueDayColumn;

  const TransferTable(this.name, this.columns, {this.maxRows, this.uniqueDayColumn});

  /// id の列があるか（あれば、テーブルの中で重ならないことを確かめる。null の id は確かめない）
  bool get hasId => columns.any((c) => c.name == 'id');
}

/// 移すテーブルと列（並びは書き出す順）
const List<TransferTable> transferTables = [
  TransferTable('sleep_records', [
    TransferColumn.text('id'),
    TransferColumn.dateTime('sleep_date'),
    TransferColumn.dateTime('sleep_start_time'),
    TransferColumn.integer('sleep_start_auto'),
    TransferColumn.dateTime('sleep_end_time'),
    TransferColumn.integer('sleep_end_auto'),
    TransferColumn.text('wake_up_type'),
    TransferColumn.integer('duration_minutes'),
    TransferColumn.integer('modified_count', defaultValue: 0),
    TransferColumn.dateTime('last_modified_at'),
    TransferColumn.dateTime('can_edit_until'),
    TransferColumn.dateTime('created_at'),
    TransferColumn.dateTime('updated_at'),
    TransferColumn.text('sleep_role', nullable: true, defaultValue: 'primary'),
  ]),
  TransferTable('shift_patterns', [
    TransferColumn.text('id'),
    TransferColumn.text('pattern_name'),
    TransferColumn.text('pattern_type'),
    TransferColumn.text('start_time', nullable: true),
    TransferColumn.text('end_time', nullable: true),
    TransferColumn.integer('color_index', defaultValue: 0),
    TransferColumn.dateTime('created_at'),
    TransferColumn.dateTime('updated_at'),
  ]),
  // シフトを確定する処理（ShiftRepository.shiftRowsForSave）は id を入れない（N113）ので、id は null を許す
  // 代わりに shift_date（日付ごとに 1 行）が重ならないことを確かめる
  TransferTable('shifts', [
    TransferColumn.text('id', nullable: true),
    TransferColumn.dateTime('shift_date'),
    TransferColumn.text('pattern_id'),
    TransferColumn.dateTime('created_at'),
    TransferColumn.dateTime('updated_at'),
  ], uniqueDayColumn: 'shift_date'),
  TransferTable('calendar_events', [
    TransferColumn.text('id'),
    TransferColumn.dateTime('event_date'),
    TransferColumn.text('event_type'),
    TransferColumn.text('event_emoji'),
    TransferColumn.text('event_name', nullable: true),
    TransferColumn.text('notes', nullable: true),
    TransferColumn.dateTime('created_at'),
    TransferColumn.dateTime('updated_at'),
  ]),
  TransferTable('vacation_settings', [
    TransferColumn.dateTime('hired_date'),
    TransferColumn.integer('annual_days'),
    TransferColumn.integer('manual_override', nullable: true, defaultValue: 0),
    TransferColumn.dateTime('last_calculation_date', nullable: true),
    TransferColumn.dateTime('created_at'),
    TransferColumn.dateTime('updated_at'),
  ], maxRows: 1),
  TransferTable('vacation_usage', [
    TransferColumn.text('id'),
    TransferColumn.dateTime('usage_date'),
    TransferColumn.number('days_used'),
    TransferColumn.text('reason', nullable: true),
    TransferColumn.dateTime('created_at'),
    TransferColumn.dateTime('updated_at'),
  ]),
  TransferTable('vacation_accruals', [
    TransferColumn.text('id'),
    TransferColumn.dateTime('accrual_date'),
    TransferColumn.number('days_granted'),  // 列は INTEGER だが、小数の日数は REAL で入る
    TransferColumn.dateTime('expiry_date'),
    TransferColumn.text('notes', nullable: true),
    TransferColumn.integer('is_carried_over', nullable: true, defaultValue: 0),
    TransferColumn.dateTime('created_at'),
    TransferColumn.dateTime('updated_at'),
  ]),
  // is_premium_user と、使っていない name・age・gender・shift_pattern・language は入れない（D5）
  TransferTable('app_settings', [
    TransferColumn.integer('alarm_time_before_shift', defaultValue: 30),
    TransferColumn.text('wake_up_time', nullable: true, defaultValue: '07:00'),
    TransferColumn.text('selected_alarm_sound', nullable: true, defaultValue: 'default'),
    TransferColumn.integer('advice_promo_visible', nullable: true, defaultValue: 1),
    TransferColumn.halfDay('carried_over_days', nullable: true, defaultValue: 0),  // N253：0.5 日単位・0 以上だけ受ける（N249 の整数だけから広げた）
    TransferColumn.dateTime('first_accrual_date', nullable: true),
    TransferColumn.dateTime('carried_over_base_date', nullable: true),
    TransferColumn.dateTime('created_at'),
    TransferColumn.dateTime('updated_at'),
  ], maxRows: 1),
];

/// prefs の値の型
enum TransferPrefType { boolean, integer, string }

/// 移す SharedPreferences のキー
class TransferPref {
  final String key;
  final TransferPrefType type;

  const TransferPref(this.key, this.type);
}

/// 移すキー（DeviceStateReset の「どちらの理由でも残すキー」と同じ）
/// is_alarm_enabled・alarm_volume_percent は公開の定数がないため文字列で書く（device_state_reset.dart と同じ）
const List<TransferPref> transferPrefs = [
  TransferPref('is_alarm_enabled', TransferPrefType.boolean),
  TransferPref('alarm_volume_percent', TransferPrefType.integer),
  TransferPref(ManualWakeService.dailyKey, TransferPrefType.boolean),
  TransferPref(ManualWakeService.timeKey, TransferPrefType.string),
  TransferPref(SleepPlanSettingsService.commuteKey, TransferPrefType.integer),
  TransferPref(SleepPlanSettingsService.prepKey, TransferPrefType.integer),
  TransferPref(SleepPlanSettingsService.overtimeKey, TransferPrefType.string),
  TransferPref(SleepStylePreferenceService.key, TransferPrefType.string),
  TransferPref(medicalConsultDismissedAtKey, TransferPrefType.string),
];

/// テーブルの名前 → 行
typedef TransferRows = Map<String, List<Map<String, Object?>>>;

/// 書き出すファイルの名前（端末の時刻。例：shiftsleep-20261202-0930.json）
String transferFileName(DateTime now) {
  String two(int v) => v.toString().padLeft(2, '0');
  return 'shiftsleep-${now.year}${two(now.month)}${two(now.day)}-${two(now.hour)}${two(now.minute)}.json';
}

/// 書き出す JSON の文字列を作る
/// - tables：DB から読んだ行（ここに並べた列だけを、この順で入れる。user_id などほかの列は入れない）
/// - prefs：キー → 値。ないキー・型の合わない値は null にする（読み込む側で断られないように）
/// - exportedAt は UTC（末尾が Z）で書く。インデントは半角スペース 1 つ
String buildTransferJson({
  required TransferRows tables,
  required Map<String, Object?> prefs,
  required String? appVersion,
  required int dbVersion,
  required DateTime exportedAt,
}) {
  final json = <String, Object?>{
    'format': transferFormatId,
    'format_version': transferFormatVersion,
    'app_version': appVersion,
    'db_version': dbVersion,
    'exported_at': exportedAt.toUtc().toIso8601String(),
    'tables': {
      for (final table in transferTables)
        table.name: [
          for (final row in tables[table.name] ?? const <Map<String, Object?>>[])
            {for (final column in table.columns) column.name: row[column.name]},
        ],
    },
    'prefs': {
      for (final pref in transferPrefs) pref.key: _prefValueOrNull(pref, prefs[pref.key]),
    },
  };
  return const JsonEncoder.withIndent(' ').convert(json);
}

Object? _prefValueOrNull(TransferPref pref, Object? value) {
  switch (pref.type) {
    case TransferPrefType.boolean:
      return value is bool ? value : null;
    case TransferPrefType.integer:
      return value is int ? value : null;
    case TransferPrefType.string:
      return value is String ? value : null;
  }
}

/// ファイルを読み込めなかった理由
enum TransferFileError {
  /// UTF-8 として読めない
  notUtf8,

  /// JSON として読めない
  notJson,

  /// ShiftSleep の記録のファイルではない（format が違う・いちばん外が Map でない）
  notShiftSleep,

  /// format_version が数でない・1 より小さい
  invalidVersion,

  /// format_version が新しい（アプリを更新してから読み込む）
  newerVersion,

  /// 中身が合わない（列がない・型が違う・ID が重なるなど）
  invalidData,

  /// ファイル・行の数が大きすぎる
  tooLarge,
}

/// 壊れている・ShiftSleep の記録でないときの知らせ
const String transferFileBrokenText = '⚠️ このファイルは ShiftSleep の記録ではないか、壊れているため読み込めません';

/// 版が新しいときの知らせ
const String transferFileNewerText = '⚠️ 新しいバージョンのアプリで書き出したファイルです。アプリを更新してから読み込んでください';

/// 大きすぎるときの知らせ
const String transferFileTooLargeText = '⚠️ ファイルが大きすぎるため読み込めません';

/// 理由ごとの知らせ
String transferFileErrorText(TransferFileError error) => switch (error) {
      TransferFileError.newerVersion => transferFileNewerText,
      TransferFileError.tooLarge => transferFileTooLargeText,
      TransferFileError.notUtf8 ||
      TransferFileError.notJson ||
      TransferFileError.notShiftSleep ||
      TransferFileError.invalidVersion ||
      TransferFileError.invalidData =>
        transferFileBrokenText,
    };

/// 確かめ終えたファイルの中身
/// - tables：transferTables のすべてのテーブル（ないテーブルは空）。列は transferTables の列だけ（足りない列は既定値で埋めた）
/// - prefs：transferPrefs のすべてのキー（null は「値なし」。読み込むときはこの端末から消す）
/// - ignoredNames：読み飛ばした知らないテーブル・列・キーの名前（例：tables.foo・sleep_records.bar・prefs.baz）
class TransferPayload {
  final int formatVersion;
  final String? appVersion;
  final int? dbVersion;
  final DateTime? exportedAt;
  final TransferRows tables;
  final Map<String, Object?> prefs;
  final List<String> ignoredNames;

  const TransferPayload({
    required this.formatVersion,
    required this.appVersion,
    required this.dbVersion,
    required this.exportedAt,
    required this.tables,
    required this.prefs,
    required this.ignoredNames,
  });
}

/// ファイルを確かめた結果
sealed class TransferParseResult {
  const TransferParseResult();
}

/// 読み込める
final class TransferParseOk extends TransferParseResult {
  final TransferPayload payload;

  const TransferParseOk(this.payload);
}

/// 読み込めない（detail は debugPrint 用。ファイルの値は入れない）
final class TransferParseFailure extends TransferParseResult {
  final TransferFileError error;
  final String detail;

  const TransferParseFailure(this.error, this.detail);
}

/// 確かめる途中で、合わないところが見つかったら投げる（外には出さない）
class _Reject implements Exception {
  final TransferFileError error;
  final String detail;

  const _Reject(this.error, this.detail);
}

/// ファイルのバイト列を確かめる（大きさ → 先頭の BOM を外す → UTF-8 → JSON の順）
TransferParseResult parseTransferBytes(List<int> bytes) {
  if (bytes.length > transferMaxBytes) {
    return TransferParseFailure(TransferFileError.tooLarge, '${bytes.length} バイト');
  }
  final hasBom = bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF;
  final String text;
  try {
    text = utf8.decode(hasBom ? bytes.sublist(3) : bytes);
  } on FormatException {
    return const TransferParseFailure(TransferFileError.notUtf8, 'UTF-8 として読めません');
  }
  return parseTransferJson(text);
}

/// ファイルの文字列を確かめる
TransferParseResult parseTransferJson(String text) {
  final Object? decoded;
  try {
    decoded = jsonDecode(text);
  } on FormatException {
    return const TransferParseFailure(TransferFileError.notJson, 'JSON として読めません');
  }
  try {
    return TransferParseOk(_parse(decoded));
  } on _Reject catch (r) {
    return TransferParseFailure(r.error, r.detail);
  }
}

TransferPayload _parse(Object? decoded) {
  if (decoded is! Map) throw const _Reject(TransferFileError.notShiftSleep, 'いちばん外が Map ではありません');
  if (decoded['format'] != transferFormatId) {
    throw const _Reject(TransferFileError.notShiftSleep, 'format が違います');
  }
  final version = _asInt(decoded['format_version']);
  if (version == null || version < 1) {
    throw const _Reject(TransferFileError.invalidVersion, 'format_version が読めません');
  }
  if (version > transferFormatVersion) {
    throw _Reject(TransferFileError.newerVersion, 'format_version $version > $transferFormatVersion');
  }
  final json = _upgradeToCurrent(decoded, version);

  final ignored = <String>{};
  final appVersion = json['app_version'];
  final exportedAt = json['exported_at'];
  return TransferPayload(
    formatVersion: version,
    appVersion: appVersion is String ? appVersion : null,
    dbVersion: _asInt(json['db_version']),
    exportedAt: exportedAt is String ? DateTime.tryParse(exportedAt) : null,
    tables: _parseTables(json['tables'], ignored),
    prefs: _parsePrefs(json['prefs'], ignored),
    ignoredNames: ignored.toList()..sort(),
  );
}

/// 古い版のファイルを今の版の形に直す（今は版 1 だけなので、そのまま返す）
/// 列が足りないだけなら、ここで直さなくても _parseRow が既定値で埋める
Map<dynamic, dynamic> _upgradeToCurrent(Map<dynamic, dynamic> json, int version) => json;

TransferRows _parseTables(Object? value, Set<String> ignored) {
  if (value is! Map) throw const _Reject(TransferFileError.invalidData, 'tables が Map ではありません');
  final known = {for (final table in transferTables) table.name};
  for (final name in value.keys) {
    if (!known.contains(name)) ignored.add('tables.$name');
  }
  return {
    for (final table in transferTables) table.name: _parseTable(table, value[table.name], ignored),
  };
}

List<Map<String, Object?>> _parseTable(TransferTable table, Object? value, Set<String> ignored) {
  if (value == null) return [];  // 古い版のファイルにないテーブルは空
  if (value is! List) throw _Reject(TransferFileError.invalidData, '${table.name} が List ではありません');
  if (value.length > transferMaxRowsPerTable) {
    throw _Reject(TransferFileError.tooLarge, '${table.name} が ${value.length} 行');
  }
  final maxRows = table.maxRows;
  if (maxRows != null && value.length > maxRows) {
    throw _Reject(TransferFileError.invalidData, '${table.name} が ${value.length} 行（$maxRows 行まで）');
  }
  final known = {for (final column in table.columns) column.name};
  final ids = <Object?>{};
  final days = <String>{};
  final rows = <Map<String, Object?>>[];
  for (var i = 0; i < value.length; i++) {
    final raw = value[i];
    final where = '${table.name}[$i]';
    if (raw is! Map) throw _Reject(TransferFileError.invalidData, '$where が Map ではありません');
    for (final name in raw.keys) {
      if (!known.contains(name)) ignored.add('${table.name}.$name');
    }
    final row = {for (final column in table.columns) column.name: _parseCell(column, raw, where)};
    if (table.hasId) {
      final id = row['id'];
      // null の id（null を許す列だけ。shifts）は重なりとして扱わない
      if (id != null && !ids.add(id)) throw _Reject(TransferFileError.invalidData, '$where.id が重なっています');
      if (table.name == 'shift_patterns' && transferReservedPatternIds.contains(id)) {
        throw _Reject(TransferFileError.invalidData, '$where.id が default のパターンと重なっています');
      }
    }
    final dayColumn = table.uniqueDayColumn;
    if (dayColumn != null) {
      // 日時として読めることは _parseCell で確かめてある。時刻は捨てて年・月・日だけで比べる（toLocal() は通さない）
      final date = DateTime.parse(row[dayColumn] as String);
      if (!days.add('${date.year}-${date.month}-${date.day}')) {
        throw _Reject(TransferFileError.invalidData, '$where.$dayColumn の日付が重なっています');
      }
    }
    rows.add(row);
  }
  return rows;
}

Object? _parseCell(TransferColumn column, Map<dynamic, dynamic> raw, String where) {
  final at = '$where.${column.name}';
  if (!raw.containsKey(column.name)) {
    if (column.defaultValue != null) return column.defaultValue;
    if (column.nullable) return null;
    throw _Reject(TransferFileError.invalidData, '$at がありません');
  }
  final value = raw[column.name];
  if (value == null) {
    if (column.nullable) return null;
    throw _Reject(TransferFileError.invalidData, '$at が null です');
  }
  switch (column.type) {
    case TransferColumnType.text:
      if (value is! String) throw _Reject(TransferFileError.invalidData, '$at の型が違います');
      if (column.isDateTime && DateTime.tryParse(value) == null) {
        throw _Reject(TransferFileError.invalidData, '$at が日時として読めません');
      }
      return value;
    case TransferColumnType.integer:
      final asInt = _asInt(value);
      if (asInt == null) throw _Reject(TransferFileError.invalidData, '$at の型が違います');
      return asInt;
    case TransferColumnType.number:
      if (value is! num || !value.isFinite) throw _Reject(TransferFileError.invalidData, '$at の型が違います');
      return value;
    case TransferColumnType.halfDay:
      final asHalfDay = _asHalfDay(value);
      if (asHalfDay == null) throw _Reject(TransferFileError.invalidData, '$at が 0.5 日単位・0 以上の数ではありません');
      return asHalfDay;
  }
}

Map<String, Object?> _parsePrefs(Object? value, Set<String> ignored) {
  if (value == null) return {for (final pref in transferPrefs) pref.key: null};  // 古い版のファイルにない
  if (value is! Map) throw const _Reject(TransferFileError.invalidData, 'prefs が Map ではありません');
  final known = {for (final pref in transferPrefs) pref.key};
  for (final key in value.keys) {
    if (!known.contains(key)) ignored.add('prefs.$key');
  }
  return {for (final pref in transferPrefs) pref.key: _parsePref(pref, value[pref.key])};
}

Object? _parsePref(TransferPref pref, Object? value) {
  if (value == null) return null;
  final Object? parsed = switch (pref.type) {
    TransferPrefType.boolean => value is bool ? value : null,
    TransferPrefType.integer => _asInt(value),
    TransferPrefType.string => value is String ? value : null,
  };
  if (parsed == null) throw _Reject(TransferFileError.invalidData, 'prefs.${pref.key} の型が違います');
  return parsed;
}

/// int、または整数の値の double を int にする。それ以外は null
int? _asInt(Object? value) {
  if (value is int) return value;
  if (value is double && value.isFinite && value == value.truncateToDouble()) return value.toInt();
  return null;
}

/// 0 以上で 0.5 刻みの数（N253）。整数の値は int（2.0 → 2）、それ以外は double（2.5）。合わなければ null
num? _asHalfDay(Object? value) {
  if (value is! num || !value.isFinite || value < 0) return null;
  if (value * 2 != (value * 2).roundToDouble()) return null;
  return _asInt(value) ?? value.toDouble();
}

/// 件数（確認のダイアログ・書き出しの知らせ用）
typedef TransferCounts = ({
  int sleepRecords,
  int shifts,
  int shiftPatterns,
  int calendarEvents,
  int vacationUsage,
  int vacationAccruals,
});

/// テーブルの行から件数を数える
TransferCounts transferCountsOf(TransferRows tables) {
  int count(String name) => tables[name]?.length ?? 0;
  return (
    sleepRecords: count('sleep_records'),
    shifts: count('shifts'),
    shiftPatterns: count('shift_patterns'),
    calendarEvents: count('calendar_events'),
    vacationUsage: count('vacation_usage'),
    vacationAccruals: count('vacation_accruals'),
  );
}
