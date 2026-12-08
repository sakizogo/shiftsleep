// N209 1/5：記録の書き出し・読み込みのファイルの形（純関数）のテスト
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart' show TimeOfDay;
import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/constants/shift_enums.dart';
import 'package:shiftsleep/database/database_helper.dart';
import 'package:shiftsleep/models/app_settings.dart';
import 'package:shiftsleep/models/shift_pattern_model.dart';
import 'package:shiftsleep/models/sleep_record.dart';
import 'package:shiftsleep/models/vacation_model.dart';
import 'package:shiftsleep/repositories/shift_repository.dart';
import 'package:shiftsleep/services/data_transfer_format.dart';
import 'package:shiftsleep/services/device_state_reset.dart';
import 'package:uuid/uuid.dart';

const _t = '2026-12-01T09:10:00.000';

/// DB から読んだ形の行（user_id などファイルに入れない列も混ぜる）
TransferRows _dbRows() => {
      'sleep_records': [
        {
          'id': 's1', 'user_id': 'test_user', 'sleep_date': '2026-12-01T00:00:00.000',
          'sleep_start_time': _t, 'sleep_start_auto': 1, 'sleep_end_time': '2026-12-01T15:40:00.000',
          'sleep_end_auto': 0, 'wake_up_type': 'alarm', 'duration_minutes': 390, 'modified_count': 2,
          'last_modified_at': _t, 'can_edit_until': _t, 'created_at': _t, 'updated_at': _t, 'sleep_role': 'primary',
        },
      ],
      'shift_patterns': [
        {
          'id': 'p1', 'user_id': 'test_user', 'pattern_name': '日勤', 'pattern_type': 'day',
          'start_time': '08:30', 'end_time': '17:30', 'color_index': 1, 'created_at': _t, 'updated_at': _t,
        },
      ],
      'shifts': [
        {'id': 'h1', 'user_id': 'test_user', 'shift_date': '2026-12-01', 'pattern_id': 'p1', 'created_at': _t, 'updated_at': _t},
        {'id': 'h2', 'user_id': 'test_user', 'shift_date': '2026-12-02', 'pattern_id': 'default_off_day', 'created_at': _t, 'updated_at': _t},
      ],
      'calendar_events': [
        {
          'id': 'e1', 'user_id': 'test_user', 'event_date': '2026-12-25', 'event_type': 'payday',
          'event_emoji': '💰', 'event_name': null, 'notes': 'メモ', 'created_at': _t, 'updated_at': _t,
        },
      ],
      'vacation_settings': [
        {
          'user_id': 'test_user', 'hired_date': '2024-04-01T00:00:00.000', 'annual_days': 10,
          'manual_override': 0, 'last_calculation_date': null, 'created_at': _t, 'updated_at': _t,
        },
      ],
      'vacation_usage': [
        {'id': 'u1', 'user_id': 'test_user', 'usage_date': '2026-11-01T00:00:00.000', 'days_used': 0.5, 'reason': null, 'created_at': _t, 'updated_at': _t},
      ],
      'vacation_accruals': [
        {
          'id': 'a1', 'user_id': 'test_user', 'accrual_date': '2024-10-01T00:00:00.000', 'days_granted': 10,
          'expiry_date': '2026-09-30T23:59:59.999', 'notes': '自動生成：初回', 'is_carried_over': 0,
          'created_at': _t, 'updated_at': _t,
        },
      ],
      'app_settings': [
        {
          'user_id': 'test_user', 'name': null, 'age': null, 'gender': null, 'shift_pattern': null, 'language': 'ja',
          'alarm_time_before_shift': 45, 'wake_up_time': '06:30', 'selected_alarm_sound': 'bell',
          'advice_promo_visible': 0, 'is_premium_user': 1, 'carried_over_days': 3,
          'first_accrual_date': '2024-10-01T00:00:00.000', 'carried_over_base_date': null,
          'created_at': _t, 'updated_at': _t,
        },
      ],
    };

Map<String, Object?> _prefs() => {
      'is_alarm_enabled': false,
      'alarm_volume_percent': 80,
      'shiftsleep_manual_wake_daily': true,
      'shiftsleep_manual_wake_time': '06:30',
      'shiftsleep_commute_minutes': 40,
      'shiftsleep_overtime_minutes': '{"p1":60}',
      'shiftsleep_sleep_style_preference': 'auto',
      'shiftsleep_medical_consult_dismissed_at': _t,
      // 移さないキー
      'sleep_start_time_ms': 123,
      'shiftsleep_review_unlocked': true,
    };

String _export({TransferRows? tables, Map<String, Object?>? prefs}) => buildTransferJson(
      tables: tables ?? _dbRows(),
      prefs: prefs ?? _prefs(),
      appVersion: '1.0.0+4',
      dbVersion: 19,
      exportedAt: DateTime.utc(2026, 12, 2, 0, 30),
    );

/// 書き出した JSON を Map にして、書き換えてから確かめる
TransferParseResult _parseEdited(void Function(Map<String, dynamic> json) edit) {
  final json = jsonDecode(_export()) as Map<String, dynamic>;
  edit(json);
  return parseTransferJson(jsonEncode(json));
}

Map<String, dynamic> _row(Map<String, dynamic> json, String table, [int index = 0]) =>
    ((json['tables'] as Map)[table] as List)[index] as Map<String, dynamic>;

TransferPayload _ok(TransferParseResult result) {
  if (result is TransferParseFailure) fail('読み込めませんでした: ${result.error} ${result.detail}');
  return (result as TransferParseOk).payload;
}

TransferFileError _error(TransferParseResult result) {
  if (result is TransferParseOk) fail('読み込めてしまいました');
  return (result as TransferParseFailure).error;
}

void main() {
  group('定数', () {
    test('DatabaseHelper.dbVersion は 19', () {
      expect(DatabaseHelper.dbVersion, 19);
    });

    test('移すキーは DeviceStateReset の「どちらの理由でも残すキー」と同じ', () {
      final keep = deviceStateResetPlan(DeviceStateResetReason.backupRestore).keysToKeep;
      expect(transferPrefs.map((p) => p.key).toSet(), keep.toSet());
      expect(transferPrefs.length, keep.length);
    });

    test('移すキーに、睡眠中の状態・許可・審査用の解放は入らない', () {
      final keys = transferPrefs.map((p) => p.key).toSet();
      final removed = deviceStateResetPlan(DeviceStateResetReason.backupRestore).keysToRemove;
      expect(keys.intersection(removed.toSet()), isEmpty);
    });

    test('app_settings に is_premium_user と使っていない 5 列は入らない', () {
      final columns = transferTables.firstWhere((t) => t.name == 'app_settings').columns.map((c) => c.name);
      for (final name in ['is_premium_user', 'name', 'age', 'gender', 'shift_pattern', 'language', 'user_id']) {
        expect(columns, isNot(contains(name)));
      }
    });

    test('どのテーブルにも user_id の列は入らない・alarm_configs は移さない', () {
      for (final table in transferTables) {
        expect(table.columns.map((c) => c.name), isNot(contains('user_id')), reason: table.name);
      }
      expect(transferTables.map((t) => t.name), isNot(contains('alarm_configs')));
    });
  });

  group('transferFileName', () {
    test('月・日・時・分は 2 桁', () {
      expect(transferFileName(DateTime(2026, 1, 2, 3, 4)), 'shiftsleep-20260102-0304.json');
      expect(transferFileName(DateTime(2026, 12, 31, 23, 59)), 'shiftsleep-20261231-2359.json');
    });
  });

  group('buildTransferJson', () {
    test('外側の項目', () {
      final json = jsonDecode(_export()) as Map<String, dynamic>;
      expect(json['format'], 'shiftsleep-export');
      expect(json['format_version'], 1);
      expect(json['app_version'], '1.0.0+4');
      expect(json['db_version'], 19);
      expect(json['exported_at'], '2026-12-02T00:30:00.000Z');
    });

    test('exported_at は UTC で書く', () {
      final local = DateTime(2026, 12, 2, 9, 30);
      final json = jsonDecode(buildTransferJson(
        tables: const {}, prefs: const {}, appVersion: null, dbVersion: 19, exportedAt: local,
      )) as Map<String, dynamic>;
      expect(json['exported_at'], local.toUtc().toIso8601String());
      expect((json['exported_at'] as String).endsWith('Z'), isTrue);
    });

    test('インデントは半角スペース 1 つ', () {
      expect(_export(), contains('\n "format": "shiftsleep-export"'));
    });

    test('テーブルは決めた順にすべて入り、ないテーブルは空', () {
      final json = jsonDecode(buildTransferJson(
        tables: const {}, prefs: const {}, appVersion: null, dbVersion: 19, exportedAt: DateTime.utc(2026),
      )) as Map<String, dynamic>;
      final tables = json['tables'] as Map<String, dynamic>;
      expect(tables.keys.toList(), transferTables.map((t) => t.name).toList());
      expect(tables.values.every((rows) => (rows as List).isEmpty), isTrue);
    });

    test('許可した列だけを、決めた順で入れる（user_id・is_premium_user・name などは入れない）', () {
      final json = jsonDecode(_export()) as Map<String, dynamic>;
      for (final table in transferTables) {
        for (final row in (json['tables'] as Map)[table.name] as List) {
          expect((row as Map).keys.toList(), table.columns.map((c) => c.name).toList(), reason: table.name);
        }
      }
      expect(_export(), isNot(contains('is_premium_user')));
      expect(_export(), isNot(contains('user_id')));
    });

    test('prefs は 9 つのキーすべて。値がないキーは null・移さないキーは入れない', () {
      final prefs = (jsonDecode(_export()) as Map)['prefs'] as Map<String, dynamic>;
      expect(prefs.keys.toList(), transferPrefs.map((p) => p.key).toList());
      expect(prefs['shiftsleep_prep_minutes'], isNull);
      expect(prefs['alarm_volume_percent'], 80);
      expect(prefs.containsKey('sleep_start_time_ms'), isFalse);
      expect(prefs.containsKey('shiftsleep_review_unlocked'), isFalse);
    });

    test('prefs の型が合わない値は null にする', () {
      final prefs = (jsonDecode(_export(prefs: {
        'is_alarm_enabled': 'true',
        'alarm_volume_percent': '80',
        'shiftsleep_manual_wake_time': 630,
      })) as Map)['prefs'] as Map<String, dynamic>;
      expect(prefs['is_alarm_enabled'], isNull);
      expect(prefs['alarm_volume_percent'], isNull);
      expect(prefs['shiftsleep_manual_wake_time'], isNull);
    });
  });

  group('往復（書き出す → 確かめる）', () {
    test('書き出した中身がそのまま読み込める', () {
      final payload = _ok(parseTransferBytes(utf8.encode(_export())));
      expect(payload.formatVersion, 1);
      expect(payload.appVersion, '1.0.0+4');
      expect(payload.dbVersion, 19);
      expect(payload.exportedAt, DateTime.utc(2026, 12, 2, 0, 30));
      expect(payload.ignoredNames, isEmpty);
      final source = _dbRows();
      for (final table in transferTables) {
        final expected = [
          for (final row in source[table.name]!) {for (final c in table.columns) c.name: row[c.name]},
        ];
        expect(payload.tables[table.name], expected, reason: table.name);
      }
      expect(payload.prefs, {
        for (final pref in transferPrefs) pref.key: _prefs()[pref.key],
      });
    });

    test('持ち越し 2.5 日を書き出して読み込むと、2.5 のまま戻る（N253）', () {
      final rows = _dbRows();
      rows['app_settings']![0]['carried_over_days'] = 2.5;
      final payload = _ok(parseTransferBytes(utf8.encode(_export(tables: rows))));
      expect(payload.tables['app_settings']![0]['carried_over_days'], 2.5);
      expect(payload.tables['app_settings']![0]['carried_over_days'], isA<double>());
    });

    test('日本語と絵文字が崩れない', () {
      final payload = _ok(parseTransferBytes(utf8.encode(_export())));
      expect(payload.tables['shift_patterns']![0]['pattern_name'], '日勤');
      expect(payload.tables['calendar_events']![0]['event_emoji'], '💰');
    });
  });

  group('parseTransferBytes', () {
    test('先頭の BOM は外して読む', () {
      final bytes = [0xEF, 0xBB, 0xBF, ...utf8.encode(_export())];
      expect(_ok(parseTransferBytes(bytes)).tables['sleep_records'], hasLength(1));
    });

    test('UTF-8 として読めなければ notUtf8', () {
      expect(_error(parseTransferBytes([0x7B, 0xFF, 0xFE, 0x7D])), TransferFileError.notUtf8);
    });

    test('20MB を超えれば tooLarge', () {
      expect(_error(parseTransferBytes(Uint8List(transferMaxBytes + 1))), TransferFileError.tooLarge);
    });
  });

  group('parseTransferJson：ファイル全体', () {
    test('JSON として読めなければ notJson', () {
      expect(_error(parseTransferJson('{"format":"shiftsleep-export","tables":')), TransferFileError.notJson);
      expect(_error(parseTransferJson('')), TransferFileError.notJson);
    });

    test('いちばん外が Map でなければ notShiftSleep', () {
      expect(_error(parseTransferJson('[]')), TransferFileError.notShiftSleep);
      expect(_error(parseTransferJson('"text"')), TransferFileError.notShiftSleep);
    });

    test('format が違えば notShiftSleep', () {
      expect(_error(_parseEdited((j) => j['format'] = 'other-app')), TransferFileError.notShiftSleep);
      expect(_error(_parseEdited((j) => j.remove('format'))), TransferFileError.notShiftSleep);
    });

    test('format_version が数でない・1 より小さければ invalidVersion', () {
      expect(_error(_parseEdited((j) => j['format_version'] = '1')), TransferFileError.invalidVersion);
      expect(_error(_parseEdited((j) => j['format_version'] = 0)), TransferFileError.invalidVersion);
      expect(_error(_parseEdited((j) => j['format_version'] = 1.5)), TransferFileError.invalidVersion);
      expect(_error(_parseEdited((j) => j.remove('format_version'))), TransferFileError.invalidVersion);
    });

    test('format_version が新しければ newerVersion', () {
      expect(_error(_parseEdited((j) => j['format_version'] = 2)), TransferFileError.newerVersion);
      expect(_error(_parseEdited((j) => j['format_version'] = 99)), TransferFileError.newerVersion);
    });

    test('format_version 1.0 は 1 として読む', () {
      expect(_ok(_parseEdited((j) => j['format_version'] = 1.0)).formatVersion, 1);
    });

    test('app_version・db_version・exported_at が読めなくても断らない（null にする）', () {
      final payload = _ok(_parseEdited((j) {
        j['app_version'] = 4;
        j['db_version'] = 'x';
        j['exported_at'] = 'yesterday';
      }));
      expect(payload.appVersion, isNull);
      expect(payload.dbVersion, isNull);
      expect(payload.exportedAt, isNull);
    });

    test('db_version が今より新しくても、format_version が同じなら読む', () {
      expect(_ok(_parseEdited((j) => j['db_version'] = 25)).dbVersion, 25);
    });

    test('tables が Map でなければ invalidData', () {
      expect(_error(_parseEdited((j) => j['tables'] = [])), TransferFileError.invalidData);
      expect(_error(_parseEdited((j) => j.remove('tables'))), TransferFileError.invalidData);
    });

    test('ファイルにないテーブルは空にする', () {
      final payload = _ok(_parseEdited((j) => (j['tables'] as Map).remove('calendar_events')));
      expect(payload.tables['calendar_events'], isEmpty);
      expect(payload.tables.keys.toList(), transferTables.map((t) => t.name).toList());
    });

    test('テーブルが List でなければ invalidData・行が Map でなければ invalidData', () {
      expect(_error(_parseEdited((j) => (j['tables'] as Map)['shifts'] = {})), TransferFileError.invalidData);
      expect(_error(_parseEdited((j) => (j['tables'] as Map)['shifts'] = [1])), TransferFileError.invalidData);
    });

    test('1 つのテーブルが 100,000 行を超えれば tooLarge', () {
      final result = parseTransferJson(jsonEncode({
        'format': transferFormatId,
        'format_version': 1,
        'tables': {'shifts': List.filled(transferMaxRowsPerTable + 1, <String, Object?>{})},
      }));
      expect(_error(result), TransferFileError.tooLarge);
    });

    test('vacation_settings・app_settings が 2 行なら invalidData', () {
      expect(
        _error(_parseEdited((j) => ((j['tables'] as Map)['app_settings'] as List).add(_row(j, 'app_settings')))),
        TransferFileError.invalidData,
      );
      expect(
        _error(_parseEdited((j) => ((j['tables'] as Map)['vacation_settings'] as List).add(_row(j, 'vacation_settings')))),
        TransferFileError.invalidData,
      );
    });

    test('vacation_settings・app_settings が 0 行でも読める', () {
      final payload = _ok(_parseEdited((j) {
        (j['tables'] as Map)['app_settings'] = [];
        (j['tables'] as Map)['vacation_settings'] = [];
      }));
      expect(payload.tables['app_settings'], isEmpty);
      expect(payload.tables['vacation_settings'], isEmpty);
    });
  });

  group('parseTransferJson：列', () {
    test('必ずある列がない・null なら invalidData', () {
      expect(_error(_parseEdited((j) => _row(j, 'sleep_records').remove('duration_minutes'))), TransferFileError.invalidData);
      expect(_error(_parseEdited((j) => _row(j, 'sleep_records')['duration_minutes'] = null)), TransferFileError.invalidData);
      expect(_error(_parseEdited((j) => _row(j, 'calendar_events').remove('id'))), TransferFileError.invalidData);
      expect(_error(_parseEdited((j) => _row(j, 'app_settings').remove('created_at'))), TransferFileError.invalidData);
    });

    test('既定値のある列がなければ既定値で埋める（古い版のファイル）', () {
      final payload = _ok(_parseEdited((j) {
        _row(j, 'sleep_records')
          ..remove('sleep_role')
          ..remove('modified_count');
        _row(j, 'vacation_accruals').remove('is_carried_over');
        _row(j, 'app_settings')
          ..remove('alarm_time_before_shift')
          ..remove('wake_up_time')
          ..remove('selected_alarm_sound')
          ..remove('advice_promo_visible')
          ..remove('carried_over_days');
      }));
      expect(payload.tables['sleep_records']![0]['sleep_role'], 'primary');
      expect(payload.tables['sleep_records']![0]['modified_count'], 0);
      expect(payload.tables['vacation_accruals']![0]['is_carried_over'], 0);
      final settings = payload.tables['app_settings']![0];
      expect(settings['alarm_time_before_shift'], 30);
      expect(settings['wake_up_time'], '07:00');
      expect(settings['selected_alarm_sound'], 'default');
      expect(settings['advice_promo_visible'], 1);
      expect(settings['carried_over_days'], 0);
    });

    test('null を許す列は、なければ null・null ならそのまま', () {
      final payload = _ok(_parseEdited((j) {
        _row(j, 'calendar_events').remove('notes');
        _row(j, 'app_settings').remove('carried_over_base_date');
        _row(j, 'sleep_records')['sleep_role'] = null;
      }));
      expect(payload.tables['calendar_events']![0]['notes'], isNull);
      expect(payload.tables['calendar_events']![0].containsKey('notes'), isTrue);
      expect(payload.tables['app_settings']![0]['carried_over_base_date'], isNull);
      expect(payload.tables['sleep_records']![0]['sleep_role'], isNull);
    });

    test('文字の列に数が入っていれば invalidData', () {
      expect(_error(_parseEdited((j) => _row(j, 'shift_patterns')['pattern_name'] = 1)), TransferFileError.invalidData);
    });

    test('整数の列：整数の値の double は int にする・小数・文字・bool は invalidData', () {
      final payload = _ok(_parseEdited((j) => _row(j, 'sleep_records')['duration_minutes'] = 390.0));
      expect(payload.tables['sleep_records']![0]['duration_minutes'], isA<int>());
      expect(payload.tables['sleep_records']![0]['duration_minutes'], 390);
      expect(_error(_parseEdited((j) => _row(j, 'sleep_records')['duration_minutes'] = 390.5)), TransferFileError.invalidData);
      expect(_error(_parseEdited((j) => _row(j, 'sleep_records')['duration_minutes'] = '390')), TransferFileError.invalidData);
      expect(_error(_parseEdited((j) => _row(j, 'sleep_records')['sleep_start_auto'] = true)), TransferFileError.invalidData);
    });

    test('数の列：int も小数も受ける・文字は invalidData', () {
      final payload = _ok(_parseEdited((j) {
        _row(j, 'vacation_usage')['days_used'] = 1;
        _row(j, 'vacation_accruals')['days_granted'] = 10.5;
      }));
      expect(payload.tables['vacation_usage']![0]['days_used'], 1);
      expect(payload.tables['vacation_accruals']![0]['days_granted'], 10.5);
      expect(_error(_parseEdited((j) => _row(j, 'vacation_usage')['days_used'] = '0.5')), TransferFileError.invalidData);
    });

    test('N253：carried_over_days は 0.5 日単位の列（2.5・2.0・3 は受け、2.3・-0.5 などは invalidData）', () {
      Object? carriedOver(Object? value) => _ok(_parseEdited((j) => _row(j, 'app_settings')['carried_over_days'] = value))
          .tables['app_settings']![0]['carried_over_days'];
      expect(carriedOver(2.5), 2.5);
      expect(carriedOver(2.5), isA<double>());
      expect(carriedOver(2.0), 2);
      expect(carriedOver(2.0), isA<int>());
      expect(carriedOver(3), 3);
      expect(carriedOver(3), isA<int>());
      expect(carriedOver(0.5), 0.5);
      expect(carriedOver(0), 0);
      for (final value in <Object>[2.3, 2.25, -0.5, -1, '2.5', true]) {
        expect(
          _error(_parseEdited((j) => _row(j, 'app_settings')['carried_over_days'] = value)),
          TransferFileError.invalidData,
          reason: '$value',
        );
      }
    });

    test('N253：carried_over_days を 0.5 日単位にしても、days_granted・days_used はこれまでどおり（D7）', () {
      final payload = _ok(_parseEdited((j) {
        _row(j, 'vacation_accruals')['days_granted'] = 10.5;
        _row(j, 'app_settings')['carried_over_days'] = 2.5;
      }));
      expect(payload.tables['vacation_accruals']![0]['days_granted'], 10.5);
      expect(payload.tables['app_settings']![0]['carried_over_days'], 2.5);
      // number のままなので、0.5 刻みでない値も今までどおり受ける
      final odd = _ok(_parseEdited((j) {
        _row(j, 'vacation_accruals')['days_granted'] = 10.3;
        _row(j, 'vacation_usage')['days_used'] = 0.3;
      }));
      expect(odd.tables['vacation_accruals']![0]['days_granted'], 10.3);
      expect(odd.tables['vacation_usage']![0]['days_used'], 0.3);
    });

    test('日時の列が読めなければ invalidData（日付だけの形は読める）', () {
      expect(_error(_parseEdited((j) => _row(j, 'sleep_records')['sleep_start_time'] = '昨日')), TransferFileError.invalidData);
      expect(_error(_parseEdited((j) => _row(j, 'shifts')['shift_date'] = '12/01')), TransferFileError.invalidData);
      expect(_ok(_parseEdited((j) => _row(j, 'shifts')['shift_date'] = '2026-12-31')).tables['shifts']![0]['shift_date'], '2026-12-31');
    });

    test('時刻だけの列（パターンの開始・終了）は日時として確かめない', () {
      final payload = _ok(_parseEdited((j) => _row(j, 'shift_patterns')['start_time'] = '22:00'));
      expect(payload.tables['shift_patterns']![0]['start_time'], '22:00');
    });

    test('id がテーブルの中で重なれば invalidData（別のテーブルとは重なってよい）', () {
      expect(_error(_parseEdited((j) => _row(j, 'shifts', 1)['id'] = 'h1')), TransferFileError.invalidData);
      final payload = _ok(_parseEdited((j) => _row(j, 'shifts')['id'] = 's1'));
      expect(payload.tables['shifts']![0]['id'], 's1');
    });

    test('パターンの id が default のパターンと重なれば invalidData', () {
      for (final id in transferReservedPatternIds) {
        expect(_error(_parseEdited((j) => _row(j, 'shift_patterns')['id'] = id)), TransferFileError.invalidData, reason: id);
      }
    });

    test('シフトの pattern_id が default のパターンを指していても読める（パターンが見つからない行も断らない）', () {
      final payload = _ok(_parseEdited((j) => _row(j, 'shifts')['pattern_id'] = 'deleted_pattern'));
      expect(payload.tables['shifts']![0]['pattern_id'], 'deleted_pattern');
      expect(payload.tables['shifts']![1]['pattern_id'], 'default_off_day');
    });

    test('ファイルの user_id は読み飛ばす（行に入れない）', () {
      final payload = _ok(_parseEdited((j) => _row(j, 'sleep_records')['user_id'] = 'other_user'));
      expect(payload.tables['sleep_records']![0].containsKey('user_id'), isFalse);
      expect(payload.ignoredNames, ['sleep_records.user_id']);
    });
  });

  group('parseTransferJson：知らないもの', () {
    test('知らないテーブル・列・キーは読み飛ばし、名前だけ残す（同じ名前は 1 つ）', () {
      final payload = _ok(_parseEdited((j) {
        (j['tables'] as Map)['alarm_configs'] = [{'id': 'x'}];
        _row(j, 'shifts')['memo'] = 'a';
        _row(j, 'shifts', 1)['memo'] = 'b';
        (j['prefs'] as Map)['future_key'] = 1;
        j['future_top'] = true;
      }));
      expect(payload.ignoredNames, ['prefs.future_key', 'shifts.memo', 'tables.alarm_configs']);
      expect(payload.tables.containsKey('alarm_configs'), isFalse);
      expect(payload.tables['shifts']![0].containsKey('memo'), isFalse);
      expect(payload.prefs.containsKey('future_key'), isFalse);
    });

    test('ignoredNames に値は入らない', () {
      final payload = _ok(_parseEdited((j) => _row(j, 'shifts')['secret'] = 'ひみつの値'));
      expect(payload.ignoredNames.join(), isNot(contains('ひみつの値')));
    });
  });

  group('parseTransferJson：prefs', () {
    test('prefs がなければ、すべてのキーを null にする', () {
      final payload = _ok(_parseEdited((j) => j.remove('prefs')));
      expect(payload.prefs.keys.toList(), transferPrefs.map((p) => p.key).toList());
      expect(payload.prefs.values.every((v) => v == null), isTrue);
    });

    test('ファイルにないキーは null にする', () {
      final payload = _ok(_parseEdited((j) => (j['prefs'] as Map).remove('alarm_volume_percent')));
      expect(payload.prefs.containsKey('alarm_volume_percent'), isTrue);
      expect(payload.prefs['alarm_volume_percent'], isNull);
    });

    test('prefs が Map でなければ invalidData', () {
      expect(_error(_parseEdited((j) => j['prefs'] = [])), TransferFileError.invalidData);
    });

    test('型が違えば invalidData', () {
      expect(_error(_parseEdited((j) => (j['prefs'] as Map)['is_alarm_enabled'] = 1)), TransferFileError.invalidData);
      expect(_error(_parseEdited((j) => (j['prefs'] as Map)['alarm_volume_percent'] = '80')), TransferFileError.invalidData);
      expect(_error(_parseEdited((j) => (j['prefs'] as Map)['shiftsleep_manual_wake_time'] = 630)), TransferFileError.invalidData);
    });

    test('整数のキーは、整数の値の double を int にする', () {
      final payload = _ok(_parseEdited((j) => (j['prefs'] as Map)['alarm_volume_percent'] = 80.0));
      expect(payload.prefs['alarm_volume_percent'], isA<int>());
      expect(payload.prefs['alarm_volume_percent'], 80);
    });
  });

  group('transferFileErrorText', () {
    test('版が新しい・大きすぎる・それ以外（壊れている）', () {
      expect(transferFileErrorText(TransferFileError.newerVersion), transferFileNewerText);
      expect(transferFileNewerText, contains('アプリを更新してから読み込んでください'));
      expect(transferFileErrorText(TransferFileError.tooLarge), transferFileTooLargeText);
      for (final error in [
        TransferFileError.notUtf8,
        TransferFileError.notJson,
        TransferFileError.notShiftSleep,
        TransferFileError.invalidVersion,
        TransferFileError.invalidData,
      ]) {
        expect(transferFileErrorText(error), transferFileBrokenText, reason: error.name);
      }
    });

    test('知らせはどれも ⚠️ で始まる', () {
      for (final error in TransferFileError.values) {
        expect(transferFileErrorText(error).startsWith('⚠️'), isTrue, reason: error.name);
      }
    });
  });

  group('shifts の id と日付', () {
    /// shifts の行を差し替える（id・shift_date の組）
    TransferParseResult parseShifts(List<(Object?, String)> shifts) => _parseEdited((j) {
          (j['tables'] as Map)['shifts'] = [
            for (final (id, date) in shifts)
              {'id': id, 'shift_date': date, 'pattern_id': 'p1', 'created_at': _t, 'updated_at': _t},
          ];
        });

    test('shifts の id が null の行がいくつあっても読める（null のまま）', () {
      final payload = _ok(parseShifts([(null, '2026-12-01'), (null, '2026-12-02'), (null, '2026-12-03')]));
      expect(payload.tables['shifts']!.map((r) => r['id']), [null, null, null]);
      expect(payload.tables['shifts']!.map((r) => r['shift_date']), ['2026-12-01', '2026-12-02', '2026-12-03']);
    });

    test('shifts の id の列がない行も null として読む', () {
      final payload = _ok(_parseEdited((j) => _row(j, 'shifts').remove('id')));
      expect(payload.tables['shifts']![0].containsKey('id'), isTrue);
      expect(payload.tables['shifts']![0]['id'], isNull);
    });

    test('shifts の id が null の行を書き出しても null のまま往復する', () {
      final rows = _dbRows();
      for (final row in rows['shifts']!) {
        row['id'] = null;
      }
      final json = jsonDecode(_export(tables: rows)) as Map<String, dynamic>;
      expect(((json['tables'] as Map)['shifts'] as List).map((r) => (r as Map)['id']), [null, null]);
      final payload = _ok(parseTransferJson(jsonEncode(json)));
      expect(payload.tables['shifts']!.map((r) => r['id']), [null, null]);
    });

    test('shifts の null でない id の重なりは、null の行があっても断る', () {
      expect(_error(parseShifts([(null, '2026-12-01'), ('x', '2026-12-02'), ('x', '2026-12-03')])), TransferFileError.invalidData);
    });

    test('shifts の id が文字でも null でもなければ invalidData', () {
      expect(_error(parseShifts([(1, '2026-12-01')])), TransferFileError.invalidData);
    });

    test('ほかのテーブルの id が null なら、今までどおり invalidData', () {
      for (final table in ['sleep_records', 'shift_patterns', 'calendar_events', 'vacation_usage', 'vacation_accruals']) {
        expect(_error(_parseEdited((j) => _row(j, table)['id'] = null)), TransferFileError.invalidData, reason: table);
        expect(_error(_parseEdited((j) => _row(j, table).remove('id'))), TransferFileError.invalidData, reason: table);
      }
    });

    test('shifts の shift_date が重なれば invalidData（id が null でも）', () {
      expect(_error(parseShifts([(null, '2026-12-01'), (null, '2026-12-01')])), TransferFileError.invalidData);
      expect(_error(parseShifts([('a', '2026-12-01'), ('b', '2026-12-01')])), TransferFileError.invalidData);
    });

    test('shifts の shift_date は時刻を捨てて比べる（時刻つきの形でも同じ日なら invalidData）', () {
      expect(_error(parseShifts([(null, '2026-12-01'), (null, '2026-12-01T00:00:00.000')])), TransferFileError.invalidData);
      expect(_error(parseShifts([(null, '2026-12-01T08:00:00.000'), (null, '2026-12-01T20:00:00.000')])), TransferFileError.invalidData);
    });

    test('shifts の日付が違えば読める（月末・年をまたいでも）', () {
      final payload = _ok(parseShifts([(null, '2026-12-31'), (null, '2027-01-01'), (null, '2027-12-31')]));
      expect(payload.tables['shifts'], hasLength(3));
    });

    test('日付の重なりは shifts だけで確かめる（同じ日の予定は 2 件あってよい）', () {
      final payload = _ok(_parseEdited((j) {
        final events = (j['tables'] as Map)['calendar_events'] as List;
        events.add({...(events.first as Map), 'id': 'e2'});
      }));
      expect(payload.tables['calendar_events'], hasLength(2));
    });
  });

  group('アプリが実際に保存する形から作った行で往復する', () {
    final now = DateTime(2026, 12, 2, 4, 25);
    final nowText = now.toIso8601String();
    final pattern = ShiftPatternModel(
      id: '1764600000000',
      patternName: '日勤',
      patternType: ShiftType.work,
      startTime: const TimeOfDay(hour: 8, minute: 30),
      endTime: const TimeOfDay(hour: 17, minute: 30),
      colorIndex: 1,
    );
    final dayOff = ShiftPatternModel(id: 'default_off_day', patternName: '休日', patternType: ShiftType.dayOff, colorIndex: 2);

    /// INSERT で入れる Map（各リポジトリ・モデルの作り方のまま）
    Map<String, List<Map<String, Object?>>> insertedRows() => {
          // SleepRepository.insertSleepRecord（record.toMap()）
          'sleep_records': [
            SleepRecord(
              id: const Uuid().v4(),
              userId: 'test_user',
              sleepDate: DateTime(2026, 12, 1),
              sleepStartTime: DateTime(2026, 12, 1, 9, 10),
              sleepStartAuto: true,
              sleepEndTime: DateTime(2026, 12, 1, 15, 40),
              sleepEndAuto: false,
              wakeUpType: 'alarm_dismiss',
              durationMinutes: 390,
              lastModifiedAt: now,
              canEditUntil: now.add(const Duration(days: 7)),
              createdAt: now,
              updatedAt: now,
              sleepRole: SleepRole.supplementary,
            ).toMap(),
          ],
          // ShiftRepository.createPattern の Map（shift_repository.dart の insert と同じ形）
          'shift_patterns': [
            {
              'id': pattern.id,
              'user_id': 'test_user',
              'pattern_name': pattern.patternName,
              'pattern_type': 'work',
              'start_time': '08:30',
              'end_time': '17:30',
              'color_index': pattern.colorIndex,
              'created_at': nowText,
              'updated_at': nowText,
            },
          ],
          // ShiftRepository.replaceAllShifts（shiftRowsForSave。id は入れない・N113）
          'shifts': ShiftRepository.shiftRowsForSave({
            DateTime(2026, 12, 1): pattern,
            DateTime(2026, 12, 2): dayOff,
            DateTime(2026, 12, 3): ShiftPatternModel.deleted('1700000000000'),
          }, nowText),
          // ShiftRepository.createCalendarEvent の Map（shift_repository.dart の insert と同じ形）
          'calendar_events': [
            {
              'id': const Uuid().v4(),
              'user_id': 'test_user',
              'event_date': '2026-12-25',
              'event_type': 'salary',
              'event_emoji': '💰',
              'event_name': null,
              'notes': null,
              'created_at': nowText,
              'updated_at': nowText,
            },
          ],
          // VacationRepository の vacation_settings の保存（settings.toMap()）
          'vacation_settings': [
            VacationSettings(
              userId: 'test_user',
              hiredDate: DateTime(2024, 4, 1),
              annualDays: 10,
              createdAt: now,
              updatedAt: now,
            ).toMap(),
          ],
          // VacationRepository.recordVacationUsage・applyVacationChanges（VacationUsage.create().toMap()）
          'vacation_usage': [
            VacationUsage.create(userId: 'test_user', usageDate: DateTime(2026, 11, 1), daysUsed: 0.5, reason: null).toMap(),
          ],
          // VacationRepository._insertAccrual（VacationAccrual.create().toMap()。days_granted は double）
          'vacation_accruals': [
            VacationAccrual.create(userId: 'test_user', accrualDate: DateTime(2024, 10, 1), daysGranted: 10, notes: '自動生成：初回').toMap(),
          ],
          // AppSettings.defaultRow（app_settings の行がないときに入れる行）
          'app_settings': [AppSettings.defaultRow('test_user', now)],
        };

    /// INSERT で入れていない列の DB の既定値（ほかは null）
    const dbDefaults = <String, Map<String, Object?>>{
      'vacation_accruals': {'is_carried_over': 0},
      'app_settings': {'carried_over_days': 0},
    };

    /// DB から読んだ形にする（移す列すべてを持ち、INSERT で入れていない列は DB の既定値か null）
    TransferRows asDbRows(Map<String, List<Map<String, Object?>>> inserted) => {
          for (final table in transferTables)
            table.name: [
              for (final row in inserted[table.name]!)
                {
                  ...row,
                  for (final column in table.columns)
                    if (!row.containsKey(column.name)) column.name: dbDefaults[table.name]?[column.name],
                },
            ],
        };

    test('書き出して確かめると通り、中身もそのまま戻る', () {
      final dbRows = asDbRows(insertedRows());
      final payload = _ok(parseTransferBytes(utf8.encode(_export(tables: dbRows))));
      for (final table in transferTables) {
        final expected = [
          for (final row in dbRows[table.name]!) {for (final c in table.columns) c.name: row[c.name]},
        ];
        expect(payload.tables[table.name], expected, reason: table.name);
      }
    });

    test('shifts は id が null のまま 3 行・日付ごとに 1 行', () {
      final payload = _ok(parseTransferBytes(utf8.encode(_export(tables: asDbRows(insertedRows())))));
      final shifts = payload.tables['shifts']!;
      expect(shifts.map((r) => r['id']), [null, null, null]);
      expect(shifts.map((r) => r['shift_date']), ['2026-12-01', '2026-12-02', '2026-12-03']);
      expect(shifts.map((r) => r['pattern_id']), ['1764600000000', 'default_off_day', '1700000000000']);
    });

    test('ほかのテーブルは id がある（アプリが必ず入れている）', () {
      final payload = _ok(parseTransferBytes(utf8.encode(_export(tables: asDbRows(insertedRows())))));
      for (final table in ['sleep_records', 'shift_patterns', 'calendar_events', 'vacation_usage', 'vacation_accruals']) {
        expect(payload.tables[table]!.every((r) => r['id'] is String && (r['id'] as String).isNotEmpty), isTrue, reason: table);
      }
    });

    test('days_granted（double の 10.0）と既定値の列（is_carried_over・carried_over_days）も読める', () {
      final payload = _ok(parseTransferBytes(utf8.encode(_export(tables: asDbRows(insertedRows())))));
      expect(payload.tables['vacation_accruals']!.single['days_granted'], 10);
      expect(payload.tables['vacation_accruals']!.single['is_carried_over'], 0);
      expect(payload.tables['app_settings']!.single['carried_over_days'], 0);
      expect(payload.tables['app_settings']!.single['first_accrual_date'], isNull);
    });
  });

  group('transferCountsOf', () {
    test('テーブルごとの行の数', () {
      expect(transferCountsOf(_dbRows()), (
        sleepRecords: 1,
        shifts: 2,
        shiftPatterns: 1,
        calendarEvents: 1,
        vacationUsage: 1,
        vacationAccruals: 1,
      ));
    });

    test('ないテーブルは 0', () {
      expect(transferCountsOf(const {}), (
        sleepRecords: 0,
        shifts: 0,
        shiftPatterns: 0,
        calendarEvents: 0,
        vacationUsage: 0,
        vacationAccruals: 0,
      ));
    });
  });
}
