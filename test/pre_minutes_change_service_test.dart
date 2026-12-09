// N239 5a：PreMinutesChangeService.apply（設定の保存で分数が変わったときに pre を合わせる）のテスト
//
// settings_screen_latest.dart の _applyPreMinutesChange から移したときに、動きが変わっていないことを確かめる
// DB は偽物（_FakeShiftRepository）。reschedule にも同じ偽物を渡す（shiftRepositoryForTest）
// アラームの MethodChannel は偽物で、取り消し・登録を順番に記録する。ON/OFF は SharedPreferences のモック
// 分数の保存は呼び出し元で先に行うので、偽物の DB の分数は「保存後の分数」にしておく
// 実際の時計で「過去」と判定されないよう、出勤日は明後日以降にする（取り消しの範囲を見るときだけ昨日）
// N239 5b：reschedule・確定と重なるテストは、最後に残っている予約（reservations）と、取り消し・登録の順番（alarmLog）で確かめる
//   R を止める関門は getAllPatterns（シフトを読んだあと・登録する前）。最後の予約を先に、途中の確かめをあとに見る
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
import 'package:shiftsleep/services/alarm_reschedule.dart';
import 'package:shiftsleep/services/confirm_shifts_service.dart';
import 'package:shiftsleep/services/pre_alarm_lock.dart';
import 'package:shiftsleep/services/pre_alarm_reschedule_service.dart';
import 'package:shiftsleep/services/pre_minutes_change_service.dart';

const _alarmChannel = MethodChannel('com.sakizoapps.shiftsleep/alarm');
const _notificationChannel = MethodChannel('dexterous.com/flutter/local_notifications');

String _dateStr(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

/// AlarmService._generateNotificationId と同じ YYYYMMDD＋種類（main=0・pre=1）の 9 桁
int _preId(DateTime date) => int.parse('${_dateStr(date).replaceAll('-', '')}1');

/// DB の偽物（分数の変更が読むシフトと、reschedule が読む設定・シフト・パターン）
class _FakeShiftRepository extends ShiftRepository {
  int minutes = 30;  // 保存後の分数（reschedule が読む）
  bool failSettings = false;  // reschedule の設定の読み込みを失敗にする
  bool failRows = false;  // シフトの読み込みを失敗にする
  int rowsReads = 0;  // シフトを読んだ回数（分数の変更・reschedule の両方）
  int settingsReads = 0;  // 設定を読んだ回数（reschedule だけが読む）
  List<Map<String, dynamic>> rows = [];
  List<ShiftPatternModel> patterns = [];
  // N239 5b
  Completer<void>? rowsGate;  // 次にシフトを読む 1 回だけ、ここで止める
  int patternsReads = 0;  // getAllPatterns を読み始めた回数
  Completer<void>? patternsGate;  // 次に getAllPatterns を読む 1 回だけ、ここで止める（R が古いシフトを読んで、まだ登録していない）
  int replaceCalls = 0;  // 確定の replaceAllShifts
  Completer<void>? replaceGate;  // replaceAllShifts の、行を差し替える前に止める

  @override
  Future<AppSettings?> getAppSettings(String userId) async {
    settingsReads++;
    if (failSettings) throw Exception('settings read failed');
    final now = DateTime.now();
    return AppSettings(id: 1, userId: userId, alarmTimeBeforeShift: minutes, createdAt: now, updatedAt: now);
  }

  @override
  Future<List<Map<String, dynamic>>> getShiftsForDateRange(DateTime startDate, DateTime endDate) async {
    rowsReads++;
    final gate = rowsGate;
    rowsGate = null;
    if (gate != null) await gate.future;
    if (failRows) throw Exception('shifts read failed');
    final first = _dateStr(startDate);
    final last = _dateStr(endDate);
    return rows.where((row) {
      final date = row['shift_date'] as String;
      return date.compareTo(first) >= 0 && date.compareTo(last) <= 0;
    }).toList();
  }

  @override
  Future<List<ShiftPatternModel>> getAllPatterns() async {
    patternsReads++;
    final gate = patternsGate;
    patternsGate = null;
    if (gate != null) await gate.future;
    return patterns;
  }

  /// N239 5b：確定が書く（行を patternMap で差し替え、古い行を返す）
  @override
  Future<List<({String shiftDate, String? patternId})>> replaceAllShifts(
    Map<DateTime, ShiftPatternModel?> shiftMap, {
    List<({DateTime date, double? days})> vacationChanges = const [],
  }) async {
    replaceCalls++;
    final gate = replaceGate;
    if (gate != null) await gate.future;
    final old = [
      for (final row in rows) (shiftDate: row['shift_date'] as String, patternId: row['pattern_id'] as String?),
    ];
    rows = [
      for (final entry in shiftMap.entries)
        if (entry.value != null) {'shift_date': _dateStr(entry.key), 'pattern_id': entry.value!.id},
    ];
    return old;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeShiftRepository repository;
  late List<String> events;  // 'cancel:ID'・'schedule:ID' を呼んだ順に
  late Map<int, int> reservations;  // 最後に残っている予約（ID → 鳴る時刻）
  late Set<int> failCancelIds;  // この ID の取り消しでネイティブが失敗する（cancelPreAlarm は false）
  late Map<int, String> scheduleErrorById;  // この ID の登録でネイティブが返すエラーコード
  late List<({String kind, int id, int? atMs})> alarmLog;  // N239 5b：取り消し（cancel）・登録（schedule）を順番に

  final real = DateTime.now();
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

  Map<String, dynamic> row(DateTime date, String patternId) => {'shift_date': _dateStr(date), 'pattern_id': patternId};
  int at(DateTime date, int hour, int minute) =>
      DateTime(date.year, date.month, date.day, hour, minute).millisecondsSinceEpoch;

  Future<PreMinutesChangeResult> apply(int oldMinutes, int newMinutes) =>
      PreMinutesChangeService.apply(oldMinutes, newMinutes, repository: repository);

  setUpAll(AndroidFlutterLocalNotificationsPlugin.registerWith);

  setUp(() {
    repository = _FakeShiftRepository()
      ..patterns = [work]
      ..rows = [row(d1, 'work')];
    PreAlarmRescheduleService.shiftRepositoryForTest = repository;
    events = [];
    reservations = {_preId(d1): at(d1, 14, 30)};  // 分数の変更の前：30 分前で予約されている
    PreAlarmRescheduleService.savedAlarmIdsForTest = () async => reservations.keys.toList()..sort();
    failCancelIds = {};
    scheduleErrorById = {};
    alarmLog = [];
    SharedPreferences.setMockInitialValues({});  // アラームは ON（キーなし）
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_alarmChannel, (call) async {
      final args = call.arguments as Map;
      final id = args['alarmId'] as int;
      if (call.method == 'scheduleAlarmWithAlarmManager') {
        events.add('schedule:$id');
        final code = scheduleErrorById[id];
        if (code != null) throw PlatformException(code: code);
        reservations[id] = args['timestampMs'] as int;
        alarmLog.add((kind: 'schedule', id: id, atMs: args['timestampMs'] as int));
      } else if (call.method == 'cancelAlarmWithAlarmManager') {
        events.add('cancel:$id');
        if (failCancelIds.contains(id)) throw PlatformException(code: 'CANCEL_FAILED');
        reservations.remove(id);
        alarmLog.add((kind: 'cancel', id: id, atMs: null));
      }
      return null;
    });
    messenger.setMockMethodCallHandler(_notificationChannel, (call) async => null);
  });

  tearDown(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_alarmChannel, null);
    messenger.setMockMethodCallHandler(_notificationChannel, null);
    PreAlarmRescheduleService.shiftRepositoryForTest = null;
    PreAlarmRescheduleService.savedAlarmIdsForTest = null;
    PreAlarmRescheduleService.resetForTest();
    PreAlarmLock.resetForTest();
  });

  test('分数が同じなら none で、シフトを読まず、アラームにも触らない', () async {
    final result = await apply(30, 30);

    expect(result.action, PreMinutesAction.none);
    expect(result.readFailed, isFalse);
    expect(repository.rowsReads, 0);
    expect(events, isEmpty);
  });

  test('アラームが OFF なら none で、シフトを読まず、アラームにも触らない', () async {
    SharedPreferences.setMockInitialValues({'is_alarm_enabled': false});
    repository.minutes = 60;

    final result = await apply(30, 60);

    expect(result.action, PreMinutesAction.none);
    expect(repository.rowsReads, 0);
    expect(events, isEmpty);
  });

  test('シフトを読めなければ readFailed で、何も取り消さず、登録し直しもしない', () async {
    repository
      ..minutes = 60
      ..failRows = true;

    final result = await apply(30, 60);

    expect(result.action, PreMinutesAction.cancelAndReschedule);
    expect(result.readFailed, isTrue);
    expect(result.count, 0);
    expect(events, isEmpty);
    expect(repository.settingsReads, 0);  // reschedule は呼ばない
  });

  test('1 以上に変えたら、DB の日（昨日から）を取り消してから、新しい分数で登録し直す', () async {
    repository
      ..minutes = 60
      ..rows = [row(yesterday, 'work'), row(d1, 'work')];

    final result = await apply(30, 60);

    expect(events.take(2), ['cancel:${_preId(yesterday)}', 'cancel:${_preId(d1)}']);
    expect(events.skip(2), ['schedule:${_preId(d1)}']);
    expect(reservations[_preId(d1)], at(d1, 14, 0));
    expect(result.action, PreMinutesAction.cancelAndReschedule);
    expect(result.count, 1);
    expect(result.errorCode, isNull);
    expect(result.readFailed, isFalse);
  });

  test('0 にしたら取り消すだけで、登録し直さない（件数 0）', () async {
    repository.minutes = 0;

    final result = await apply(30, 0);

    expect(events, ['cancel:${_preId(d1)}']);
    expect(reservations, isEmpty);
    expect(result.action, PreMinutesAction.cancelOnly);
    expect(result.count, 0);
    expect(result.readFailed, isFalse);
    expect(repository.settingsReads, 0);  // reschedule は呼ばない
  });

  test('取り消しに失敗したら readFailed（登録し直しは続ける）', () async {
    repository
      ..minutes = 60
      ..rows = [row(d1, 'work'), row(d2, 'work')];
    failCancelIds = {_preId(d1)};

    final result = await apply(30, 60);

    expect(result.readFailed, isTrue);
    expect(result.count, 2);
    expect(reservations[_preId(d2)], at(d2, 14, 0));
  });

  test('登録し直しの readFailed・errorCode をそのまま返す', () async {
    repository.minutes = 60;
    scheduleErrorById = {_preId(d1): 'EXACT_ALARM_DENIED'};

    final denied = await apply(30, 60);

    expect(denied.errorCode, 'EXACT_ALARM_DENIED');
    expect(denied.readFailed, isFalse);

    scheduleErrorById = {};
    repository.failSettings = true;

    final readFailed = await apply(30, 60);

    expect(readFailed.readFailed, isTrue);
    expect(readFailed.count, 0);
    expect(readFailed.errorCode, isNull);
  });

  // N239 5b（D10）：分数の変更と reschedule・確定が重なっても、最後の予約は新しい分数のとおりになる
  // どのテストも、分数の変更の前は d1（15:00 開始）に 30 分前（14:30）の pre が予約されている
  group('reschedule・確定と重なったとき', () {
    /// 条件が成り立つまで待つ（止まったら失敗にする）
    Future<void> waitUntil(bool Function() condition) async {
      for (var i = 0; i < 200 && !condition(); i++) {
        await Future<void>.delayed(Duration.zero);
      }
      expect(condition(), isTrue);
    }

    test('0 にしたとき、30 分を読んで止まっている R と重なっても、最後の予約に d1 は残らない', () async {
      final gate = Completer<void>();
      repository.patternsGate = gate;
      final rescheduling = PreAlarmRescheduleService.reschedule();
      await waitUntil(() => repository.patternsReads == 1);  // R は 30 分と d1 の出勤を読んだ

      repository.minutes = 0;  // 呼び出し元が 0 を保存した
      final applying = apply(30, 0);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final cancelsWhileRWaiting = events.where((e) => e.startsWith('cancel:')).length;

      gate.complete();
      await rescheduling;
      final result = await applying;

      expect(reservations.containsKey(_preId(d1)), isFalse);  // 0 にしたので鳴らない
      expect(cancelsWhileRWaiting, 0);  // R が終わるまで取り消さなかった
      expect(result.action, PreMinutesAction.cancelOnly);
    });

    test('60 分にしたとき、30 分を読んで止まっている R と重なっても、最後の d1 は 14:00 で、取り消しのあとに 14:30 で登録しない', () async {
      final gate = Completer<void>();
      repository.patternsGate = gate;
      final rescheduling = PreAlarmRescheduleService.reschedule();
      await waitUntil(() => repository.patternsReads == 1);

      repository.minutes = 60;
      final applying = apply(30, 60);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final cancelsWhileRWaiting = events.where((e) => e.startsWith('cancel:')).length;

      gate.complete();
      await rescheduling;
      final result = await applying;

      expect(reservations[_preId(d1)], at(d1, 14, 0));
      // 最後の予約は、ロックがなくても後から走る R が 60 分で登録し直して 14:00 になるため、順番も見る（H8）
      final firstCancel = alarmLog.indexWhere((entry) => entry.kind == 'cancel' && entry.id == _preId(d1));
      expect(firstCancel, isNot(-1));
      final d1SchedulesAfterCancel = [
        for (final entry in alarmLog.skip(firstCancel + 1))
          if (entry.kind == 'schedule' && entry.id == _preId(d1)) entry.atMs,
      ];
      expect(d1SchedulesAfterCancel, everyElement(at(d1, 14, 0)));
      expect(cancelsWhileRWaiting, 0);
      expect(result.count, 1);
    });

    test('0 にしたとき、30 分を読んだ確定がロックを持っていても、最後の予約に d1 は残らない', () async {
      final gate = Completer<void>();
      repository.replaceGate = gate;
      final confirming = ConfirmShiftsService.confirm(repository: repository, patternMap: {d1: work});
      await waitUntil(() => repository.replaceCalls == 1);  // 確定は 30 分を読んで、書く手前で止まっている

      repository.minutes = 0;
      final applying = apply(30, 0);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final rowsReadsWhileConfirming = repository.rowsReads;

      gate.complete();
      final confirmed = await confirming;
      await applying;

      expect(reservations.containsKey(_preId(d1)), isFalse);
      expect(confirmed.status, ConfirmShiftsStatus.saved);
      expect(rowsReadsWhileConfirming, 0);  // 確定が終わるまでシフトを読まなかった
    });

    test('ロック待ちの R（まだ読んでいない）と重なっても、最後の d1 は新しい分数（14:00）', () async {
      final release = Completer<void>();
      final holder = PreAlarmLock.run('ほかの処理', () => release.future);
      final rescheduling = PreAlarmRescheduleService.reschedule();  // ロック待ち（まだ読んでいない）

      repository.minutes = 60;
      final applying = apply(30, 60);

      release.complete();
      await holder;
      final rescheduled = await rescheduling;
      final result = await applying;

      expect(reservations[_preId(d1)], at(d1, 14, 0));
      expect(rescheduled.count, 1);  // ロック待ちの R も、保存のあとの 60 分を読んだ
      expect(result.count, 1);
      expect(repository.settingsReads, 2);  // R と、分数の変更の中の登録し直し
    });

    test('分数の変更がロックを持っている間は、R は読み始めない', () async {
      final gate = Completer<void>();
      repository
        ..minutes = 60
        ..rowsGate = gate;
      final applying = apply(30, 60);
      await waitUntil(() => repository.rowsReads == 1);  // 分数の変更がシフトを読もうとして止まっている

      final rescheduling = PreAlarmRescheduleService.reschedule();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final settingsReadsWhileApplying = repository.settingsReads;

      gate.complete();
      await applying;
      await rescheduling;

      expect(reservations[_preId(d1)], at(d1, 14, 0));
      expect(settingsReadsWhileApplying, 0);  // R はまだ読んでいなかった
      expect(repository.settingsReads, 2);  // 分数の変更の中の登録し直しと、そのあとの R
    });
  });
}
