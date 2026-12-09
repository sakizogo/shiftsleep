// N19 1/2：起床（「起きる」・通知の「停止」）で main・pre を取り消す
// N180 2/3：pre は起きた時刻から 3 時間以内に鳴るときだけ取り消す
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shiftsleep/constants/shift_enums.dart';
import 'package:shiftsleep/models/app_settings.dart';
import 'package:shiftsleep/models/shift_pattern_model.dart';
import 'package:shiftsleep/models/sleep_record.dart';
import 'package:shiftsleep/providers/sleep_provider.dart';
import 'package:shiftsleep/repositories/sleep_repository.dart';
import 'package:shiftsleep/services/next_shift.dart';
import 'package:shiftsleep/services/wake_cancelled_pre.dart';
import 'package:shiftsleep/services/wake_up_service.dart';
import 'package:shiftsleep/widgets/sleep_button.dart';

import 'fakes/fake_shift_repository.dart';

const _alarmChannel = MethodChannel('com.sakizoapps.shiftsleep/alarm');
const _notificationChannel = MethodChannel('dexterous.com/flutter/local_notifications');

/// N258 2/5：指定のキーの書き込みが false を返すか例外を投げるストア
class _FailingWriteStore extends SharedPreferencesStorePlatform {
  _FailingWriteStore(Map<String, Object> initial)
      : data = {for (final entry in initial.entries) 'flutter.${entry.key}': entry.value};

  final Map<String, Object> data;
  final Set<String> failSetKeys = {};
  final Set<String> throwSetKeys = {};

  bool hasKey(String key) => data.containsKey('flutter.$key');

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    final plainKey = key.substring('flutter.'.length);
    if (throwSetKeys.contains(plainKey)) throw PlatformException(code: 'SET_FAILED');
    if (failSetKeys.contains(plainKey)) return false;
    data[key] = value;
    return true;
  }

  @override
  Future<bool> remove(String key) async {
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

  @override
  Future<SleepRecord?> getSleepRecordById(String id) async => records[id];

  @override
  Future<void> updateSleepRecord(SleepRecord record) async {
    records[record.id] = record;
  }

  @override
  Future<SleepRecord?> getLatestSleepRecord(String userId) async => null;

  @override
  Future<List<SleepRecord>> getSleepRecordsByDateRange(
    String userId,
    DateTime startDate,
    DateTime endDate,
  ) async =>
      [];
}

SleepRecord _record(DateTime start) {
  return SleepRecord(
    id: 'record-1',
    userId: 'test_user',
    sleepDate: DateTime(start.year, start.month, start.day),
    sleepStartTime: start,
    sleepStartAuto: true,
    sleepEndTime: start.add(const Duration(hours: 8)),
    sleepEndAuto: false,
    wakeUpType: '',
    durationMinutes: 0,
    modifiedCount: 0,
    lastModifiedAt: start,
    canEditUntil: start.add(const Duration(days: 2)),
    createdAt: start,
    updatedAt: start,
  );
}

int _mainId(DateTime date) => _id(date, 0);
int _preId(DateTime date) => _id(date, 1);
int _id(DateTime date, int type) {
  final y = date.year.toString();
  final m = date.month.toString().padLeft(2, '0');
  final d = date.day.toString().padLeft(2, '0');
  return int.parse('$y$m$d$type');
}

DateTime _dateOnly(DateTime date) => DateTime(date.year, date.month, date.day);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeRepository repository;
  late FakeShiftRepository shiftRepository;
  late List<int> cancelledIds;
  late bool failNativeCancel;
  late bool failNotificationCancel;

  /// 記録 record-1 で睡眠中の状態を作り、Provider に復元する
  /// N258 2/5：extra は SharedPreferences に先に入れておく値（前の記録など）
  Future<SleepProvider> sleepingProvider(
    DateTime start, {
    DateTime? stoppedAt,
    Map<String, Object> extra = const {},
  }) async {
    repository.records['record-1'] = _record(start);
    SharedPreferences.setMockInitialValues({
      'sleep_start_time_ms': start.millisecondsSinceEpoch,
      'current_sleep_record_id': 'record-1',
      if (stoppedAt != null) 'alarm_stopped_at_ms': stoppedAt.millisecondsSinceEpoch,
      ...extra,
    });
    final provider = SleepProvider(repository);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    await provider.initializeSleepState();
    return provider;
  }

  /// N180 2/3：どの日の欄にも start 開始の出勤シフトを入れ、出勤前の分数を minutes にする
  void workShift(TimeOfDay start, {int minutes = 30}) {
    shiftRepository.settings = AppSettings(
      id: 1,
      userId: 'test_user',
      alarmTimeBeforeShift: minutes,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );
    shiftRepository.rows = [
      {'shift_date': 'x', 'pattern_id': 'p'},
    ];
    shiftRepository.pattern = ShiftPatternModel(
      id: 'p',
      patternName: '勤務',
      patternType: ShiftType.work,
      startTime: start,
      endTime: const TimeOfDay(hour: 9, minute: 0),
    );
  }

  // テスト環境では通知プラグインが自動で登録されない（呼び出し先は下の偽物のチャンネル）
  setUpAll(AndroidFlutterLocalNotificationsPlugin.registerWith);

  setUp(() {
    repository = _FakeRepository();
    WakeUpService.sleepRepositoryForTest = repository;
    shiftRepository = FakeShiftRepository();
    WakeUpService.shiftRepositoryForTest = shiftRepository;
    // N180 2/3：今と同じ時・分に始まる出勤（pre は 30 分前に鳴った＝起床から 3 時間以内なので取り消す）
    // N180 3/3：今が 0:00〜4:59 だと、その時刻の開始は翌日になるので、5:00 開始・180 分前（2:00 に鳴る）にする
    final current = TimeOfDay.fromDateTime(DateTime.now());
    if (startsOnNextDay(current)) {
      workShift(const TimeOfDay(hour: 5, minute: 0), minutes: 180);
    } else {
      workShift(current);
    }
    cancelledIds = [];
    failNativeCancel = false;
    failNotificationCancel = false;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_alarmChannel, (call) async {
      if (call.method != 'cancelAlarmWithAlarmManager') return null;
      if (failNativeCancel) throw PlatformException(code: 'CANCEL_FAILED');
      cancelledIds.add((call.arguments as Map)['alarmId'] as int);
      return null;
    });
    messenger.setMockMethodCallHandler(_notificationChannel, (call) async {
      if (failNotificationCancel && call.method == 'cancel') {
        throw PlatformException(code: 'CANCEL_FAILED');
      }
      return null;
    });
  });

  group('取り消す ID', () {
    test('「起きる」：今日の main・pre と明日の main を取り消す（明日の pre は残す）', () async {
      final now = DateTime.now();
      final today = _dateOnly(now);
      final tomorrow = today.add(const Duration(days: 1));
      final provider = await sleepingProvider(now.subtract(const Duration(hours: 8)));

      expect((await WakeUpService.wakeUp(provider, now)).alarmsCancelled, isTrue);

      expect(cancelledIds, containsAll([_mainId(today), _preId(today), _mainId(tomorrow)]));
      expect(cancelledIds, isNot(contains(_preId(tomorrow))));
    });

    test('通知の「停止」：「起きる」と同じ ID を取り消す', () async {
      final now = DateTime.now();
      final today = _dateOnly(now);
      final tomorrow = today.add(const Duration(days: 1));
      final provider = await sleepingProvider(
        now.subtract(const Duration(hours: 8)),
        stoppedAt: now,
      );

      final result = await WakeUpService.processPendingAlarmStop(provider);

      expect(result, PendingAlarmStopResult.woke);
      expect(cancelledIds, containsAll([_mainId(today), _preId(today), _mainId(tomorrow)]));
      expect(cancelledIds, isNot(contains(_preId(tomorrow))));
    });

    test('翌日にアプリを開いた「停止」：押した日の pre を取り消し、今日の pre は残す', () async {
      final now = DateTime.now();
      final today = _dateOnly(now);
      final tomorrow = today.add(const Duration(days: 1));
      final yesterday = today.subtract(const Duration(days: 1));
      final stoppedAt = now.subtract(const Duration(days: 1));
      final provider = await sleepingProvider(
        stoppedAt.subtract(const Duration(hours: 8)),
        stoppedAt: stoppedAt,
      );

      final result = await WakeUpService.processPendingAlarmStop(provider);

      expect(result, PendingAlarmStopResult.woke);
      expect(cancelledIds, contains(_preId(yesterday)));
      expect(cancelledIds, containsAll([_mainId(today), _mainId(tomorrow)]));
      expect(cancelledIds, isNot(contains(_preId(today))));
    });

    test('日をまたぐ睡眠：昨夜に寝て今朝起きると、今日の main・pre を取り消す', () async {
      final now = DateTime.now();
      final today = _dateOnly(now);
      final lastNight = today.subtract(const Duration(hours: 1));
      final provider = await sleepingProvider(lastNight, stoppedAt: now);

      final result = await WakeUpService.processPendingAlarmStop(provider);

      expect(result, PendingAlarmStopResult.woke);
      expect(cancelledIds, containsAll([_mainId(today), _preId(today)]));
    });

    test('起床処理をしない停止時刻（睡眠の開始より前）では取り消さない', () async {
      final now = DateTime.now();
      final provider = await sleepingProvider(
        now.subtract(const Duration(hours: 1)),
        stoppedAt: now.subtract(const Duration(hours: 2)),
      );

      final result = await WakeUpService.processPendingAlarmStop(provider);

      expect(result, PendingAlarmStopResult.notProcessed);
      expect(cancelledIds, isEmpty);
      expect(provider.isSleepingNow, isTrue);
    });
  });

  // N180 2/3：起きる時刻は昨日に固定する（日付や時刻が実際の時計で変わらないように）
  group('pre は起きた時刻から 3 時間以内に鳴るときだけ取り消す', () {
    final yesterday = _dateOnly(DateTime.now()).subtract(const Duration(days: 1));
    final today = yesterday.add(const Duration(days: 1));
    DateTime at(int hour, int minute) => DateTime(yesterday.year, yesterday.month, yesterday.day, hour, minute);

    Future<WakeUpResult> wakeAt(DateTime wakeUpTime) async {
      final provider = await sleepingProvider(wakeUpTime.subtract(const Duration(hours: 7)));
      return WakeUpService.wakeUp(provider, wakeUpTime);
    }

    test('夜勤前の仮眠：17:00 に起き、23:00 の pre（6 時間後）は残し、main は取り消す', () async {
      workShift(const TimeOfDay(hour: 23, minute: 30));

      expect((await wakeAt(at(17, 0))).alarmsCancelled, isTrue);

      expect(cancelledIds, contains(_mainId(yesterday)));
      expect(cancelledIds, isNot(contains(_preId(yesterday))));
    });

    test('ちょうど 3 時間後の pre は取り消し、3 時間 1 分後は残す', () async {
      workShift(const TimeOfDay(hour: 9, minute: 30));  // pre 9:00
      await wakeAt(at(6, 0));
      expect(cancelledIds, contains(_preId(yesterday)));

      cancelledIds.clear();
      workShift(const TimeOfDay(hour: 9, minute: 31));  // pre 9:01
      await wakeAt(at(6, 0));
      expect(cancelledIds, isNot(contains(_preId(yesterday))));
      expect(cancelledIds, contains(_mainId(yesterday)));
    });

    test('N180 3/3：夜勤明けの 17:00 に起きても、起きた日の欄の 0:00 勤務の pre（その日の 23:00）は残す', () async {
      // 起きた日の欄の 0:00 開始は翌日 0:00 に始まり、60 分前の pre は起きた日の 23:00 に鳴る（6 時間後）
      workShift(const TimeOfDay(hour: 0, minute: 0), minutes: 60);

      expect((await wakeAt(at(17, 0))).alarmsCancelled, isTrue);

      expect(cancelledIds, contains(_mainId(yesterday)));
      expect(cancelledIds, isNot(contains(_preId(yesterday))));
      expect(cancelledIds, isNot(contains(_preId(today))));
    });

    test('N180 3/3：21:00 に起きたら、起きた日の欄の 0:00 勤務の pre（23:00。2 時間後）は取り消す', () async {
      workShift(const TimeOfDay(hour: 0, minute: 0), minutes: 60);

      await wakeAt(at(21, 0));

      expect(cancelledIds, contains(_preId(yesterday)));
    });

    test('シフトがなければ pre は取り消さず、取り消せた（true）として返す', () async {
      shiftRepository.rows = [];

      expect((await wakeAt(at(17, 0))).alarmsCancelled, isTrue);

      expect(cancelledIds, contains(_mainId(yesterday)));
      expect(cancelledIds, isNot(contains(_preId(yesterday))));
    });

    test('設定・シフトを読めなければ pre は取り消さず、main は取り消して false を返す', () async {
      shiftRepository.failRead = true;

      expect((await wakeAt(at(6, 0))).alarmsCancelled, isFalse);

      expect(cancelledIds, contains(_mainId(yesterday)));
      expect(cancelledIds, isNot(contains(_preId(yesterday))));
    });
  });

  group('取り消しの失敗', () {
    Future<void> expectWokeUp(SleepProvider provider) async {
      expect(provider.isSleepingNow, isFalse);
      expect(repository.records['record-1']!.durationMinutes, greaterThan(0));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('current_sleep_record_id'), isNull);
    }

    test('AlarmManager の取り消しに失敗しても起床は最後まで進み、false を返す', () async {
      failNativeCancel = true;
      final now = DateTime.now();
      final provider = await sleepingProvider(now.subtract(const Duration(hours: 8)));

      expect((await WakeUpService.wakeUp(provider, now)).alarmsCancelled, isFalse);

      await expectWokeUp(provider);
    });

    test('通知プラグインの例外でも起床は最後まで進み、false を返す', () async {
      failNotificationCancel = true;
      final now = DateTime.now();
      final provider = await sleepingProvider(now.subtract(const Duration(hours: 8)));

      expect((await WakeUpService.wakeUp(provider, now)).alarmsCancelled, isFalse);

      await expectWokeUp(provider);
    });

    test('通知の「停止」では結果で知らせる', () async {
      failNativeCancel = true;
      final now = DateTime.now();
      final provider = await sleepingProvider(
        now.subtract(const Duration(hours: 8)),
        stoppedAt: now,
      );

      final result = await WakeUpService.processPendingAlarmStop(provider);

      expect(result, PendingAlarmStopResult.wokeButAlarmCancelFailed);
      await expectWokeUp(provider);
    });

    testWidgets('「起きる」ボタン：✅ のあとにオレンジの ⚠️ を出す', (tester) async {
      failNativeCancel = true;
      late SleepProvider provider;
      await tester.runAsync(() async {
        provider = await sleepingProvider(DateTime.now().subtract(const Duration(hours: 8)));
      });
      await tester.pumpWidget(
        ChangeNotifierProvider<SleepProvider>.value(
          value: provider,
          child: const MaterialApp(home: Scaffold(body: SleepButton())),
        ),
      );

      await tester.tap(find.byType(SleepButton));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('✅ 起床しました。睡眠が記録されました。'), findsOneWidget);

      // ✅ の 3 秒が終わると ⚠️ に変わる
      for (var i = 0; i < 16; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
      expect(tester.widget<SnackBar>(find.byType(SnackBar)).backgroundColor, Colors.orange);
      expect(find.text(alarmCancelFailedText), findsOneWidget);
      await tester.pump(const Duration(seconds: 10));
    });
  });

  // N258 2/5：起きて取り消すと決めた pre（欄の日付・鳴る時刻）を覚える
  // 起きる時刻は昨日に固定する（日付や時刻が実際の時計で変わらないように）
  group('起きて取り消した pre を覚える', () {
    final yesterday = _dateOnly(DateTime.now()).subtract(const Duration(days: 1));
    DateTime at(int hour, int minute) => DateTime(yesterday.year, yesterday.month, yesterday.day, hour, minute);

    Future<WakeUpResult> wakeAt(DateTime wakeUpTime, {Map<String, Object> extra = const {}}) async {
      final provider = await sleepingProvider(wakeUpTime.subtract(const Duration(hours: 7)), extra: extra);
      return WakeUpService.wakeUp(provider, wakeUpTime);
    }

    Future<WakeCancelledPre?> remembered() async {
      final prefs = await SharedPreferences.getInstance();
      return decodeWakeCancelledPre(prefs.getString(wakeCancelledPreKey));
    }

    test('3 時間以内の pre を取り消したら、欄の日付と鳴る時刻を覚える', () async {
      workShift(const TimeOfDay(hour: 9, minute: 30));  // pre 9:00

      await wakeAt(at(6, 0));

      expect(cancelledIds, contains(_preId(yesterday)));
      final memory = await remembered();
      expect(memory?.date, yesterday);
      expect(memory?.preAt, at(9, 0));
    });

    test('夜勤前の仮眠（pre が 6 時間後で残す）なら覚えない', () async {
      workShift(const TimeOfDay(hour: 23, minute: 30));

      await wakeAt(at(17, 0));

      expect(await remembered(), isNull);
    });

    test('シフトがない・設定やシフトを読めないときは覚えない', () async {
      shiftRepository.rows = [];
      await wakeAt(at(6, 0));
      expect(await remembered(), isNull);

      shiftRepository.failRead = true;
      await wakeAt(at(6, 0));
      expect(await remembered(), isNull);
    });

    test('AlarmManager の取り消しに失敗しても覚える（取り消しの結果は false のまま）', () async {
      failNativeCancel = true;
      workShift(const TimeOfDay(hour: 9, minute: 30));

      expect((await wakeAt(at(6, 0))).alarmsCancelled, isFalse);

      expect((await remembered())?.preAt, at(9, 0));
    });

    test('前の記録があっても上書きする', () async {
      workShift(const TimeOfDay(hour: 9, minute: 30));
      final old = encodeWakeCancelledPre((date: DateTime(2026, 1, 1), preAt: DateTime(2026, 1, 1, 8, 0)));

      await wakeAt(at(6, 0), extra: {wakeCancelledPreKey: old});

      final memory = await remembered();
      expect(memory?.date, yesterday);
      expect(memory?.preAt, at(9, 0));
    });

    test('N180 3/3：21:00 に起き、起きた日の欄の 0:00 勤務の pre（その日の 23:00）を覚える', () async {
      workShift(const TimeOfDay(hour: 0, minute: 0), minutes: 60);

      await wakeAt(at(21, 0));

      final memory = await remembered();
      expect(memory?.date, yesterday);
      expect(memory?.preAt, at(23, 0));
    });

    test('通知の「停止」でも、押した日の欄の pre を覚える', () async {
      final now = DateTime.now();
      final today = _dateOnly(now);
      final provider = await sleepingProvider(now.subtract(const Duration(hours: 8)), stoppedAt: now);

      expect(await WakeUpService.processPendingAlarmStop(provider), PendingAlarmStopResult.woke);

      final memory = await remembered();
      final expectedPreAt = shiftStartDateTime(today, shiftRepository.pattern!.startTime!)
          .subtract(Duration(minutes: shiftRepository.settings!.alarmTimeBeforeShift));
      expect(memory?.date, today);
      expect(memory?.preAt, expectedPreAt);
    });

    for (final throws in [false, true]) {
      test('覚える書き込みが${throws ? '例外' : ' false'}でも起床は最後まで進み、取り消しの結果は変えない', () async {
        workShift(const TimeOfDay(hour: 9, minute: 30));
        final start = at(6, 0).subtract(const Duration(hours: 7));
        repository.records['record-1'] = _record(start);
        final store = _FailingWriteStore({
          'sleep_start_time_ms': start.millisecondsSinceEpoch,
          'current_sleep_record_id': 'record-1',
        });
        (throws ? store.throwSetKeys : store.failSetKeys).add(wakeCancelledPreKey);
        SharedPreferencesStorePlatform.instance = store;
        SharedPreferences.resetStatic();
        final provider = SleepProvider(repository);
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await provider.initializeSleepState();

        final result = await WakeUpService.wakeUp(provider, at(6, 0));

        expect(result.alarmsCancelled, isTrue);
        expect(cancelledIds, contains(_preId(yesterday)));
        expect(provider.isSleepingNow, isFalse);
        expect(repository.records['record-1']!.durationMinutes, greaterThan(0));
        expect(store.hasKey(wakeCancelledPreKey), isFalse);
      });
    }
  });
}
