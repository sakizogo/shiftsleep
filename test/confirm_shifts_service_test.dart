// N239 3/5：ConfirmShiftsService.confirm（「シフトを確定」の DB への書き込みと pre の取り消し・登録）のテスト
//
// shift_detail_screen.dart から移したときに、動きが変わっていないことを確かめる
// DB は偽物（_FakeShiftRepository）。アラームの MethodChannel は偽物で、取り消し・登録を順番に記録する
// 起床の記録は SharedPreferences のモックに入れる
// 実際の時計で「過去」と判定されないよう、出勤日は明後日以降にする（範囲のテストだけ昨日・一昨日）
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shiftsleep/constants/shift_enums.dart';
import 'package:shiftsleep/models/app_settings.dart';
import 'package:shiftsleep/models/shift_pattern_model.dart';
import 'package:shiftsleep/repositories/shift_repository.dart';
import 'package:shiftsleep/services/confirm_shifts_service.dart';
import 'package:shiftsleep/services/wake_cancelled_pre.dart';

const _alarmChannel = MethodChannel('com.sakizoapps.shiftsleep/alarm');
const _notificationChannel = MethodChannel('dexterous.com/flutter/local_notifications');

String _dateStr(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

/// AlarmService._generateNotificationId と同じ YYYYMMDD＋種類（main=0・pre=1）の 9 桁
int _preId(DateTime date) => int.parse('${_dateStr(date).replaceAll('-', '')}1');

/// DB の偽物（確定が使う設定の読み込みと replaceAllShifts だけ）
class _FakeShiftRepository extends ShiftRepository {
  bool hasSettings = true;  // false なら設定の行なし（null）
  int minutes = 30;
  String sound = 'gentle';
  bool failSettings = false;
  Object? replaceError;  // null でなければ replaceAllShifts でこれを投げる
  int replaceCalls = 0;
  List<({String shiftDate, String? patternId})> rows = [];  // 今の行（replaceAllShifts で差し替える）
  List<({DateTime date, double? days})>? savedVacationChanges;

  @override
  Future<AppSettings?> getAppSettings(String userId) async {
    if (failSettings) throw Exception('settings read failed');
    if (!hasSettings) return null;
    final now = DateTime.now();
    return AppSettings(
      id: 1,
      userId: userId,
      alarmTimeBeforeShift: minutes,
      selectedAlarmSound: sound,
      createdAt: now,
      updatedAt: now,
    );
  }

  @override
  Future<List<({String shiftDate, String? patternId})>> replaceAllShifts(
    Map<DateTime, ShiftPatternModel?> shiftMap, {
    List<({DateTime date, double? days})> vacationChanges = const [],
  }) async {
    replaceCalls++;
    final error = replaceError;
    if (error != null) throw error;
    final old = rows;
    rows = [
      for (final entry in shiftMap.entries)
        if (entry.value != null) (shiftDate: _dateStr(entry.key), patternId: entry.value!.id),
    ];
    savedVacationChanges = vacationChanges;
    return old;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeShiftRepository repository;
  late List<String> events;  // 'onSaved'・'cancel:ID'・'schedule:ID' を呼んだ順に
  late Map<int, int> scheduledAtMs;  // ID ごとの、最後に登録した鳴る時刻
  late Map<int, String> scheduledSound;  // ID ごとの、最後に登録した音
  late Map<int, String> scheduleErrorById;  // この ID の登録でネイティブが返すエラーコード
  late Set<int> failCancelIds;  // この ID の取り消しでネイティブが失敗する（cancelPreAlarm は false）
  late bool failNotificationCancel;  // 通知の取り消しで例外（cancelPreAlarm が例外を投げる）

  final real = DateTime.now();
  final twoDaysAgo = DateTime(real.year, real.month, real.day - 2);
  final yesterday = DateTime(real.year, real.month, real.day - 1);
  final d1 = DateTime(real.year, real.month, real.day + 2);
  final d2 = DateTime(real.year, real.month, real.day + 3);

  final work = ShiftPatternModel(
    id: 'work',
    patternName: '日勤',
    patternType: ShiftType.work,
    startTime: const TimeOfDay(hour: 15, minute: 0),
    endTime: const TimeOfDay(hour: 23, minute: 0),
  );
  final dayOff = ShiftPatternModel(
    id: 'default_dayoff',
    patternName: '休日',
    patternType: ShiftType.dayOff,
    colorIndex: 0,
  );

  ({String shiftDate, String? patternId}) oldRow(DateTime date, String patternId) =>
      (shiftDate: _dateStr(date), patternId: patternId);
  int at(DateTime date, int hour, int minute) =>
      DateTime(date.year, date.month, date.day, hour, minute).millisecondsSinceEpoch;

  Future<ConfirmShiftsResult> confirm(Map<DateTime, ShiftPatternModel?> patternMap) =>
      ConfirmShiftsService.confirm(
        repository: repository,
        patternMap: patternMap,
        onSaved: () => events.add('onSaved'),
      );

  setUpAll(AndroidFlutterLocalNotificationsPlugin.registerWith);

  setUp(() {
    repository = _FakeShiftRepository();
    events = [];
    scheduledAtMs = {};
    scheduledSound = {};
    scheduleErrorById = {};
    failCancelIds = {};
    failNotificationCancel = false;
    SharedPreferences.setMockInitialValues({});
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_alarmChannel, (call) async {
      final args = call.arguments as Map;
      final id = args['alarmId'] as int;
      if (call.method == 'scheduleAlarmWithAlarmManager') {
        events.add('schedule:$id');
        final code = scheduleErrorById[id];
        if (code != null) throw PlatformException(code: code);
        scheduledAtMs[id] = args['timestampMs'] as int;
        scheduledSound[id] = args['selectedAlarmSound'] as String;
      } else if (call.method == 'cancelAlarmWithAlarmManager') {
        events.add('cancel:$id');
        if (failCancelIds.contains(id)) throw PlatformException(code: 'CANCEL_FAILED');
      }
      return null;
    });
    messenger.setMockMethodCallHandler(_notificationChannel, (call) async {
      if (call.method == 'cancel' && failNotificationCancel) throw PlatformException(code: 'NOTIFICATION_CANCEL_FAILED');
      return null;
    });
  });

  tearDown(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_alarmChannel, null);
    messenger.setMockMethodCallHandler(_notificationChannel, null);
  });

  test('設定を読めなければ settingsReadFailed で、保存もアラームもせず、onSaved も呼ばない', () async {
    repository
      ..failSettings = true
      ..rows = [oldRow(d1, 'work')];

    final result = await confirm({d2: work});

    expect(result.status, ConfirmShiftsStatus.settingsReadFailed);
    expect(result.saveError, isNull);
    expect(repository.replaceCalls, 0);
    expect(events, isEmpty);
  });

  test('DB に書けなければ saveFailed でその例外を返し、アラームに触らず、onSaved も呼ばない', () async {
    final error = Exception('disk full');
    repository
      ..replaceError = error
      ..rows = [oldRow(d1, 'work')];

    final result = await confirm({d2: work});

    expect(result.status, ConfirmShiftsStatus.saveFailed);
    expect(identical(result.saveError, error), isTrue);
    expect(result.alarmErrorCode, isNull);
    expect(result.preCancelFailedDays, 0);
    expect(events, isEmpty);
  });

  test('書けたら onSaved を 1 回呼び、そのあと古い行の日を取り消し、新しい出勤日を登録する', () async {
    repository.rows = [oldRow(d1, 'work'), oldRow(d2, 'work')];

    final result = await confirm({d1: work, d2: dayOff});

    expect(result.status, ConfirmShiftsStatus.saved);
    expect(events, ['onSaved', 'cancel:${_preId(d1)}', 'cancel:${_preId(d2)}', 'schedule:${_preId(d1)}']);
    expect(scheduledAtMs[_preId(d1)], at(d1, 14, 30));
    expect(result.alarmErrorCode, isNull);
    expect(result.preCancelFailedDays, 0);
    expect(result.skippedByWake, 0);
  });

  test('有休・半休の差分をそのまま replaceAllShifts に渡す', () async {
    final changes = [(date: d2, days: 0.5)];

    await ConfirmShiftsService.confirm(repository: repository, patternMap: {d1: work}, vacationChanges: changes);

    expect(repository.savedVacationChanges, changes);
  });

  test('分数・音は設定から読む（60 分・gentle）', () async {
    repository.minutes = 60;

    await confirm({d1: work});

    expect(scheduledAtMs[_preId(d1)], at(d1, 14, 0));
    expect(scheduledSound[_preId(d1)], 'gentle');
  });

  test('設定の行がなければ 30 分・default で登録する', () async {
    repository.hasSettings = false;

    await confirm({d1: work});

    expect(scheduledAtMs[_preId(d1)], at(d1, 14, 30));
    expect(scheduledSound[_preId(d1)], 'default');
  });

  test('分数が 0 なら、取り消しはするが登録はしない（⚠️ もなし）', () async {
    repository
      ..minutes = 0
      ..rows = [oldRow(d1, 'work')];

    final result = await confirm({d1: work, d2: work});

    expect(events, ['onSaved', 'cancel:${_preId(d1)}']);
    expect(result.status, ConfirmShiftsStatus.saved);
    expect(result.alarmErrorCode, isNull);
  });

  test('起きて取り消した pre（同じ日・同じ時刻）は登録せず、skippedByWake に数える（⚠️ はなし）', () async {
    SharedPreferences.setMockInitialValues({
      wakeCancelledPreKey: encodeWakeCancelledPre((date: d1, preAt: DateTime(d1.year, d1.month, d1.day, 14, 30))),
    });

    final result = await confirm({d1: work, d2: work});

    expect(events, ['onSaved', 'schedule:${_preId(d2)}']);
    expect(result.skippedByWake, 1);
    expect(result.alarmErrorCode, isNull);
  });

  test('起きて取り消した pre の記録が壊れていれば、今までどおり登録する', () async {
    SharedPreferences.setMockInitialValues({wakeCancelledPreKey: '{"date":'});

    final result = await confirm({d1: work});

    expect(events, ['onSaved', 'schedule:${_preId(d1)}']);
    expect(result.skippedByWake, 0);
  });

  test('取り消しに失敗しても（false）数えて、残りの取り消しと登録は続ける', () async {
    repository.rows = [oldRow(d1, 'work'), oldRow(d2, 'work')];
    failCancelIds = {_preId(d1)};

    final result = await confirm({d2: work});

    expect(events, ['onSaved', 'cancel:${_preId(d1)}', 'cancel:${_preId(d2)}', 'schedule:${_preId(d2)}']);
    expect(result.preCancelFailedDays, 1);
    expect(result.alarmErrorCode, isNull);  // 取り消しの失敗は登録の ⚠️ とは別
  });

  test('取り消しで例外が起きても数えて、登録は続ける', () async {
    repository.rows = [oldRow(d1, 'work')];
    failNotificationCancel = true;

    final result = await confirm({d2: work});

    expect(result.preCancelFailedDays, 1);
    expect(events, ['onSaved', 'schedule:${_preId(d2)}']);
  });

  test('登録の失敗は EXACT_ALARM_DENIED を優先する（あとから来ても）', () async {
    scheduleErrorById = {_preId(d1): 'NATIVE_ERROR', _preId(d2): 'EXACT_ALARM_DENIED'};

    final result = await confirm({d1: work, d2: work});

    expect(result.alarmErrorCode, 'EXACT_ALARM_DENIED');
  });

  test('登録の失敗は EXACT_ALARM_DENIED を優先する（先に来たら、あとの SCHEDULE_FAILED で上書きしない）', () async {
    scheduleErrorById = {_preId(d1): 'EXACT_ALARM_DENIED', _preId(d2): 'NATIVE_ERROR'};

    final result = await confirm({d1: work, d2: work});

    expect(result.alarmErrorCode, 'EXACT_ALARM_DENIED');
  });

  test('EXACT_ALARM_DENIED 以外の登録の失敗は SCHEDULE_FAILED', () async {
    scheduleErrorById = {_preId(d1): 'NATIVE_ERROR'};

    final result = await confirm({d1: work, d2: work});

    expect(result.alarmErrorCode, 'SCHEDULE_FAILED');
    expect(scheduledAtMs.keys, [_preId(d2)]);  // 失敗しても次の日は登録する
  });

  test('取り消すのは昨日の行から（一昨日の行は取り消さない）', () async {
    repository.rows = [oldRow(twoDaysAgo, 'work'), oldRow(yesterday, 'work'), oldRow(d1, 'work')];

    await confirm({});

    expect(events, ['onSaved', 'cancel:${_preId(yesterday)}', 'cancel:${_preId(d1)}']);
  });
}
