// N222 3/4：端末ごとの状態の片付け（バックアップから戻ったとき・N209 で読み込んだとき）
import 'dart:async';  // N239 5c

import 'package:flutter/material.dart'
    show BuildContext, Builder, Colors, MaterialApp, Scaffold, ScaffoldMessenger, SizedBox, SnackBar;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shiftsleep/constants/colors.dart';  // N208
import 'package:shiftsleep/models/sleep_record.dart';
import 'package:shiftsleep/repositories/sleep_repository.dart';
import 'package:shiftsleep/services/device_state_reset.dart';
import 'package:shiftsleep/services/pre_alarm_lock.dart';  // N239 5c
import 'package:shiftsleep/services/pre_alarm_reschedule_service.dart';

/// 端末のファイルの偽物。failKeys の削除は false、throwKeys の削除は例外、failOnceKeys の削除は 1 回目だけ false になり、
/// 失敗したときは中身が変わらない。removeCalls に削除を呼んだキーを順に残す
class _FakeStore extends SharedPreferencesStorePlatform {
  _FakeStore(Map<String, Object> initial)
      : data = {for (final entry in initial.entries) 'flutter.${entry.key}': entry.value};

  final Map<String, Object> data;
  final Set<String> failKeys = {};
  final Set<String> throwKeys = {};
  final Set<String> failOnceKeys = {};
  final List<String> removeCalls = [];

  bool hasKey(String key) => data.containsKey('flutter.$key');

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    data[key] = value;
    return true;
  }

  @override
  Future<bool> remove(String key) async {
    final plain = key.substring('flutter.'.length);
    removeCalls.add(plain);
    if (throwKeys.contains(plain)) throw PlatformException(code: 'WRITE_FAILED');
    if (failKeys.contains(plain)) return false;
    if (failOnceKeys.remove(plain)) return false;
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

/// DB の偽物（メモリの Map に持つ）
class _FakeRepository extends SleepRepository {
  final Map<String, SleepRecord> records = {};
  bool failRead = false;
  bool failDelete = false;
  final List<String> deletedIds = [];

  @override
  Future<SleepRecord?> getSleepRecordById(String id) async {
    if (failRead) throw Exception('read failed');
    return records[id];
  }

  @override
  Future<void> deleteSleepRecord(String id) async {
    if (failDelete) throw Exception('delete failed');
    deletedIds.add(id);
    records.remove(id);
  }
}

/// 「今から寝る」が作る記録（sleep_button.dart と同じ形）
SleepRecord _inProgress(String id, DateTime start, {int durationMinutes = 0, int modifiedCount = 0}) {
  return SleepRecord(
    id: id,
    userId: 'test_user',
    sleepDate: DateTime(start.year, start.month, start.day),
    sleepStartTime: start,
    sleepStartAuto: true,
    sleepEndTime: DateTime(start.year, start.month, start.day + 1, 7),
    sleepEndAuto: false,
    wakeUpType: '',
    durationMinutes: durationMinutes,
    modifiedCount: modifiedCount,
    lastModifiedAt: start,
    canEditUntil: DateTime(start.year, start.month, start.day + 3, 7),
    createdAt: start,
    updatedAt: start,
  );
}

PreAlarmRescheduleResult _rescheduled({
  int count = 3,
  String? errorCode,
  bool readFailed = false,
  bool alarmDisabled = false,
}) =>
    (count: count, errorCode: errorCode, readFailed: readFailed, alarmDisabled: alarmDisabled);

/// 前の端末で睡眠中だったときの prefs（消すキー・残すキーを両方持つ）
Map<String, Object> _restoredPrefs() => {
      'sleep_start_time_ms': 1762520412345,
      'current_shift_id': 7,
      'current_sleep_record_id': 'sleeping',
      'alarm_stopped_at_ms': 1762549200000,
      'shiftsleep_manual_wake_at': '2026-11-08T07:00:00.000',
      'alarm_permission_intro_shown': true,
      'exact_alarm_granted_last': true,
      'shiftsleep_review_unlocked': true,
      'wake_cancelled_pre': '{"date":"2026-11-08","preAtMs":1762560000000}',  // N258 5/5
      'is_alarm_enabled': true,
      'alarm_volume_percent': 80,
      'shiftsleep_manual_wake_daily': true,
      'shiftsleep_manual_wake_time': '06:30',
      'shiftsleep_commute_minutes': 30,
      'shiftsleep_prep_minutes': 20,
      'shiftsleep_overtime_minutes': '{"p1":30}',
      'shiftsleep_sleep_style_preference': 'auto',
      'shiftsleep_medical_consult_dismissed_at': '2026-11-01T00:00:00.000',
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('deviceStateResetPlan', () {
    const inProgressKeys = [
      'sleep_start_time_ms',
      'current_shift_id',
      'current_sleep_record_id',
      'alarm_stopped_at_ms',
      'shiftsleep_manual_wake_at',
    ];
    const deviceOnlyKeys = [
      'alarm_permission_intro_shown',
      'exact_alarm_granted_last',
      'shiftsleep_review_unlocked',
      'wake_cancelled_pre',  // N258 5/5
    ];
    const settingKeys = [
      'is_alarm_enabled',
      'alarm_volume_percent',
      'shiftsleep_manual_wake_daily',
      'shiftsleep_manual_wake_time',
      'shiftsleep_commute_minutes',
      'shiftsleep_prep_minutes',
      'shiftsleep_overtime_minutes',
      'shiftsleep_sleep_style_preference',
      'shiftsleep_medical_consult_dismissed_at',
    ];

    test('backupRestore：途中の状態と端末ごとのキーを消し、設定は残し、目印を消す', () {
      final plan = deviceStateResetPlan(DeviceStateResetReason.backupRestore);
      expect(plan.keysToRemove, unorderedEquals([...inProgressKeys, ...deviceOnlyKeys]));
      expect(plan.keysToKeep, unorderedEquals(settingKeys));
      expect(plan.clearRestoreMarker, isTrue);
    });

    test('dataImport：途中の状態だけ消し、許可・審査用の解放は今の端末のものなので残す。目印には触らない', () {
      final plan = deviceStateResetPlan(DeviceStateResetReason.dataImport);
      expect(plan.keysToRemove, unorderedEquals(inProgressKeys));
      expect(plan.keysToKeep, unorderedEquals([...settingKeys, ...deviceOnlyKeys]));
      expect(plan.clearRestoreMarker, isFalse);
    });

    test('消すキーと残すキーは重ならず、重複もない', () {
      for (final reason in DeviceStateResetReason.values) {
        final plan = deviceStateResetPlan(reason);
        expect(plan.keysToRemove.toSet().intersection(plan.keysToKeep.toSet()), isEmpty, reason: reason.name);
        expect(plan.keysToRemove.toSet().length, plan.keysToRemove.length, reason: reason.name);
        expect(plan.keysToKeep.toSet().length, plan.keysToKeep.length, reason: reason.name);
      }
    });
  });

  group('deviceStateAlarmOutcomeOf', () {
    test('1 件以上登録できた → registered', () {
      expect(deviceStateAlarmOutcomeOf(_rescheduled(count: 2)), DeviceStateAlarmOutcome.registered);
    });

    test('0 件・分が 0 → nothingToRegister', () {
      expect(deviceStateAlarmOutcomeOf(_rescheduled(count: 0)), DeviceStateAlarmOutcome.nothingToRegister);
      expect(
        deviceStateAlarmOutcomeOf(_rescheduled(count: 0, alarmDisabled: true)),
        DeviceStateAlarmOutcome.nothingToRegister,
      );
    });

    test('読めなかった・エラーは、件数があっても failed', () {
      expect(deviceStateAlarmOutcomeOf(_rescheduled(readFailed: true)), DeviceStateAlarmOutcome.failed);
      expect(
        deviceStateAlarmOutcomeOf(_rescheduled(count: 1, errorCode: 'EXACT_ALARM_DENIED')),
        DeviceStateAlarmOutcome.failed,
      );
    });
  });

  group('deviceStateResetMessages', () {
    test('backupRestore の文言（📦 は 1 本、失敗だけオレンジの ⚠️ を足す）', () {
      List<({String text, bool warning})> messages(DeviceStateAlarmOutcome outcome) =>
          deviceStateResetMessages(DeviceStateResetReason.backupRestore, outcome);

      expect(messages(DeviceStateAlarmOutcome.registered), [
        (text: '📦 前の端末の記録を引き継ぎました。出勤前アラームはこの端末で登録し直しました（睡眠中の状態は引き継いでいません）', warning: false),
      ]);
      expect(messages(DeviceStateAlarmOutcome.notGranted), [
        (text: '📦 前の端末の記録を引き継ぎました。出勤前アラームは『アラームとリマインダー』を許可すると登録されます', warning: false),
      ]);
      expect(messages(DeviceStateAlarmOutcome.alarmOff), [
        (text: '📦 前の端末の記録を引き継ぎました。アラームはオフのままです（オンにすると出勤前アラームを登録します）', warning: false),
      ]);
      expect(messages(DeviceStateAlarmOutcome.nothingToRegister), [
        (text: '📦 前の端末の記録を引き継ぎました。睡眠中の状態は引き継いでいません', warning: false),
      ]);
      expect(messages(DeviceStateAlarmOutcome.failed), [
        (text: '📦 前の端末の記録を引き継ぎました。睡眠中の状態は引き継いでいません', warning: false),
        (text: '⚠️ 出勤前アラームを登録し直せませんでした。設定画面でアラームを確認してください', warning: true),
      ]);
    });

    test('dataImport は「記録を読み込みました」で始まる', () {
      final messages = deviceStateResetMessages(DeviceStateResetReason.dataImport, DeviceStateAlarmOutcome.registered);
      expect(messages.single.text, startsWith('📦 記録を読み込みました。'));
    });

    test('キーが残ったら、📦 のあとにオレンジの ⚠️ を足す（dataImport は「前の端末の」を外した文言）', () {
      expect(
        deviceStateResetMessages(DeviceStateResetReason.backupRestore, DeviceStateAlarmOutcome.registered, keysLeft: true),
        [
          (text: '📦 前の端末の記録を引き継ぎました。出勤前アラームはこの端末で登録し直しました（睡眠中の状態は引き継いでいません）', warning: false),
          (text: '⚠️ 前の端末の状態を一部片付けられませんでした。睡眠中の表示がおかしいときは［起きる］を押してください', warning: true),
        ],
      );
      expect(
        deviceStateResetMessages(DeviceStateResetReason.dataImport, DeviceStateAlarmOutcome.registered, keysLeft: true)
            .last,
        (text: '⚠️ 読み込む前の状態を一部片付けられませんでした。睡眠中の表示がおかしいときは［起きる］を押してください', warning: true),
      );
    });

    test('キーが残り、登録し直しにも失敗したら、📦・キーの ⚠️・アラームの ⚠️ の順', () {
      final messages = deviceStateResetMessages(
        DeviceStateResetReason.backupRestore,
        DeviceStateAlarmOutcome.failed,
        keysLeft: true,
      );
      expect(messages.map((m) => m.text.substring(0, 2)).toList(), ['📦', '⚠️', '⚠️']);
      expect(messages[1].text, contains('一部片付けられませんでした'));
      expect(messages[2].text, contains('登録し直せませんでした'));
    });

    test('文言に例外の文字列（Exception など）は入らない', () {
      for (final reason in DeviceStateResetReason.values) {
        for (final outcome in DeviceStateAlarmOutcome.values) {
          for (final message in deviceStateResetMessages(reason, outcome)) {
            expect(message.text, isNot(contains('Exception')));
          }
        }
      }
    });
  });

  group('DeviceStateReset.run', () {
    final start = DateTime(2026, 11, 7, 23, 0);
    final now = DateTime(2026, 11, 10, 9, 0);

    late _FakeStore store;
    late _FakeRepository repository;
    late List<String> calls;
    late bool alarmEnabled;
    late bool exactAlarmGranted;
    late bool cancelAllResult;
    late bool markerClearResult;
    late PreAlarmRescheduleResult rescheduleResult;
    Object? rescheduleError;
    Object? markerError;
    late int prefsFailures;

    void useStore(Map<String, Object> initial) {
      SharedPreferences.resetStatic();
      store = _FakeStore(initial);
      SharedPreferencesStorePlatform.instance = store;
    }

    setUp(() {
      useStore(_restoredPrefs());
      repository = _FakeRepository()..records['sleeping'] = _inProgress('sleeping', start);
      calls = [];
      alarmEnabled = true;
      exactAlarmGranted = true;
      cancelAllResult = true;
      markerClearResult = true;
      rescheduleResult = _rescheduled(count: 3);
      rescheduleError = null;
      markerError = null;
      prefsFailures = 0;
    });

    tearDown(PreAlarmLock.resetForTest);  // N239 5c

    DeviceStateResetDeps deps() => DeviceStateResetDeps(
          prefs: () async {
            if (prefsFailures > 0) {
              prefsFailures--;
              throw PlatformException(code: 'OPEN_FAILED');
            }
            return SharedPreferences.getInstance();
          },
          repository: repository,
          cancelAllSavedAlarms: () async {
            calls.add('cancelAll');
            return cancelAllResult;
          },
          isAlarmEnabled: () async => alarmEnabled,
          isExactAlarmGranted: () async => exactAlarmGranted,
          reschedule: () async {
            calls.add('reschedule');
            final error = rescheduleError;
            if (error != null) throw error;
            return rescheduleResult;
          },
          clearRestoreMarker: () async {
            calls.add('clearMarker');
            final error = markerError;
            if (error != null) throw error;
            return markerClearResult;
          },
          now: () => now,
        );

    Future<DeviceStateResetResult> run([DeviceStateResetReason reason = DeviceStateResetReason.backupRestore]) =>
        DeviceStateReset.run(reason, deps: deps());

    test('backupRestore：キーを消し、目印を消し、進行中の記録を消し、取り消してから登録し直す', () async {
      final result = await run();

      final plan = deviceStateResetPlan(DeviceStateResetReason.backupRestore);
      for (final key in plan.keysToRemove) {
        expect(store.hasKey(key), isFalse, reason: key);
      }
      for (final key in plan.keysToKeep) {
        expect(store.hasKey(key), isTrue, reason: key);
      }
      expect(repository.deletedIds, ['sleeping']);
      expect(calls, ['clearMarker', 'cancelAll', 'reschedule']);
      expect(result.keysRemoved, isTrue);
      expect(result.markerCleared, isTrue);
      expect(result.recordDeleted, isTrue);
      expect(result.alarmOutcome, DeviceStateAlarmOutcome.registered);
      expect(result.messages.single.warning, isFalse);
    });

    test('dataImport：許可・審査用の解放は残し、目印には触らない', () async {
      final result = await run(DeviceStateResetReason.dataImport);

      expect(store.hasKey('sleep_start_time_ms'), isFalse);
      expect(store.hasKey('alarm_permission_intro_shown'), isTrue);
      expect(store.hasKey('exact_alarm_granted_last'), isTrue);
      expect(store.hasKey('shiftsleep_review_unlocked'), isTrue);
      expect(store.hasKey('wake_cancelled_pre'), isTrue);  // N258 5/5
      expect(calls, ['cancelAll', 'reschedule']);
      expect(result.markerCleared, isFalse);
      expect(result.recordDeleted, isTrue);
    });

    // N258 5/5：reschedule は起きて取り消した pre の記録を読むので、呼ばれる前に片付いている必要がある
    test('起きて取り消した pre の記録は、登録し直す時点で backupRestore なら消え、dataImport なら残る', () async {
      final seen = <DeviceStateResetReason, bool>{};
      for (final reason in DeviceStateResetReason.values) {
        useStore(_restoredPrefs());
        repository.records['sleeping'] = _inProgress('sleeping', start);
        await DeviceStateReset.run(
          reason,
          deps: DeviceStateResetDeps(
            prefs: SharedPreferences.getInstance,
            repository: repository,
            cancelAllSavedAlarms: () async => true,
            isAlarmEnabled: () async => true,
            isExactAlarmGranted: () async => true,
            reschedule: () async {
              seen[reason] = store.hasKey('wake_cancelled_pre');
              return _rescheduled(count: 3);
            },
            clearRestoreMarker: () async => true,
            now: () => now,
          ),
        );
      }
      expect(seen, {
        DeviceStateResetReason.backupRestore: false,
        DeviceStateResetReason.dataImport: true,
      });
    });

    test('1 回目に消せなかったキーだけもう一度消し、消せたら ⚠️ は出さない', () async {
      store.failOnceKeys.add('shiftsleep_review_unlocked');

      final result = await run();

      expect(store.removeCalls.where((k) => k == 'shiftsleep_review_unlocked').length, 2);
      expect(store.removeCalls.where((k) => k == 'sleep_start_time_ms').length, 1);
      expect(store.hasKey('shiftsleep_review_unlocked'), isFalse);
      expect(result.keysRemoved, isTrue);
      expect(result.messages.where((m) => m.warning), isEmpty);
    });

    test('もう一度消しても残ったら、目印を消し、記録とアラームの片付けを続け、⚠️ を足す', () async {
      store.failKeys.add('shiftsleep_review_unlocked');

      final result = await run();

      // 2 回目は手元の控えから消えていても、端末のファイルに消しにいく
      expect(store.removeCalls.where((k) => k == 'shiftsleep_review_unlocked').length, 2);
      expect(store.hasKey('shiftsleep_review_unlocked'), isTrue);
      expect(store.hasKey('sleep_start_time_ms'), isFalse);
      expect(result.keysRemoved, isFalse);
      expect(calls, ['clearMarker', 'cancelAll', 'reschedule']);
      expect(result.markerCleared, isTrue);
      expect(result.recordDeleted, isTrue);
      expect(result.alarmOutcome, DeviceStateAlarmOutcome.registered);
      expect(result.messages.last, (text: deviceStateKeysLeftRestoredText, warning: true));
    });

    test('キーを消すときの例外も同じ扱い（そのキーだけ残り、ほかのキーは消える。外には出さない）', () async {
      store.throwKeys.add('sleep_start_time_ms');

      final result = await run();

      expect(store.removeCalls.where((k) => k == 'sleep_start_time_ms').length, 2);
      expect(store.hasKey('current_sleep_record_id'), isFalse);
      expect(store.hasKey('shiftsleep_review_unlocked'), isFalse);
      expect(result.keysRemoved, isFalse);
      expect(calls, ['clearMarker', 'cancelAll', 'reschedule']);
      expect(result.messages.where((m) => m.warning).single.text, deviceStateKeysLeftRestoredText);
    });

    test('dataImport でキーが残ったときは「前の端末の」を外した ⚠️', () async {
      store.failKeys.add('alarm_stopped_at_ms');

      final result = await run(DeviceStateResetReason.dataImport);

      expect(result.keysRemoved, isFalse);
      expect(calls, ['cancelAll', 'reschedule']);
      expect(result.messages.last, (text: deviceStateKeysLeftImportedText, warning: true));
    });

    test('SharedPreferences を開けなければ、記録は消さず（ID が読めない）、目印を消して続け、⚠️ を足す', () async {
      prefsFailures = 3;  // ID を読む・1 回目・2 回目

      final result = await run();

      expect(store.hasKey('sleep_start_time_ms'), isTrue);
      expect(result.keysRemoved, isFalse);
      expect(result.recordDeleted, isFalse);
      expect(repository.deletedIds, isEmpty);
      expect(calls, ['clearMarker', 'cancelAll', 'reschedule']);
      expect(result.messages.last.text, deviceStateKeysLeftRestoredText);
    });

    test('1 回目に SharedPreferences を開けなくても、もう一度で消せれば ⚠️ は出さない', () async {
      prefsFailures = 2;  // ID を読む・1 回目

      final result = await run();

      expect(store.hasKey('sleep_start_time_ms'), isFalse);
      expect(store.hasKey('is_alarm_enabled'), isTrue);
      expect(result.keysRemoved, isTrue);
      expect(result.recordDeleted, isFalse);  // ID は読めなかった（N142 の片付けに任せる）
      expect(result.messages.where((m) => m.warning), isEmpty);
    });

    test('もとからないキーは消せたものとして扱う', () async {
      useStore({'is_alarm_enabled': true});

      final result = await run();

      expect(result.keysRemoved, isTrue);
      expect(result.recordDeleted, isFalse);  // current_sleep_record_id がない
      expect(store.hasKey('is_alarm_enabled'), isTrue);
    });

    test('目印を消せなくても（false・例外）、記録とアラームの片付けは続ける', () async {
      markerClearResult = false;
      final first = await run();
      expect(first.markerCleared, isFalse);
      expect(first.recordDeleted, isTrue);
      expect(first.alarmOutcome, DeviceStateAlarmOutcome.registered);

      useStore(_restoredPrefs());
      repository.records['sleeping'] = _inProgress('sleeping', start);
      markerError = PlatformException(code: 'MARKER_CLEAR_FAILED');
      final second = await run();
      expect(second.markerCleared, isFalse);
      expect(second.recordDeleted, isTrue);
    });

    test('登録し直しが失敗しても目印は消し、⚠️ を返す', () async {
      rescheduleResult = _rescheduled(readFailed: true);

      final result = await run();

      expect(calls.first, 'clearMarker');
      expect(result.markerCleared, isTrue);
      expect(result.alarmOutcome, DeviceStateAlarmOutcome.failed);
      expect(result.messages.last.warning, isTrue);
    });

    test('登録し直しの例外も failed にする（外には出さない）', () async {
      rescheduleError = Exception('boom');

      final result = await run();

      expect(result.alarmOutcome, DeviceStateAlarmOutcome.failed);
      expect(result.messages.any((m) => m.text.contains('boom')), isFalse);
    });

    test('アラームが OFF なら登録し直さない（控えの取り消しはする）', () async {
      alarmEnabled = false;

      final result = await run();

      expect(calls, ['clearMarker', 'cancelAll']);
      expect(result.alarmOutcome, DeviceStateAlarmOutcome.alarmOff);
    });

    test('「アラームとリマインダー」が許可されていなければ登録し直さない', () async {
      exactAlarmGranted = false;

      final result = await run();

      expect(calls, ['clearMarker', 'cancelAll']);
      expect(result.alarmOutcome, DeviceStateAlarmOutcome.notGranted);
    });

    test('控えを全部は取り消せなくても、登録し直しは続ける', () async {
      cancelAllResult = false;

      final result = await run();

      expect(calls, ['clearMarker', 'cancelAll', 'reschedule']);
      expect(result.alarmOutcome, DeviceStateAlarmOutcome.registered);
    });

    test('進行中の記録の形でなければ（時間が入っている・直した）残す', () async {
      repository.records['sleeping'] = _inProgress('sleeping', start, durationMinutes: 420);
      expect((await run()).recordDeleted, isFalse);

      useStore(_restoredPrefs());
      repository.records['sleeping'] = _inProgress('sleeping', start, modifiedCount: 1);
      expect((await run()).recordDeleted, isFalse);

      expect(repository.deletedIds, isEmpty);
      expect(repository.records.containsKey('sleeping'), isTrue);
    });

    test('記録がない・読めない・消せないときは残して続ける', () async {
      repository.records.clear();
      expect((await run()).recordDeleted, isFalse);

      useStore(_restoredPrefs());
      repository.records['sleeping'] = _inProgress('sleeping', start);
      repository.failRead = true;
      final readFailed = await run();
      expect(readFailed.recordDeleted, isFalse);
      expect(readFailed.alarmOutcome, DeviceStateAlarmOutcome.registered);

      useStore(_restoredPrefs());
      repository.failRead = false;
      repository.failDelete = true;
      final deleteFailed = await run();
      expect(deleteFailed.recordDeleted, isFalse);
      expect(deleteFailed.alarmOutcome, DeviceStateAlarmOutcome.registered);
      expect(repository.records.containsKey('sleeping'), isTrue);
    });

    test('ほかの記録（current_sleep_record_id と違う id）は消さない', () async {
      repository.records['other'] = _inProgress('other', start);

      await run();

      expect(repository.deletedIds, ['sleeping']);
      expect(repository.records.containsKey('other'), isTrue);
    });

    // N239 5c：全取り消し → 登録し直しを PreAlarmLock の中で行う（確定・reschedule・分数の変更が間に入らない）
    test('全取り消しと登録し直しは PreAlarmLock の中で呼ばれる（目印を消すのはロックの外）', () async {
      final held = <String, bool>{};
      await DeviceStateReset.run(
        DeviceStateResetReason.backupRestore,
        deps: DeviceStateResetDeps(
          prefs: SharedPreferences.getInstance,
          repository: repository,
          cancelAllSavedAlarms: () async {
            held['cancelAll'] = PreAlarmLock.isHeldHere;
            return true;
          },
          isAlarmEnabled: () async => true,
          isExactAlarmGranted: () async => true,
          reschedule: () async {
            held['reschedule'] = PreAlarmLock.isHeldHere;
            return _rescheduled(count: 3);
          },
          clearRestoreMarker: () async {
            held['clearMarker'] = PreAlarmLock.isHeldHere;
            return true;
          },
          now: () => now,
        ),
      );

      expect(held, {'clearMarker': false, 'cancelAll': true, 'reschedule': true});
    });

    test('ほかの処理がロックを持っている間は全取り消しを呼ばず、離すと取り消して登録し直す', () async {
      final release = Completer<void>();
      final holder = PreAlarmLock.run('ほかの処理', () => release.future);

      final running = run();
      for (var i = 0; i < 20; i++) {
        await Future<void>.delayed(Duration.zero);
      }
      final callsWhileHeld = List.of(calls);

      release.complete();
      await holder;
      final result = await running;

      expect(callsWhileHeld, ['clearMarker']);  // 目印（ロックの外）までは進み、取り消しの前で待つ
      expect(calls, ['clearMarker', 'cancelAll', 'reschedule']);
      expect(result.alarmOutcome, DeviceStateAlarmOutcome.registered);
    });

    test('登録し直しが例外を投げても failed になり、ロックは離されて次の処理が走る', () async {
      rescheduleError = StateError('reschedule failed');

      final result = await run();
      final next = await PreAlarmLock.run('次の処理', () async => PreAlarmLock.isHeldHere)
          .timeout(const Duration(seconds: 1));

      expect(result.alarmOutcome, DeviceStateAlarmOutcome.failed);
      expect(result.messages.last.text, deviceStateRescheduleFailedText);
      expect(next, isTrue);
    });

    test('本物の deps の reschedule は rescheduleInLock（ロックの中から呼ぶため）', () {
      expect(
        identical(DeviceStateResetDeps.real().reschedule, PreAlarmRescheduleService.rescheduleInLock),
        isTrue,
      );
    });
  });

  // ========== N222 4/4：起動時の組み込み ==========
  group('runDeviceStateResetIfRestored', () {
    const restoredMessages = [
      (text: '$deviceStateRestoredPrefix$deviceStateRegisteredText', warning: false),
      (text: deviceStateRescheduleFailedText, warning: true),
    ];
    final DeviceStateResetResult fakeResult = (
      keysRemoved: true,
      markerCleared: true,
      recordDeleted: true,
      alarmOutcome: DeviceStateAlarmOutcome.registered,
      messages: restoredMessages,
    );

    test('目印がなければ片付けず、空を返す', () async {
      var runCount = 0;
      final messages = await runDeviceStateResetIfRestored(
        takeMarker: () async => false,
        run: () async {
          runCount++;
          return fakeResult;
        },
      );

      expect(messages, isEmpty);
      expect(runCount, 0);
    });

    test('目印があれば片付けを 1 回だけ行い、知らせをそのまま返す', () async {
      var runCount = 0;
      final messages = await runDeviceStateResetIfRestored(
        takeMarker: () async => true,
        run: () async {
          runCount++;
          return fakeResult;
        },
      );

      expect(runCount, 1);
      expect(messages, restoredMessages);
    });

    test('目印を確かめるときの例外では片付けず、空を返す', () async {
      var runCount = 0;
      final messages = await runDeviceStateResetIfRestored(
        takeMarker: () async => throw Exception('marker'),
        run: () async {
          runCount++;
          return fakeResult;
        },
      );

      expect(messages, isEmpty);
      expect(runCount, 0);
    });

    test('片付けの例外でも外に出さず、空を返す', () async {
      final messages = await runDeviceStateResetIfRestored(
        takeMarker: () async => true,
        run: () async => throw Exception('run'),
      );

      expect(messages, isEmpty);
    });
  });

  group('deviceStateResetSnackBarStyle', () {
    test('warning はオレンジ・6 秒', () {
      final style = deviceStateResetSnackBarStyle(true);
      expect(style.color, Colors.orange);
      expect(style.duration, const Duration(seconds: 6));
    });

    test('それ以外は ✅ と同じ緑・6 秒', () {
      final style = deviceStateResetSnackBarStyle(false);
      expect(style.color, AppColors.successGreen);
      expect(style.duration, const Duration(seconds: 6));
    });
  });

  group('showDeviceStateResetMessages', () {
    Future<BuildContext> pumpHome(WidgetTester tester) async {
      late BuildContext homeContext;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(builder: (context) {
            homeContext = context;
            return const SizedBox();
          }),
        ),
      ));
      return homeContext;
    }

    testWidgets('📦 を最初に緑で出し、続けて ⚠️ をオレンジで出す', (tester) async {
      final context = await pumpHome(tester);
      final messenger = ScaffoldMessenger.of(context);
      const restoredText = '$deviceStateRestoredPrefix$deviceStateRegisteredText';

      showDeviceStateResetMessages(messenger, const [
        (text: restoredText, warning: false),
        (text: deviceStateRescheduleFailedText, warning: true),
      ]);
      await tester.pumpAndSettle();

      // 1 本目：📦（緑）。⚠️ はまだ待っている
      expect(find.text(restoredText), findsOneWidget);
      expect(find.text(deviceStateRescheduleFailedText), findsNothing);
      expect(tester.widget<SnackBar>(find.byType(SnackBar)).backgroundColor, AppColors.successGreen);

      // 1 本目を閉じると 2 本目：⚠️（オレンジ）
      messenger.hideCurrentSnackBar();
      await tester.pumpAndSettle();
      expect(find.text(restoredText), findsNothing);
      expect(find.text(deviceStateRescheduleFailedText), findsOneWidget);
      expect(tester.widget<SnackBar>(find.byType(SnackBar)).backgroundColor, Colors.orange);
    });

    testWidgets('知らせが空なら何も出さない', (tester) async {
      final context = await pumpHome(tester);

      showDeviceStateResetMessages(ScaffoldMessenger.of(context), const []);
      await tester.pumpAndSettle();

      expect(find.byType(SnackBar), findsNothing);
    });
  });
}
