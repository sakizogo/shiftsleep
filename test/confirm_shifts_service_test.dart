// N239 3/5：ConfirmShiftsService.confirm（「シフトを確定」の DB への書き込みと pre の取り消し・登録）のテスト
//
// shift_detail_screen.dart から移したときに、動きが変わっていないことを確かめる
// DB は偽物（_FakeShiftRepository）。アラームの MethodChannel は偽物で、取り消し・登録を順番に記録する
// 起床の記録は SharedPreferences のモックに入れる
// 実際の時計で「過去」と判定されないよう、出勤日は明後日以降にする（範囲のテストだけ昨日・一昨日）
// N239 4/5：reschedule と重なるテストは、同じ偽物の DB・同じアラームのチャンネルを使い、
//   最後に残っている予約（reservations：登録で入れ、取り消しで消す）で確かめる
import 'dart:async';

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
import 'package:shiftsleep/services/pre_alarm_lock.dart';
import 'package:shiftsleep/services/pre_alarm_reschedule_service.dart';
import 'package:shiftsleep/services/wake_cancelled_pre.dart';

const _alarmChannel = MethodChannel('com.sakizoapps.shiftsleep/alarm');
const _notificationChannel = MethodChannel('dexterous.com/flutter/local_notifications');

String _dateStr(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

/// AlarmService._generateNotificationId と同じ YYYYMMDD＋種類（main=0・pre=1）の 9 桁
int _preId(DateTime date) => int.parse('${_dateStr(date).replaceAll('-', '')}1');

/// DB の偽物（確定が使う設定の読み込みと replaceAllShifts、N239 4/5 で reschedule が使うシフト・パターンの読み込み）
class _FakeShiftRepository extends ShiftRepository {
  bool hasSettings = true;  // false なら設定の行なし（null）
  int minutes = 30;
  String sound = 'gentle';
  bool failSettings = false;
  Object? replaceError;  // null でなければ replaceAllShifts でこれを投げる
  int replaceCalls = 0;
  List<({String shiftDate, String? patternId})> rows = [];  // 今の行（replaceAllShifts で差し替える）
  List<({DateTime date, double? days})>? savedVacationChanges;
  // N239 4/5
  List<ShiftPatternModel> patterns = [];  // getAllPatterns が返すもの
  int settingsReads = 0;  // 設定を読み始めた回数（確定・reschedule の両方）
  Completer<void>? settingsGate;  // 次に設定を読む 1 回だけ、ここで止める
  bool failNextSettings = false;  // 次に設定を読む 1 回だけ、止めたあとで失敗する
  Completer<void>? replaceGate;  // replaceAllShifts の、行を差し替える前に止める
  // reschedule はシフトを読んでからパターンを読むので、ここで止めると「古いシフトを読んで、まだ登録していない」R になる
  int patternsReads = 0;  // getAllPatterns を読み始めた回数
  Completer<void>? patternsGate;  // 次に getAllPatterns を読む 1 回だけ、ここで止める

  @override
  Future<AppSettings?> getAppSettings(String userId) async {
    settingsReads++;
    final gate = settingsGate;
    settingsGate = null;
    if (gate != null) await gate.future;
    if (failNextSettings) {
      failNextSettings = false;
      throw Exception('settings read failed (once)');
    }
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
    final gate = replaceGate;
    if (gate != null) await gate.future;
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

  /// N239 4/5：reschedule が読む（shift_date で範囲を絞る）
  @override
  Future<List<Map<String, dynamic>>> getShiftsForDateRange(DateTime startDate, DateTime endDate) async {
    final first = _dateStr(startDate);
    final last = _dateStr(endDate);
    return [
      for (final row in rows)
        if (row.shiftDate.compareTo(first) >= 0 && row.shiftDate.compareTo(last) <= 0)
          {'shift_date': row.shiftDate, 'pattern_id': row.patternId},
    ];
  }

  @override
  Future<List<ShiftPatternModel>> getAllPatterns() async {
    patternsReads++;
    final gate = patternsGate;
    patternsGate = null;
    if (gate != null) await gate.future;
    return patterns;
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
  late Map<int, int> reservations;  // N239 4/5：最後に残っている予約（ID → 鳴る時刻）
  late List<({int id, int atMs})> scheduleLog;  // N239 4/5：登録できた予約を順番に（あとから古い時刻で上書きしていないかを見る）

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
  final early = ShiftPatternModel(
    id: 'early',
    patternName: '早番',
    patternType: ShiftType.work,
    startTime: const TimeOfDay(hour: 9, minute: 0),
    endTime: const TimeOfDay(hour: 17, minute: 0),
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
    repository = _FakeShiftRepository()..patterns = [work, early];
    PreAlarmRescheduleService.shiftRepositoryForTest = repository;  // N239 4/5：reschedule も同じ DB を読む
    reservations = {};
    scheduleLog = [];
    PreAlarmRescheduleService.savedAlarmIdsForTest = () async => reservations.keys.toList()..sort();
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
        reservations[id] = args['timestampMs'] as int;
        scheduleLog.add((id: id, atMs: args['timestampMs'] as int));
      } else if (call.method == 'cancelAlarmWithAlarmManager') {
        events.add('cancel:$id');
        if (failCancelIds.contains(id)) throw PlatformException(code: 'CANCEL_FAILED');
        reservations.remove(id);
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
    PreAlarmRescheduleService.shiftRepositoryForTest = null;  // N239 4/5
    PreAlarmRescheduleService.savedAlarmIdsForTest = null;
    PreAlarmRescheduleService.resetForTest();
    PreAlarmLock.resetForTest();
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

  // N239 4/5：確定と reschedule（R）が重なっても、最後の予約は確定後のシフトのとおりになる
  group('reschedule と重なったとき', () {
    /// 条件が成り立つまで待つ（止まったら失敗にする）
    Future<void> waitUntil(bool Function() condition) async {
      for (var i = 0; i < 200 && !condition(); i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(condition(), isTrue);
    }

    setUp(() {
      // 確定の前：d1 は 15:00 開始の出勤で、14:30 の pre が予約されている
      repository.rows = [oldRow(d1, 'work')];
      reservations[_preId(d1)] = at(d1, 14, 30);
    });

    test('① 確定がロックを持っている間は R は読み始めず、休みにした d1 は最後の予約に残らない', () async {
      final gate = Completer<void>();
      repository.replaceGate = gate;
      final confirming = confirm({d1: dayOff});
      await waitUntil(() => repository.replaceCalls == 1);

      final rescheduling = PreAlarmRescheduleService.reschedule();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(repository.settingsReads, 1);  // 確定の 1 回だけ（R はまだ読んでいない）

      gate.complete();
      final confirmed = await confirming;
      final rescheduled = await rescheduling;

      expect(confirmed.status, ConfirmShiftsStatus.saved);
      expect(repository.settingsReads, 2);
      expect(rescheduled.count, 0);
      expect(reservations.containsKey(_preId(d1)), isFalse);
    });

    test('② 同じ順番で d1 を 15:00 → 9:00 に変えたら、最後の d1 は 8:30', () async {
      final gate = Completer<void>();
      repository.replaceGate = gate;
      final confirming = confirm({d1: early});
      await waitUntil(() => repository.replaceCalls == 1);

      final rescheduling = PreAlarmRescheduleService.reschedule();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(repository.settingsReads, 1);

      gate.complete();
      await confirming;
      await rescheduling;

      expect(reservations[_preId(d1)], at(d1, 8, 30));
    });

    // 次の 3 件は、R を「確定の前のシフトを読んで、まだ登録していない」ところ（getAllPatterns）で止める
    // ロックがないと、確定が取り消し・登録したあとに R が古い d1 を登録し直すので、最後の予約で分かる
    // 途中の確かめ（replaceCalls）は、最後の予約の確かめのあとに見る（ロックがないときに、先にそちらで落ちないように）
    test('確定が R を待つ順番：R が終わるまで書かず、最後の予約は確定の内容（休み）', () async {
      final gate = Completer<void>();
      repository.patternsGate = gate;
      final rescheduling = PreAlarmRescheduleService.reschedule();
      await waitUntil(() => repository.patternsReads == 1);  // R は確定の前のシフト（d1 は出勤）を読んだ

      final confirming = confirm({d1: dayOff});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final replaceCallsWhileRWaiting = repository.replaceCalls;

      gate.complete();
      await rescheduling;
      await confirming;

      expect(reservations.containsKey(_preId(d1)), isFalse);  // 休みにした d1 は最後の予約に残らない
      expect(replaceCallsWhileRWaiting, 0);  // R が終わるまで確定は書かなかった
    });

    test('確定が R を待つ順番：時刻を変えたなら、最後の予約は新しい時刻', () async {
      final gate = Completer<void>();
      repository.patternsGate = gate;
      final rescheduling = PreAlarmRescheduleService.reschedule();
      await waitUntil(() => repository.patternsReads == 1);

      final confirming = confirm({d1: early});
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final replaceCallsWhileRWaiting = repository.replaceCalls;

      gate.complete();
      await rescheduling;
      await confirming;

      expect(reservations[_preId(d1)], at(d1, 8, 30));
      expect(replaceCallsWhileRWaiting, 0);
    });

    test('確定がロックの中で設定を読めなくても、次の R は走る', () async {
      final gate = Completer<void>();
      repository
        ..settingsGate = gate
        ..failNextSettings = true;
      final confirming = confirm({d1: dayOff});
      await waitUntil(() => repository.settingsReads == 1);
      final rescheduling = PreAlarmRescheduleService.reschedule();

      gate.complete();
      final confirmed = await confirming;
      final rescheduled = await rescheduling;

      expect(confirmed.status, ConfirmShiftsStatus.settingsReadFailed);
      expect(rescheduled.readFailed, isFalse);
      expect(rescheduled.count, 1);
      expect(reservations[_preId(d1)], at(d1, 14, 30));  // 確定していないので d1 はそのまま
    });

    test('確定がロックの中で DB に書けなくても、次の R は走る', () async {
      final gate = Completer<void>();
      repository
        ..replaceGate = gate
        ..replaceError = Exception('disk full');
      final confirming = confirm({d1: dayOff});
      await waitUntil(() => repository.replaceCalls == 1);
      final rescheduling = PreAlarmRescheduleService.reschedule();

      gate.complete();
      final confirmed = await confirming;
      final rescheduled = await rescheduling;

      expect(confirmed.status, ConfirmShiftsStatus.saveFailed);
      expect(rescheduled.count, 1);
      expect(reservations[_preId(d1)], at(d1, 14, 30));
    });

    test('ロック待ちの R を共有する呼び出しと確定が混ざっても、確定のあとの R は確定後のシフトで登録する', () async {
      // R0 が古いシフトを読んで止まっている → 確定が並ぶ → R1・R2 が並ぶ（R1 と R2 は共有）
      final gate = Completer<void>();
      repository.patternsGate = gate;
      final r0 = PreAlarmRescheduleService.reschedule();
      await waitUntil(() => repository.patternsReads == 1);
      final confirming = confirm({d1: early});
      final r1 = PreAlarmRescheduleService.reschedule();
      final r2 = PreAlarmRescheduleService.reschedule();
      expect(identical(r1, r2), isTrue);
      expect(identical(r0, r1), isFalse);
      // 確定が先に進めるなら進ませてから R0 を動かす（ロックがあれば、確定は R0 を待っている）
      await Future<void>.delayed(const Duration(milliseconds: 20));

      gate.complete();
      await r0;
      await confirming;
      final rescheduled = await r1;

      expect(reservations[_preId(d1)], at(d1, 8, 30));
      // 最後の予約は、ロックがなくても R1 が確定後のシフトで登録し直すので 8:30 になる。
      // そのため、確定が 8:30 で登録したあとに、古い 14:30 で登録し直していないことも見る
      final d1Log = [for (final entry in scheduleLog) if (entry.id == _preId(d1)) entry.atMs];
      final firstNew = d1Log.indexOf(at(d1, 8, 30));
      expect(firstNew, isNot(-1));
      expect(d1Log.sublist(firstNew), everyElement(at(d1, 8, 30)));
      expect(repository.settingsReads, 3);  // R0・確定・R1
      expect(rescheduled.count, 1);
    });

    test('G1：onSaved の中では isHeldHere が false で、待たずに始めた run も StateError にならず確定のあとに走る', () async {
      bool? heldInOnSaved;
      bool? laterSawSchedule;
      late Future<int> later;

      final result = await ConfirmShiftsService.confirm(
        repository: repository,
        patternMap: {d1: early},
        onSaved: () {
          heldInOnSaved = PreAlarmLock.isHeldHere;
          later = PreAlarmLock.run('onSaved のあと', () async {
            laterSawSchedule = events.contains('schedule:${_preId(d1)}');
            return 1;
          });
        },
      );

      expect(result.status, ConfirmShiftsStatus.saved);
      expect(heldInOnSaved, isFalse);
      expect(await later, 1);
      expect(laterSawSchedule, isTrue);  // 確定の登録が終わってから走った
    });
  });
}
