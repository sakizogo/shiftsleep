// N257 4/5：PreAlarmRescheduleService.reschedule の、古い pre の掃除のテスト
//
// DB は偽物（_FakeShiftRepository）、控えの ID は savedAlarmIdsForTest で差し替える
// アラームの MethodChannel は偽物で、登録・取り消しの ID を記録する
// 実際の時計で「過去」と判定されないよう、出勤日は明後日以降にする（「過ぎた出勤日」のテストだけ昨日）
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shiftsleep/constants/shift_enums.dart';
import 'package:shiftsleep/models/app_settings.dart';
import 'package:shiftsleep/models/shift_pattern_model.dart';
import 'package:shiftsleep/repositories/shift_repository.dart';
import 'package:shiftsleep/services/pre_alarm_reschedule_service.dart';
import 'package:shiftsleep/services/wake_cancelled_pre.dart';

const _alarmChannel = MethodChannel('com.sakizoapps.shiftsleep/alarm');
const _notificationChannel = MethodChannel('dexterous.com/flutter/local_notifications');

String _dateStr(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

/// AlarmService._generateNotificationId と同じ YYYYMMDD＋種類（main=0・pre=1）の 9 桁
int _id(DateTime date, int type) => int.parse('${_dateStr(date).replaceAll('-', '')}$type');

/// DB の偽物（shift_date で範囲を絞る）
class _FakeShiftRepository extends ShiftRepository {
  int minutes = 30;
  List<Map<String, dynamic>> rows = [];
  List<ShiftPatternModel> patterns = [];
  bool failRead = false;  // 設定・シフト・パターンの最初の読み込み
  bool failDayRead = false;  // D8：1 日だけの読み直し
  void Function(DateTime date)? beforeDayRead;  // D8：1 日だけの読み直しの直前に呼ぶ（確定が割り込んだことにする）

  @override
  Future<AppSettings?> getAppSettings(String userId) async {
    if (failRead) throw Exception('settings read failed');
    final now = DateTime.now();
    return AppSettings(id: 1, userId: userId, alarmTimeBeforeShift: minutes, createdAt: now, updatedAt: now);
  }

  @override
  Future<List<Map<String, dynamic>>> getShiftsForDateRange(DateTime startDate, DateTime endDate) async {
    final first = _dateStr(startDate);
    final last = _dateStr(endDate);
    if (first == last) {
      beforeDayRead?.call(startDate);
      if (failDayRead) throw Exception('day read failed');
    }
    return rows.where((row) {
      final date = row['shift_date'] as String;
      return date.compareTo(first) >= 0 && date.compareTo(last) <= 0;
    }).toList();
  }

  @override
  Future<List<ShiftPatternModel>> getAllPatterns() async => patterns;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeShiftRepository repository;
  late List<int>? savedIds;
  late List<int> scheduledIds;
  late List<int> cancelledIds;  // 取り消しを試みた ID（失敗したものも含む）
  late Set<int> failCancelIds;
  late String? scheduleErrorCode;

  final real = DateTime.now();
  final yesterday = DateTime(real.year, real.month, real.day - 1);
  final d1 = DateTime(real.year, real.month, real.day + 2);
  final d2 = DateTime(real.year, real.month, real.day + 3);
  final d3 = DateTime(real.year, real.month, real.day + 4);

  final work = ShiftPatternModel(
    id: 'work',
    patternName: '日勤',
    patternType: ShiftType.work,
    startTime: const TimeOfDay(hour: 15, minute: 0),
    endTime: const TimeOfDay(hour: 23, minute: 0),
  );
  final early = ShiftPatternModel(
    id: 'early',
    patternName: '早番',
    patternType: ShiftType.work,
    startTime: const TimeOfDay(hour: 9, minute: 0),
    endTime: const TimeOfDay(hour: 17, minute: 0),
  );

  Map<String, dynamic> row(DateTime date, String patternId) => {'shift_date': _dateStr(date), 'pattern_id': patternId};

  setUpAll(AndroidFlutterLocalNotificationsPlugin.registerWith);

  setUp(() {
    repository = _FakeShiftRepository()
      ..patterns = [work, early]
      ..rows = [row(d1, 'work')];
    PreAlarmRescheduleService.shiftRepositoryForTest = repository;
    savedIds = [];
    PreAlarmRescheduleService.savedAlarmIdsForTest = () async => savedIds;
    scheduledIds = [];
    cancelledIds = [];
    failCancelIds = {};
    scheduleErrorCode = null;
    SharedPreferences.setMockInitialValues({});
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_alarmChannel, (call) async {
      final id = (call.arguments as Map)['alarmId'] as int;
      if (call.method == 'scheduleAlarmWithAlarmManager') {
        final code = scheduleErrorCode;
        if (code != null) throw PlatformException(code: code);
        scheduledIds.add(id);
      } else if (call.method == 'cancelAlarmWithAlarmManager') {
        cancelledIds.add(id);
        if (failCancelIds.contains(id)) throw PlatformException(code: 'CANCEL_FAILED');
      }
      return null;
    });
    messenger.setMockMethodCallHandler(_notificationChannel, (call) async => null);
  });

  tearDown(() {
    PreAlarmRescheduleService.shiftRepositoryForTest = null;
    PreAlarmRescheduleService.savedAlarmIdsForTest = null;
  });

  test('DB を読めたら、出勤日でない日の pre を取り消し、出勤日の pre を登録する', () async {
    savedIds = [_id(d1, 1), _id(d2, 1)];

    final result = await PreAlarmRescheduleService.reschedule();

    expect(cancelledIds, [_id(d2, 1)]);
    expect(scheduledIds, [_id(d1, 1)]);
    expect(result.count, 1);
    expect(result.errorCode, isNull);
    expect(result.readFailed, isFalse);
  });

  test('DB を読めなかったら掃除しない（登録もしない）', () async {
    savedIds = [_id(d2, 1)];
    repository.failRead = true;

    final result = await PreAlarmRescheduleService.reschedule();

    expect(cancelledIds, isEmpty);
    expect(scheduledIds, isEmpty);
    expect(result.readFailed, isTrue);
  });

  test('控えを読めなかったら（null）掃除しないが、登録はして SCHEDULE_FAILED を返す', () async {
    savedIds = null;

    final result = await PreAlarmRescheduleService.reschedule();

    expect(cancelledIds, isEmpty);
    expect(scheduledIds, [_id(d1, 1)]);
    expect(result.count, 1);
    expect(result.errorCode, 'SCHEDULE_FAILED');
  });

  test('main とデバッグ用は、出勤日でない日でも取り消さない', () async {
    savedIds = [_id(d2, 0), 999999990, _id(d2, 1)];

    await PreAlarmRescheduleService.reschedule();

    expect(cancelledIds, [_id(d2, 1)]);
  });

  test('鳴る時刻を過ぎた出勤日（昨日）の pre は、登録し直さないが取り消しもしない', () async {
    repository.rows = [row(yesterday, 'early'), row(d1, 'work')];
    savedIds = [_id(yesterday, 1)];

    final result = await PreAlarmRescheduleService.reschedule();

    expect(cancelledIds, isEmpty);
    expect(scheduledIds, [_id(d1, 1)]);
    expect(result.errorCode, isNull);
  });

  test('取り消しに失敗しても残りの取り消しと登録は続け、SCHEDULE_FAILED を返す', () async {
    savedIds = [_id(d2, 1), _id(d3, 1)];
    failCancelIds = {_id(d2, 1)};

    final result = await PreAlarmRescheduleService.reschedule();

    expect(cancelledIds, [_id(d2, 1), _id(d3, 1)]);
    expect(scheduledIds, [_id(d1, 1)]);
    expect(result.count, 1);
    expect(result.errorCode, 'SCHEDULE_FAILED');
  });

  test('取り消しの失敗より、登録の EXACT_ALARM_DENIED を優先する', () async {
    savedIds = [_id(d2, 1)];
    failCancelIds = {_id(d2, 1)};
    scheduleErrorCode = 'EXACT_ALARM_DENIED';

    final result = await PreAlarmRescheduleService.reschedule();

    expect(result.count, 0);
    expect(result.errorCode, 'EXACT_ALARM_DENIED');
  });

  test('分数が 0 なら掃除しない（D5）', () async {
    repository.minutes = 0;
    savedIds = [_id(d2, 1)];

    final result = await PreAlarmRescheduleService.reschedule();

    expect(cancelledIds, isEmpty);
    expect(scheduledIds, isEmpty);
    expect(result.alarmDisabled, isTrue);
  });

  test('D8：掃除の直前にその日が出勤に変わっていたら取り消さない', () async {
    savedIds = [_id(d2, 1)];
    // 最初の読み込みのあと、確定で d2 が出勤になった（pre も確定で入った）ことにする
    repository.beforeDayRead = (date) {
      if (_dateStr(date) == _dateStr(d2)) repository.rows = [row(d1, 'work'), row(d2, 'work')];
    };

    final result = await PreAlarmRescheduleService.reschedule();

    expect(cancelledIds, isEmpty);
    expect(scheduledIds, [_id(d1, 1)]);
    expect(result.errorCode, isNull);
  });

  test('D8：その日のシフトを読み直せなかったら取り消さず、SCHEDULE_FAILED を返す', () async {
    savedIds = [_id(d2, 1)];
    repository.failDayRead = true;

    final result = await PreAlarmRescheduleService.reschedule();

    expect(cancelledIds, isEmpty);
    expect(scheduledIds, [_id(d1, 1)]);
    expect(result.errorCode, 'SCHEDULE_FAILED');
  });

  // N258 3/5：「起きる」で取り消した pre（欄の日付・鳴る時刻が同じもの）は登録し直さない
  group('起きて取り消した pre', () {
    DateTime at(DateTime date, int hour, int minute) => DateTime(date.year, date.month, date.day, hour, minute);

    /// 欄 date・鳴る時刻 preAt を、起きて取り消したという記録
    String memoryOf(DateTime date, DateTime preAt) => encodeWakeCancelledPre((date: date, preAt: preAt));

    test('同じ日・同じ時刻の pre は登録せず、ほかの日は登録する（件数にも ⚠️ にも入れない）', () async {
      repository.rows = [row(d1, 'work'), row(d2, 'work')];
      SharedPreferences.setMockInitialValues({wakeCancelledPreKey: memoryOf(d1, at(d1, 14, 30))});

      final result = await PreAlarmRescheduleService.reschedule();

      expect(scheduledIds, [_id(d2, 1)]);
      expect(result.count, 1);
      expect(result.errorCode, isNull);
      expect(result.readFailed, isFalse);
    });

    test('鳴る時刻が違えば登録する（起きたあとに分数を変えた。D3）', () async {
      repository.minutes = 60;  // 鳴る時刻は 14:00 になる
      SharedPreferences.setMockInitialValues({wakeCancelledPreKey: memoryOf(d1, at(d1, 14, 30))});

      final result = await PreAlarmRescheduleService.reschedule();

      expect(scheduledIds, [_id(d1, 1)]);
      expect(result.count, 1);
    });

    test('日が違えば登録する', () async {
      SharedPreferences.setMockInitialValues({wakeCancelledPreKey: memoryOf(d2, at(d1, 14, 30))});

      await PreAlarmRescheduleService.reschedule();

      expect(scheduledIds, [_id(d1, 1)]);
    });

    test('記録が過ぎていれば無視して登録する', () async {
      SharedPreferences.setMockInitialValues({wakeCancelledPreKey: memoryOf(yesterday, at(yesterday, 8, 30))});

      await PreAlarmRescheduleService.reschedule();

      expect(scheduledIds, [_id(d1, 1)]);
    });

    test('記録が壊れていれば、今までどおり登録し、⚠️ も出さない', () async {
      SharedPreferences.setMockInitialValues({wakeCancelledPreKey: '{"date":'});

      final result = await PreAlarmRescheduleService.reschedule();

      expect(scheduledIds, [_id(d1, 1)]);
      expect(result.count, 1);
      expect(result.errorCode, isNull);
      expect(result.readFailed, isFalse);
    });

    test('記録を読めなければ、今までどおり登録し、⚠️ も出さない', () async {
      SharedPreferencesStorePlatform.instance = _ThrowingReadStore();
      SharedPreferences.resetStatic();

      final result = await PreAlarmRescheduleService.reschedule();

      expect(scheduledIds, [_id(d1, 1)]);
      expect(result.count, 1);
      expect(result.errorCode, isNull);
      expect(result.readFailed, isFalse);
    });

    test('掃除との関係：控えにその日の pre があっても、取り消しも登録もしない', () async {
      savedIds = [_id(d1, 1)];
      SharedPreferences.setMockInitialValues({wakeCancelledPreKey: memoryOf(d1, at(d1, 14, 30))});

      final result = await PreAlarmRescheduleService.reschedule();

      expect(cancelledIds, isEmpty);
      expect(scheduledIds, isEmpty);
      expect(result.count, 0);
      expect(result.errorCode, isNull);
    });

    test('reschedule のあとも記録は残す（消すのは「今から寝る」）', () async {
      final memory = memoryOf(d1, at(d1, 14, 30));
      SharedPreferences.setMockInitialValues({wakeCancelledPreKey: memory});

      await PreAlarmRescheduleService.reschedule();

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(wakeCancelledPreKey), memory);
    });
  });
}

/// N258 3/5：読み込み（getAll）で例外を投げるストア
class _ThrowingReadStore extends SharedPreferencesStorePlatform {
  @override
  Future<Map<String, Object>> getAll() async => throw PlatformException(code: 'READ_FAILED');

  @override
  Future<bool> setValue(String valueType, String key, Object value) async => true;

  @override
  Future<bool> remove(String key) async => true;

  @override
  Future<bool> clear() async => true;
}
