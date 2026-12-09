// N257 4/5：PreAlarmRescheduleService.reschedule の、古い pre の掃除のテスト
//
// DB は偽物（_FakeShiftRepository）、控えの ID は savedAlarmIdsForTest で差し替える
// アラームの MethodChannel は偽物で、登録・取り消しの ID を記録する
// 実際の時計で「過去」と判定されないよう、出勤日は明後日以降にする（「過ぎた出勤日」のテストだけ昨日）
// N239 2/5：ロックと同時の呼び出しのテストは、設定の読み込みを settingsGate で止めて順番を作る
import 'dart:async';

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
import 'package:shiftsleep/services/pre_alarm_lock.dart';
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
  int settingsReads = 0;  // N239 2/5：設定を読み始めた回数
  Completer<void>? settingsGate;  // N239 2/5：分数を読んだあと、返す前にここで止める（読み始めた実行にする）
  bool failNextSettingsRead = false;  // N239 2/5：次の 1 回だけ、止めたあとで失敗する

  @override
  Future<AppSettings?> getAppSettings(String userId) async {
    settingsReads++;
    if (failRead) throw Exception('settings read failed');
    final readMinutes = minutes;  // 止める前に読む（止めている間に変えても、この実行は古い分数を使う）
    final gate = settingsGate;
    if (gate != null) await gate.future;
    if (failNextSettingsRead) {
      failNextSettingsRead = false;
      throw Exception('settings read failed (once)');
    }
    final now = DateTime.now();
    return AppSettings(id: 1, userId: userId, alarmTimeBeforeShift: readMinutes, createdAt: now, updatedAt: now);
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
  late Map<int, int> scheduledAtMs;  // N239 2/5：ID ごとの、最後に登録した鳴る時刻（timestampMs）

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
    scheduledAtMs = {};
    SharedPreferences.setMockInitialValues({});
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_alarmChannel, (call) async {
      final id = (call.arguments as Map)['alarmId'] as int;
      if (call.method == 'scheduleAlarmWithAlarmManager') {
        final code = scheduleErrorCode;
        if (code != null) throw PlatformException(code: code);
        scheduledIds.add(id);
        scheduledAtMs[id] = (call.arguments as Map)['timestampMs'] as int;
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
    PreAlarmRescheduleService.resetForTest();  // N239 2/5
    PreAlarmLock.resetForTest();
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

  // N239 2/5：PreAlarmLock の中で実行し、ロック待ちの実行だけを共有する
  group('ロックと同時の呼び出し', () {
    /// 設定を n 回読み始めるまで待つ（止まったら失敗にする）
    Future<void> waitForSettingsReads(int n) async {
      for (var i = 0; i < 100 && repository.settingsReads < n; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(repository.settingsReads, n);
    }

    test('ロック待ちの間に 2 回呼ぶと同じ Future が返り、読むのは 1 回だけ', () async {
      final release = Completer<void>();
      final holder = PreAlarmLock.run('ほかの処理', () => release.future);

      final first = PreAlarmRescheduleService.reschedule();
      final second = PreAlarmRescheduleService.reschedule();
      expect(identical(first, second), isTrue);

      release.complete();
      await holder;
      final result = await first;

      expect(repository.settingsReads, 1);
      expect(scheduledIds, [_id(d1, 1)]);
      expect(result.count, 1);
    });

    test('読み始めたあとの呼び出しは共有せず、もう 1 回走らせて新しい分数で登録する', () async {
      final gate = Completer<void>();
      repository.settingsGate = gate;
      final first = PreAlarmRescheduleService.reschedule();
      await waitForSettingsReads(1);  // 1 回目は 30 分を読んで止まっている
      repository.settingsGate = null;

      // 分数を保存して呼び直した、ということにする
      repository.minutes = 60;
      final second = PreAlarmRescheduleService.reschedule();
      final third = PreAlarmRescheduleService.reschedule();
      expect(identical(second, third), isTrue);
      expect(identical(first, second), isFalse);

      gate.complete();
      final firstResult = await first;
      final secondResult = await second;

      expect(repository.settingsReads, 2);
      expect(scheduledIds, [_id(d1, 1), _id(d1, 1)]);
      // 最後の登録は 60 分前（15:00 開始 → 14:00）
      expect(scheduledAtMs[_id(d1, 1)], DateTime(d1.year, d1.month, d1.day, 14).millisecondsSinceEpoch);
      expect(firstResult.count, 1);
      expect(secondResult.count, 1);
    });

    test('ほかの処理がロックを持っている間は読み始めず、そのあとのシフトで登録する', () async {
      final release = Completer<void>();
      final holder = PreAlarmLock.run('確定のつもり', () async {
        await release.future;
        repository.rows = [row(d2, 'work')];  // 確定で d1 を消し、d2 を出勤にした
      });

      final pending = PreAlarmRescheduleService.reschedule();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(repository.settingsReads, 0);

      release.complete();
      await holder;
      final result = await pending;

      expect(scheduledIds, [_id(d2, 1)]);
      expect(result.count, 1);
    });

    test('読み始めた 1 回目が読めなかった（readFailed）でも、次の呼び出しは走る', () async {
      final gate = Completer<void>();
      repository
        ..settingsGate = gate
        ..failNextSettingsRead = true;
      final first = PreAlarmRescheduleService.reschedule();
      await waitForSettingsReads(1);
      repository.settingsGate = null;
      final second = PreAlarmRescheduleService.reschedule();

      gate.complete();
      final firstResult = await first;
      final secondResult = await second;

      expect(firstResult.readFailed, isTrue);
      expect(secondResult.readFailed, isFalse);
      expect(secondResult.count, 1);
      expect(scheduledIds, [_id(d1, 1)]);
    });

    test('rescheduleInLock：ロックの中から呼べて、ロック待ちの実行とは共有しない。外から呼ぶと AssertionError', () async {
      expect(() => PreAlarmRescheduleService.rescheduleInLock(), throwsA(isA<AssertionError>()));

      final release = Completer<void>();
      final holder = PreAlarmLock.run('取り消し → 登録し直し', () async {
        await release.future;
        return PreAlarmRescheduleService.rescheduleInLock();
      });
      final pending = PreAlarmRescheduleService.reschedule();  // ロック待ち

      release.complete();
      final inLockResult = await holder;
      expect(repository.settingsReads, 1);  // ロック待ちの実行はまだ読んでいない
      final pendingResult = await pending;

      expect(repository.settingsReads, 2);
      expect(inLockResult.count, 1);
      expect(pendingResult.count, 1);
    });

    test('reschedule をロックの中から呼ぶと AssertionError になり、固まらない', () async {
      final release = Completer<void>();
      final holder = PreAlarmLock.run('ほかの処理', () async {
        await release.future;
        expect(() => PreAlarmRescheduleService.reschedule(), throwsA(isA<AssertionError>()));
      });
      final pending = PreAlarmRescheduleService.reschedule();  // ロック待ち（中から呼ぶとこれを待って固まるはずのもの）

      release.complete();
      await holder;
      final result = await pending;

      expect(repository.settingsReads, 1);
      expect(result.count, 1);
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
