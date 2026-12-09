// N239 5a：PreMinutesChangeService.apply（設定の保存で分数が変わったときに pre を合わせる）のテスト
//
// settings_screen_latest.dart の _applyPreMinutesChange から移したときに、動きが変わっていないことを確かめる
// DB は偽物（_FakeShiftRepository）。reschedule にも同じ偽物を渡す（shiftRepositoryForTest）
// アラームの MethodChannel は偽物で、取り消し・登録を順番に記録する。ON/OFF は SharedPreferences のモック
// 分数の保存は呼び出し元で先に行うので、偽物の DB の分数は「保存後の分数」にしておく
// 実際の時計で「過去」と判定されないよう、出勤日は明後日以降にする（取り消しの範囲を見るときだけ昨日）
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
    if (failRows) throw Exception('shifts read failed');
    final first = _dateStr(startDate);
    final last = _dateStr(endDate);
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
  late List<String> events;  // 'cancel:ID'・'schedule:ID' を呼んだ順に
  late Map<int, int> reservations;  // 最後に残っている予約（ID → 鳴る時刻）
  late Set<int> failCancelIds;  // この ID の取り消しでネイティブが失敗する（cancelPreAlarm は false）
  late Map<int, String> scheduleErrorById;  // この ID の登録でネイティブが返すエラーコード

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
      } else if (call.method == 'cancelAlarmWithAlarmManager') {
        events.add('cancel:$id');
        if (failCancelIds.contains(id)) throw PlatformException(code: 'CANCEL_FAILED');
        reservations.remove(id);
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
}
