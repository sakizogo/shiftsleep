// N209 2/5：記録の書き出し・読み込みの DB と SharedPreferences の読み書きのテスト
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shiftsleep/services/data_transfer_format.dart';
import 'package:shiftsleep/services/data_transfer_store.dart';

const _t = '2026-12-01T09:10:00.000';
final _now = DateTime(2026, 12, 2, 9, 30);

/// DB の偽物。テーブルごとの行をメモリに持ち、transaction の中で例外が出たら始める前の中身に戻す
/// ops に呼ばれた順を残す（例：query app_settings [is_premium_user] user_id = ? [test_user]）
class _FakeDb implements TransferDb {
  _FakeDb(Map<String, List<Map<String, Object?>>> initial)
      : data = {for (final entry in initial.entries) entry.key: [for (final row in entry.value) Map.of(row)]};

  Map<String, List<Map<String, Object?>>> data;
  final List<String> ops = [];
  int transactions = 0;

  /// このテーブルの delete で例外を投げる
  String? throwOnDelete;

  /// batch の commit で例外を投げる
  bool throwOnCommit = false;

  @override
  Future<T> transaction<T>(Future<T> Function(TransferDbExecutor txn) action) async {
    transactions++;
    final before = {for (final entry in data.entries) entry.key: [for (final row in entry.value) Map.of(row)]};
    ops.add('begin');
    try {
      final result = await action(_FakeExecutor(this));
      ops.add('end');
      return result;
    } catch (_) {
      data = before;
      ops.add('rollback');
      rethrow;
    }
  }
}

class _FakeExecutor implements TransferDbExecutor {
  _FakeExecutor(this.db);

  final _FakeDb db;

  bool _matches(Map<String, Object?> row, String? where, List<Object?>? whereArgs) {
    if (where == null) return true;
    expect(where, 'user_id = ?');
    return row['user_id'] == whereArgs!.single;
  }

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
  }) async {
    db.ops.add('query $table $columns $where $whereArgs');
    return [
      for (final row in db.data[table] ?? const <Map<String, Object?>>[])
        if (_matches(row, where, whereArgs))
          columns == null ? Map.of(row) : {for (final c in columns) c: row[c]},
    ];
  }

  @override
  Future<int> delete(String table, {String? where, List<Object?>? whereArgs}) async {
    db.ops.add('delete $table $where $whereArgs');
    if (db.throwOnDelete == table) throw Exception('delete failed');
    final rows = db.data[table] ?? [];
    final before = rows.length;
    rows.removeWhere((row) => _matches(row, where, whereArgs));
    return before - rows.length;
  }

  @override
  TransferBatch batch() => _FakeBatch(db);
}

class _FakeBatch implements TransferBatch {
  _FakeBatch(this.db);

  final _FakeDb db;
  final List<(String, Map<String, Object?>)> _pending = [];

  @override
  void insert(String table, Map<String, Object?> values) {
    db.ops.add('insert $table');
    _pending.add((table, Map.of(values)));
  }

  @override
  Future<void> commit() async {
    db.ops.add('commit');
    if (db.throwOnCommit) throw Exception('commit failed');
    for (final (table, values) in _pending) {
      (db.data[table] ??= []).add(values);
    }
  }
}

/// 端末のファイルの偽物。指定のキーの書き込みは false を返すか例外を投げ、中身は変わらない
class _FakeStore extends SharedPreferencesStorePlatform {
  _FakeStore(Map<String, Object> initial)
      : data = {for (final entry in initial.entries) 'flutter.${entry.key}': entry.value};

  final Map<String, Object> data;
  final Set<String> failKeys = {};
  final Set<String> throwKeys = {};

  /// 1 回目の書き込みだけ失敗させるキー（戻すときは書ける）
  final Set<String> failOnceKeys = {};

  Object? valueOf(String key) => data['flutter.$key'];

  bool _canWrite(String prefixedKey) {
    final key = prefixedKey.substring('flutter.'.length);
    if (throwKeys.contains(key)) throw PlatformException(code: 'WRITE_FAILED');
    if (failOnceKeys.remove(key)) return false;
    return !failKeys.contains(key);
  }

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (!_canWrite(key)) return false;
    data[key] = value;
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    if (!_canWrite(key)) return false;
    data.remove(key);
    return true;
  }

  @override
  Future<bool> clear() async {
    data.clear();
    return true;
  }

  @override
  Future<Map<String, Object>> getAll() async => Map.of(data);
}

/// 今の端末の DB（test_user の行と default_user のパターン、ほかの user の行）
Map<String, List<Map<String, Object?>>> _deviceRows({int? isPremiumUser = 1}) => {
      'sleep_records': [
        {
          'id': 'old_s1', 'user_id': 'test_user', 'sleep_date': _t, 'sleep_start_time': _t, 'sleep_start_auto': 1,
          'sleep_end_time': _t, 'sleep_end_auto': 1, 'wake_up_type': 'manual', 'duration_minutes': 60,
          'modified_count': 0, 'last_modified_at': _t, 'can_edit_until': _t, 'created_at': _t, 'updated_at': _t,
          'sleep_role': 'primary',
        },
        {'id': 'other_s1', 'user_id': 'other_user'},
      ],
      'shift_patterns': [
        {'id': 'default_off_day', 'user_id': 'default_user', 'pattern_name': '休日', 'pattern_type': 'off_day', 'color_index': 2},
        {'id': 'default_vacation_1day', 'user_id': 'default_user', 'pattern_name': '有休', 'pattern_type': 'vacation', 'color_index': 3},
        {'id': 'default_vacation_half', 'user_id': 'default_user', 'pattern_name': '半休', 'pattern_type': 'half_vacation', 'color_index': 4},
        {
          'id': 'old_p1', 'user_id': 'test_user', 'pattern_name': '夜勤', 'pattern_type': 'night',
          'start_time': '22:00', 'end_time': '07:00', 'color_index': 1, 'created_at': _t, 'updated_at': _t,
        },
      ],
      // シフトを確定する処理は id を入れない（N113）ので、実際の DB と同じく id は null
      'shifts': [
        {'id': null, 'user_id': 'test_user', 'shift_date': '2026-11-01', 'pattern_id': 'old_p1', 'created_at': _t, 'updated_at': _t},
        {'id': null, 'user_id': 'test_user', 'shift_date': '2026-11-02', 'pattern_id': 'default_off_day', 'created_at': _t, 'updated_at': _t},
      ],
      'calendar_events': [],
      'vacation_settings': [
        {'user_id': 'test_user', 'hired_date': _t, 'annual_days': 12, 'manual_override': 0, 'last_calculation_date': null, 'created_at': _t, 'updated_at': _t},
      ],
      'vacation_usage': [],
      'vacation_accruals': [],
      'app_settings': [
        if (isPremiumUser != null)
          {
            'user_id': 'test_user', 'name': null, 'language': 'ja', 'alarm_time_before_shift': 60,
            'wake_up_time': '05:00', 'selected_alarm_sound': 'bell', 'advice_promo_visible': 1,
            'is_premium_user': isPremiumUser, 'carried_over_days': 0, 'first_accrual_date': null,
            'carried_over_base_date': null, 'created_at': _t, 'updated_at': _t,
          },
      ],
      'alarm_configs': [
        {'id': 'c1', 'userId': 'test_user'},
      ],
    };

/// ファイルの中身（書き出して確かめた形）
/// nullShiftIds：shifts の id を null にする（実際の DB から書き出したファイルと同じ形）
TransferPayload _payload({bool withAppSettings = true, bool nullShiftIds = false}) {
  final json = buildTransferJson(
    tables: {
      'sleep_records': [
        {
          'id': 'new_s1', 'sleep_date': _t, 'sleep_start_time': _t, 'sleep_start_auto': 1, 'sleep_end_time': _t,
          'sleep_end_auto': 0, 'wake_up_type': 'alarm', 'duration_minutes': 390, 'modified_count': 1,
          'last_modified_at': _t, 'can_edit_until': _t, 'created_at': _t, 'updated_at': _t, 'sleep_role': 'primary',
        },
        {
          'id': 'new_s2', 'sleep_date': _t, 'sleep_start_time': _t, 'sleep_start_auto': 0, 'sleep_end_time': _t,
          'sleep_end_auto': 0, 'wake_up_type': 'manual', 'duration_minutes': 20, 'modified_count': 0,
          'last_modified_at': _t, 'can_edit_until': _t, 'created_at': _t, 'updated_at': _t, 'sleep_role': 'split_segment',
        },
      ],
      'shift_patterns': [
        {
          'id': 'new_p1', 'pattern_name': '日勤', 'pattern_type': 'day', 'start_time': '08:30', 'end_time': '17:30',
          'color_index': 0, 'created_at': _t, 'updated_at': _t,
        },
      ],
      'shifts': [
        {'id': nullShiftIds ? null : 'new_h1', 'shift_date': '2026-12-01', 'pattern_id': 'new_p1', 'created_at': _t, 'updated_at': _t},
        {'id': nullShiftIds ? null : 'new_h2', 'shift_date': '2026-12-02', 'pattern_id': 'default_off_day', 'created_at': _t, 'updated_at': _t},
      ],
      'calendar_events': [
        {'id': 'new_e1', 'event_date': '2026-12-25', 'event_type': 'payday', 'event_emoji': '💰', 'event_name': null, 'notes': null, 'created_at': _t, 'updated_at': _t},
      ],
      'vacation_settings': [],
      'vacation_usage': [
        {'id': 'new_u1', 'usage_date': _t, 'days_used': 0.5, 'reason': null, 'created_at': _t, 'updated_at': _t},
      ],
      'vacation_accruals': [],
      'app_settings': [
        if (withAppSettings)
          {
            'alarm_time_before_shift': 45, 'wake_up_time': '06:30', 'selected_alarm_sound': 'default',
            'advice_promo_visible': 0, 'carried_over_days': 3, 'first_accrual_date': null,
            'carried_over_base_date': null, 'created_at': _t, 'updated_at': _t,
          },
      ],
    },
    prefs: const {},
    appVersion: '1.0.0+4',
    dbVersion: 19,
    exportedAt: DateTime.utc(2026, 12, 2),
  );
  return (parseTransferJson(json) as TransferParseOk).payload;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeDb db;
  late _FakeStore store;
  late DataTransferStore transfer;

  void setUpWith({
    Map<String, List<Map<String, Object?>>>? rows,
    Map<String, Object> prefs = const {},
  }) {
    db = _FakeDb(rows ?? _deviceRows());
    SharedPreferences.resetStatic();
    store = _FakeStore(prefs);
    SharedPreferencesStorePlatform.instance = store;
    transfer = DataTransferStore(
      openDb: () async => db,
      prefs: SharedPreferences.getInstance,
      now: () => _now,
    );
  }

  List<Map<String, Object?>> rowsOf(String table, [String userId = 'test_user']) =>
      db.data[table]!.where((row) => row['user_id'] == userId).toList();

  group('transferDefaultAppSettingsRow', () {
    test('既定値のある列は既定値・ほかは null・created_at と updated_at は now', () {
      expect(transferDefaultAppSettingsRow(_now), {
        'alarm_time_before_shift': 30,
        'wake_up_time': '07:00',
        'selected_alarm_sound': 'default',
        'advice_promo_visible': 1,
        'carried_over_days': 0,
        'first_accrual_date': null,
        'carried_over_base_date': null,
        'created_at': _now.toIso8601String(),
        'updated_at': _now.toIso8601String(),
      });
    });
  });

  group('readForExport', () {
    test('1 つの transaction で 8 つのテーブルを決めた順に、決めた列だけ test_user で読む', () async {
      setUpWith();
      final data = await transfer.readForExport();
      expect(data, isNotNull);
      expect(db.transactions, 1);
      expect(db.ops, [
        'begin',
        for (final table in transferTables)
          'query ${table.name} ${table.columns.map((c) => c.name).toList()} user_id = ? [test_user]',
        'end',
      ]);
    });

    test('default_user・ほかの user の行・alarm_configs は入らない', () async {
      setUpWith();
      final data = (await transfer.readForExport())!;
      expect(data.tables.keys.toList(), transferTables.map((t) => t.name).toList());
      expect(data.tables['shift_patterns']!.map((r) => r['id']), ['old_p1']);
      expect(data.tables['sleep_records']!.map((r) => r['id']), ['old_s1']);
      expect(data.tables.containsKey('alarm_configs'), isFalse);
      expect(data.tables['app_settings']!.single.containsKey('is_premium_user'), isFalse);
      expect(data.tables['app_settings']!.single.containsKey('user_id'), isFalse);
    });

    test('prefs は 9 つのキー（値がないキーは null・ほかのキーは入らない）', () async {
      setUpWith(prefs: {
        'is_alarm_enabled': false,
        'alarm_volume_percent': 70,
        'shiftsleep_manual_wake_time': '06:00',
        'sleep_start_time_ms': 123,
      });
      final data = (await transfer.readForExport())!;
      expect(data.prefs.keys.toList(), transferPrefs.map((p) => p.key).toList());
      expect(data.prefs['is_alarm_enabled'], false);
      expect(data.prefs['alarm_volume_percent'], 70);
      expect(data.prefs['shiftsleep_manual_wake_time'], '06:00');
      expect(data.prefs['shiftsleep_commute_minutes'], isNull);
      expect(data.prefs.containsKey('sleep_start_time_ms'), isFalse);
    });

    test('読み込んだ行はそのまま書き出せて、確かめても通る（shifts の id が null の行も）', () async {
      setUpWith();
      final data = (await transfer.readForExport())!;
      expect(data.tables['shifts']!.map((r) => r['id']), [null, null]);
      final json = buildTransferJson(
        tables: data.tables, prefs: data.prefs, appVersion: null, dbVersion: 19, exportedAt: _now,
      );
      final result = parseTransferJson(json);
      expect(result, isA<TransferParseOk>());
      final shifts = (result as TransferParseOk).payload.tables['shifts']!;
      expect(shifts.map((r) => r['id']), [null, null]);
      expect(shifts.map((r) => r['shift_date']), ['2026-11-01', '2026-11-02']);
    });

    test('DB を開けなければ null', () async {
      setUpWith();
      transfer = DataTransferStore(
        openDb: () async => throw Exception('open failed'),
        prefs: SharedPreferences.getInstance,
        now: () => _now,
      );
      expect(await transfer.readForExport(), isNull);
    });
  });

  group('backupPrefs', () {
    test('9 つのキーのうち、値のあるキーだけを控える（ほかのキーは控えない）', () async {
      setUpWith(prefs: {
        'is_alarm_enabled': true,
        'shiftsleep_overtime_minutes': '{"p1":60}',
        'current_sleep_record_id': 'x',
      });
      final backup = (await transfer.backupPrefs())!;
      expect(backup.values, {
        'is_alarm_enabled': true,
        'shiftsleep_overtime_minutes': '{"p1":60}',
      });
    });

    test('prefs を開けなければ null', () async {
      setUpWith();
      transfer = DataTransferStore(
        openDb: () async => db,
        prefs: () async => throw Exception('prefs failed'),
        now: () => _now,
      );
      expect(await transfer.backupPrefs(), isNull);
    });
  });

  group('replaceDb', () {
    test('1 つの transaction で、is_premium_user を読む → 8 つのテーブルの test_user を消す → 書く → commit の順', () async {
      setUpWith();
      final result = await transfer.replaceDb(_payload());
      expect(result, TransferDbWriteResult.written);
      expect(db.transactions, 1);
      expect(db.ops, [
        'begin',
        'query app_settings [is_premium_user] user_id = ? [test_user]',
        for (final table in transferTables) 'delete ${table.name} user_id = ? [test_user]',
        'insert sleep_records',
        'insert sleep_records',
        'insert shift_patterns',
        'insert shifts',
        'insert shifts',
        'insert calendar_events',
        'insert vacation_usage',
        'insert app_settings',
        'commit',
        'end',
      ]);
    });

    test('test_user の行はファイルの中身だけになり、user_id は test_user', () async {
      setUpWith();
      await transfer.replaceDb(_payload());
      expect(rowsOf('sleep_records').map((r) => r['id']), ['new_s1', 'new_s2']);
      expect(rowsOf('shift_patterns').map((r) => r['id']), ['new_p1']);
      expect(rowsOf('shifts').map((r) => r['id']), ['new_h1', 'new_h2']);
      expect(rowsOf('calendar_events').map((r) => r['id']), ['new_e1']);
      expect(rowsOf('vacation_settings'), isEmpty);  // ファイルが 0 行なら消えたまま
      expect(rowsOf('vacation_usage').single['days_used'], 0.5);
      for (final table in transferTables) {
        for (final row in db.data[table.name]!.where((r) => !(r['id'] as String? ?? '').startsWith('default_'))) {
          if (row['user_id'] == 'other_user') continue;
          expect(row['user_id'], 'test_user', reason: table.name);
        }
      }
    });

    test('shifts の id が null のファイルは、id が null のまま書く（端末の id が null の行は消える）', () async {
      setUpWith();
      expect(await transfer.replaceDb(_payload(nullShiftIds: true)), TransferDbWriteResult.written);
      final shifts = rowsOf('shifts');
      expect(shifts.map((r) => r['shift_date']), ['2026-12-01', '2026-12-02']);
      expect(shifts.map((r) => r['id']), [null, null]);
      expect(shifts.every((r) => r.containsKey('id')), isTrue);
    });

    test('default_user のパターン・ほかの user の行・alarm_configs は残る', () async {
      setUpWith();
      await transfer.replaceDb(_payload());
      expect(rowsOf('shift_patterns', 'default_user').map((r) => r['id']),
          ['default_off_day', 'default_vacation_1day', 'default_vacation_half']);
      expect(rowsOf('sleep_records', 'other_user').map((r) => r['id']), ['other_s1']);
      expect(db.data['alarm_configs'], hasLength(1));
    });

    test('ファイルの列の値をそのまま書く', () async {
      setUpWith();
      await transfer.replaceDb(_payload());
      final record = rowsOf('sleep_records').first;
      expect(record['duration_minutes'], 390);
      expect(record['sleep_end_auto'], 0);
      expect(record['modified_count'], 1);
      final pattern = rowsOf('shift_patterns').single;
      expect(pattern['pattern_name'], '日勤');
      expect(pattern['start_time'], '08:30');
    });

    test('app_settings はファイルの値で書き、is_premium_user は今の値を残す', () async {
      setUpWith(rows: _deviceRows(isPremiumUser: 1));
      await transfer.replaceDb(_payload());
      final settings = rowsOf('app_settings').single;
      expect(settings['is_premium_user'], 1);
      expect(settings['alarm_time_before_shift'], 45);
      expect(settings['wake_up_time'], '06:30');
      expect(settings['advice_promo_visible'], 0);
      expect(settings['carried_over_days'], 3);
      expect(settings.containsKey('name'), isFalse);  // 使っていない列は書かない（DB の既定値になる）
    });

    test('今の端末に app_settings の行がなければ、is_premium_user は 0', () async {
      setUpWith(rows: _deviceRows(isPremiumUser: null));
      await transfer.replaceDb(_payload());
      expect(rowsOf('app_settings').single['is_premium_user'], 0);
    });

    test('今の is_premium_user が読めない値なら 0', () async {
      final rows = _deviceRows();
      rows['app_settings']!.single['is_premium_user'] = null;
      setUpWith(rows: rows);
      await transfer.replaceDb(_payload());
      expect(rowsOf('app_settings').single['is_premium_user'], 0);
    });

    test('D9：ファイルの app_settings が 0 行でも、既定値と今の is_premium_user の 1 行を書く', () async {
      setUpWith(rows: _deviceRows(isPremiumUser: 1));
      final result = await transfer.replaceDb(_payload(withAppSettings: false));
      expect(result, TransferDbWriteResult.written);
      expect(rowsOf('app_settings').single, {
        ...transferDefaultAppSettingsRow(_now),
        'user_id': 'test_user',
        'is_premium_user': 1,
      });
    });

    test('D9：今の端末にも行がなく、ファイルも 0 行なら、既定値と is_premium_user 0 の 1 行を書く', () async {
      setUpWith(rows: _deviceRows(isPremiumUser: null));
      await transfer.replaceDb(_payload(withAppSettings: false));
      expect(rowsOf('app_settings').single['is_premium_user'], 0);
      expect(rowsOf('app_settings').single['alarm_time_before_shift'], 30);
    });

    test('消している途中で例外が出たら failed・DB は読み込む前のまま・何も書かない', () async {
      setUpWith();
      final before = _deviceRows();
      db.throwOnDelete = 'calendar_events';
      final result = await transfer.replaceDb(_payload());
      expect(result, TransferDbWriteResult.failed);
      expect(db.data, before);
      expect(db.ops, isNot(contains('commit')));
      expect(db.ops.last, 'rollback');
    });

    test('書いている途中（commit）で例外が出たら failed・DB は読み込む前のまま', () async {
      setUpWith();
      final before = _deviceRows();
      db.throwOnCommit = true;
      final result = await transfer.replaceDb(_payload());
      expect(result, TransferDbWriteResult.failed);
      expect(db.data, before);
      expect(db.ops.last, 'rollback');
    });

    test('DB を開けなければ failed（transaction を始めない）', () async {
      setUpWith();
      transfer = DataTransferStore(
        openDb: () async => throw Exception('open failed'),
        prefs: SharedPreferences.getInstance,
        now: () => _now,
      );
      expect(await transfer.replaceDb(_payload()), TransferDbWriteResult.failed);
      expect(db.transactions, 0);
    });
  });

  group('writePrefs', () {
    const fileValues = <String, Object?>{
      'is_alarm_enabled': false,
      'alarm_volume_percent': 80,
      'shiftsleep_manual_wake_daily': true,
      'shiftsleep_manual_wake_time': '06:30',
      'shiftsleep_commute_minutes': 40,
      'shiftsleep_prep_minutes': null,
      'shiftsleep_overtime_minutes': '{"new_p1":60}',
      'shiftsleep_sleep_style_preference': 'immediate',
      'shiftsleep_medical_consult_dismissed_at': null,
    };
    const deviceValues = <String, Object>{
      'is_alarm_enabled': true,
      'shiftsleep_prep_minutes': 30,
      'shiftsleep_medical_consult_dismissed_at': _t,
      // 移さないキー
      'alarm_permission_intro_shown': true,
      'shiftsleep_review_unlocked': true,
    };

    test('ファイルの値を書き、null のキーは消す。移さないキーは変えない', () async {
      setUpWith(prefs: deviceValues);
      final backup = (await transfer.backupPrefs())!;
      final result = await transfer.writePrefs(fileValues, backup);
      expect(result, TransferPrefsWriteResult.written);
      expect(store.valueOf('is_alarm_enabled'), false);
      expect(store.valueOf('alarm_volume_percent'), 80);
      expect(store.valueOf('shiftsleep_manual_wake_daily'), true);
      expect(store.valueOf('shiftsleep_manual_wake_time'), '06:30');
      expect(store.valueOf('shiftsleep_commute_minutes'), 40);
      expect(store.valueOf('shiftsleep_prep_minutes'), isNull);
      expect(store.valueOf('shiftsleep_overtime_minutes'), '{"new_p1":60}');
      expect(store.valueOf('shiftsleep_sleep_style_preference'), 'immediate');
      expect(store.valueOf('shiftsleep_medical_consult_dismissed_at'), isNull);
      expect(store.valueOf('alarm_permission_intro_shown'), true);
      expect(store.valueOf('shiftsleep_review_unlocked'), true);
    });

    test('ファイルにないキーも消す（置き換え）', () async {
      setUpWith(prefs: deviceValues);
      final backup = (await transfer.backupPrefs())!;
      await transfer.writePrefs(const {}, backup);
      for (final pref in transferPrefs) {
        expect(store.valueOf(pref.key), isNull, reason: pref.key);
      }
    });

    /// 読み込む前の 9 つのキーの値
    void expectDeviceValues() {
      for (final pref in transferPrefs) {
        expect(store.valueOf(pref.key), deviceValues[pref.key], reason: pref.key);
      }
    }

    test('1 つ書けなかったら（false）、控えに戻す：あったキーは元の値・なかったキーは消える', () async {
      setUpWith(prefs: deviceValues);
      final backup = (await transfer.backupPrefs())!;
      store.failOnceKeys.add('shiftsleep_overtime_minutes');  // 7 つ目。前の 6 つは書いたあと
      final result = await transfer.writePrefs(fileValues, backup);
      expect(result, TransferPrefsWriteResult.failedRestored);
      expectDeviceValues();
    });

    test('1 つ書けなかったら（例外）、控えに戻しにいく（そのキーも戻せなければ failedNotRestored）', () async {
      setUpWith(prefs: deviceValues);
      final backup = (await transfer.backupPrefs())!;
      store.throwKeys.add('shiftsleep_manual_wake_time');
      // 戻すときも同じキーで例外になるので、戻しきれない
      expect(await transfer.writePrefs(fileValues, backup), TransferPrefsWriteResult.failedNotRestored);
      // 書けなかったキー以外は戻っている
      for (final pref in transferPrefs.where((p) => p.key != 'shiftsleep_manual_wake_time')) {
        expect(store.valueOf(pref.key), deviceValues[pref.key], reason: pref.key);
      }
    });

    test('消すのに失敗しても、控えに戻す', () async {
      setUpWith(prefs: deviceValues);
      final backup = (await transfer.backupPrefs())!;
      store.failOnceKeys.add('shiftsleep_prep_minutes');  // ファイルでは null（消す）
      expect(await transfer.writePrefs(fileValues, backup), TransferPrefsWriteResult.failedRestored);
      expectDeviceValues();
    });

    test('戻すときにも書けないキーがあれば failedNotRestored（ほかのキーは戻しにいく）', () async {
      setUpWith(prefs: deviceValues);
      final backup = (await transfer.backupPrefs())!;
      store.failKeys.add('alarm_volume_percent');
      expect(await transfer.writePrefs(fileValues, backup), TransferPrefsWriteResult.failedNotRestored);
      expect(store.valueOf('is_alarm_enabled'), true);  // 戻っている
      expect(store.valueOf('alarm_volume_percent'), isNull);  // もともとなかった
    });

    test('prefs を開けなければ failedRestored（何も書いていない）', () async {
      setUpWith(prefs: deviceValues);
      final backup = (await transfer.backupPrefs())!;
      transfer = DataTransferStore(
        openDb: () async => db,
        prefs: () async => throw Exception('prefs failed'),
        now: () => _now,
      );
      expect(await transfer.writePrefs(fileValues, backup), TransferPrefsWriteResult.failedRestored);
      expectDeviceValues();
    });
  });
}
