// N209 4/5：記録の書き出し・読み込みの流れ全体のテスト
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/services/data_transfer_format.dart';
import 'package:shiftsleep/services/data_transfer_service.dart';
import 'package:shiftsleep/services/data_transfer_store.dart';
import 'package:shiftsleep/services/device_state_reset.dart';
import 'package:shiftsleep/services/document_channel.dart';

const _t = '2026-12-01T09:10:00.000';
final _now = DateTime(2026, 12, 2, 9, 30);

Map<String, Object?> _sleep(String id) => {
      'id': id, 'sleep_date': _t, 'sleep_start_time': _t, 'sleep_start_auto': 1, 'sleep_end_time': _t,
      'sleep_end_auto': 1, 'wake_up_type': 'alarm', 'duration_minutes': 60, 'modified_count': 0,
      'last_modified_at': _t, 'can_edit_until': _t, 'created_at': _t, 'updated_at': _t, 'sleep_role': 'primary',
    };

/// シフトは日付ごとに 1 行（day は 12 月の日）
Map<String, Object?> _shift(String id, int day) => {
      'id': id,
      'shift_date': '2026-12-${day.toString().padLeft(2, '0')}',
      'pattern_id': 'default_off_day',
      'created_at': _t,
      'updated_at': _t,
    };

/// この端末の記録（睡眠 2 件・シフト 3 日）
TransferExportData _deviceData() => (
      tables: {
        'sleep_records': [_sleep('s1'), _sleep('s2')],
        'shifts': [_shift('h1', 1), _shift('h2', 2), _shift('h3', 3)],
      },
      prefs: {'is_alarm_enabled': true, 'alarm_volume_percent': 70},
    );

/// ファイル（睡眠 1 件・シフト 4 日）
Uint8List _fileBytes({int formatVersion = 1}) {
  final json = buildTransferJson(
    tables: {
      'sleep_records': [_sleep('f1')],
      'shifts': [_shift('g1', 1), _shift('g2', 2), _shift('g3', 3), _shift('g4', 4)],
    },
    prefs: {'is_alarm_enabled': false},
    appVersion: '1.0.0+4',
    dbVersion: 19,
    exportedAt: DateTime.utc(2026, 11, 30, 0, 12),
  ).replaceFirst('"format_version": 1', '"format_version": $formatVersion');
  return Uint8List.fromList(utf8.encode(json));
}

TransferPayload _payload() => (parseTransferBytes(_fileBytes()) as TransferParseOk).payload;

const _backup = TransferPrefsBackup({'is_alarm_enabled': true});

DeviceStateResetResult _resetResult(DeviceStateAlarmOutcome outcome) => (
      keysRemoved: true,
      markerCleared: false,
      recordDeleted: false,
      alarmOutcome: outcome,
      messages: deviceStateResetMessages(DeviceStateResetReason.dataImport, outcome),
    );

/// 偽物の外部。呼ばれた順を calls に残す。返事は各フィールドで決める（Exception を入れると投げる）
class _Fake {
  final List<String> calls = [];

  Object isSleeping = false;
  Object? readForExport = _deviceData();
  Object? backupPrefs = _backup;
  Object replaceDb = TransferDbWriteResult.written;
  Object writePrefs = TransferPrefsWriteResult.written;
  Object createDocument = DocumentSaveOutcome.saved;
  Object openDocument = DocumentOpenResult.opened(_fileBytes());
  Object? appVersion = '1.0.0+4';
  Object resetDeviceState = _resetResult(DeviceStateAlarmOutcome.registered);
  Object autoGenerateAccruals = 2;
  Object? closeDatabase;

  /// 渡されたもの
  ({String fileName, String mimeType, Uint8List bytes})? created;
  TransferPayload? replacedWith;
  ({Map<String, Object?> values, TransferPrefsBackup backup})? prefsWritten;

  Future<T> _answer<T>(String name, Object? value) async {
    calls.add(name);
    if (value is Exception) throw value;
    return value as T;
  }

  DataTransferDeps deps() => DataTransferDeps(
        isSleeping: () => _answer('isSleeping', isSleeping),
        readForExport: () => _answer('readForExport', readForExport),
        backupPrefs: () => _answer('backupPrefs', backupPrefs),
        replaceDb: (payload) {
          replacedWith = payload;
          return _answer('replaceDb', replaceDb);
        },
        writePrefs: (values, backup) {
          prefsWritten = (values: values, backup: backup);
          return _answer('writePrefs', writePrefs);
        },
        createDocument: ({required fileName, required mimeType, required bytes}) {
          created = (fileName: fileName, mimeType: mimeType, bytes: bytes);
          return _answer('createDocument', createDocument);
        },
        openDocument: () => _answer('openDocument', openDocument),
        appVersion: () => _answer('appVersion', appVersion),
        resetDeviceState: () => _answer('resetDeviceState', resetDeviceState),
        autoGenerateAccruals: () => _answer('autoGenerateAccruals', autoGenerateAccruals),
        closeDatabase: () => _answer('closeDatabase', closeDatabase),
        now: () => _now,
      );
}

/// DB・prefs に書く呼び出し
const _writes = ['backupPrefs', 'replaceDb', 'writePrefs', 'resetDeviceState', 'autoGenerateAccruals'];

/// 何も変えずに止めた（record の中の List は == で中身を比べないので、分けて確かめる）
void _expectStopped(DataImportResult result, String text) {
  expect(result.outcome, DataImportOutcome.stopped);
  expect(result.messages, [(text: text, warning: true)]);
}

void main() {
  late _Fake fake;
  late DataTransferService service;

  setUp(() {
    fake = _Fake();
    service = DataTransferService(fake.deps());
  });

  group('文言', () {
    test('書き出せたときは件数を入れる', () {
      expect(
        dataExportSavedText((sleepRecords: 120, shifts: 300, shiftPatterns: 5, calendarEvents: 0, vacationUsage: 0, vacationAccruals: 0)),
        '✅ 記録を書き出しました（睡眠 120 件・シフト 300 日ほか）',
      );
    });

    test('知らせの文言', () {
      expect(dataExportFailedText, '⚠️ 書き出せませんでした。保存先を変えてもう一度お試しください');
      expect(dataImportBecameSleepingText, '⚠️ 睡眠中になったため読み込みをやめました');
      expect(dataImportFailedText, '⚠️ 読み込めませんでした。この端末の記録は元のままです');
      expect(dataImportCompletedText, '✅ 読み込みが完了しました。アプリを開き直してください');
      expect(dataImportPrefsFailedText, '⚠️ 一部の設定を読み込めませんでした');
      for (final text in [
        dataExportReadFailedText,
        dataImportOpenFailedText,
        dataImportDeviceReadFailedText,
        dataImportAccrualFailedText,
      ]) {
        expect(text.startsWith('⚠️'), isTrue, reason: text);
      }
    });

    test('書き出した日時は端末の時刻で出す・分は 2 桁・読めなければ分からないと出す', () {
      expect(dataImportExportedAtText(DateTime(2026, 12, 2, 9, 5).toUtc()), '2026/12/2 9:05 に書き出し');
      expect(dataImportExportedAtText(null), '書き出した日時は分かりません');
    });
  });

  group('exportRecords', () {
    test('睡眠中なら止める（DB も保存先の画面も使わない）', () async {
      fake.isSleeping = true;
      final result = await service.exportRecords();
      expect(result.outcome, DataExportOutcome.sleeping);
      expect(result.message, (text: dataExportSleepingText, warning: true));
      expect(fake.calls, ['isSleeping']);
    });

    test('睡眠中かどうかを確かめられなければ、睡眠中として止める', () async {
      fake.isSleeping = Exception('prefs');
      expect((await service.exportRecords()).outcome, DataExportOutcome.sleeping);
      expect(fake.calls, ['isSleeping']);
    });

    test('書けたら ✅ と書き出した件数。読む → バージョン → 保存先の順', () async {
      final result = await service.exportRecords();
      expect(result.outcome, DataExportOutcome.saved);
      expect(result.message, (text: '✅ 記録を書き出しました（睡眠 2 件・シフト 3 日ほか）', warning: false));
      expect(fake.calls, ['isSleeping', 'readForExport', 'appVersion', 'createDocument']);
    });

    test('ファイル名・MIME・中身（UTF-8 の JSON。確かめると通る）', () async {
      await service.exportRecords();
      final created = fake.created!;
      expect(created.fileName, 'shiftsleep-20261202-0930.json');
      expect(created.mimeType, 'application/json');
      final payload = (parseTransferBytes(created.bytes) as TransferParseOk).payload;
      expect(payload.appVersion, '1.0.0+4');
      expect(payload.dbVersion, 19);
      expect(payload.exportedAt, _now.toUtc());
      expect(payload.tables['sleep_records']!.map((r) => r['id']), ['s1', 's2']);
      expect(payload.prefs['alarm_volume_percent'], 70);
    });

    test('アプリのバージョンが読めなくても書き出す（app_version は null）', () async {
      for (final version in <Object?>[null, Exception('version')]) {
        fake.appVersion = version;
        expect((await service.exportRecords()).outcome, DataExportOutcome.saved);
        final payload = (parseTransferBytes(fake.created!.bytes) as TransferParseOk).payload;
        expect(payload.appVersion, isNull);
      }
    });

    test('キャンセル・二度押しは知らせない', () async {
      fake.createDocument = DocumentSaveOutcome.cancelled;
      expect(await service.exportRecords(), (outcome: DataExportOutcome.cancelled, message: null));
      fake.createDocument = DocumentSaveOutcome.alreadyActive;
      expect(await service.exportRecords(), (outcome: DataExportOutcome.alreadyActive, message: null));
    });

    test('書けなかった・そのほかの失敗・例外は ⚠️「書き出せませんでした…」', () async {
      for (final answer in <Object>[DocumentSaveOutcome.writeFailed, DocumentSaveOutcome.failed, Exception('channel')]) {
        fake.createDocument = answer;
        final result = await service.exportRecords();
        expect(result.outcome, DataExportOutcome.saveFailed, reason: '$answer');
        expect(result.message, (text: dataExportFailedText, warning: true));
      }
    });

    test('この端末の記録を読めなければ（null・例外）保存先の画面を開かない', () async {
      for (final answer in <Object?>[null, Exception('db')]) {
        fake.calls.clear();
        fake.readForExport = answer;
        final result = await service.exportRecords();
        expect(result.outcome, DataExportOutcome.readFailed);
        expect(result.message, (text: dataExportReadFailedText, warning: true));
        expect(fake.calls, ['isSleeping', 'readForExport']);
      }
    });

    test('書き出しでは DB・prefs に書かない', () async {
      await service.exportRecords();
      expect(fake.calls.where(_writes.contains), isEmpty);
    });
  });

  group('prepareImport（1 段目）', () {
    test('睡眠中なら止める（ファイルを選ぶ画面を開かない）', () async {
      fake.isSleeping = true;
      final result = await service.prepareImport();
      expect((result as DataImportPrepareStopped).message, (text: dataImportSleepingText, warning: true));
      expect(fake.calls, ['isSleeping']);
    });

    test('確かめられたら、ファイルとこの端末の件数・中身を返す', () async {
      final result = await service.prepareImport();
      final ready = result as DataImportReady;
      expect(ready.fileCounts.sleepRecords, 1);
      expect(ready.fileCounts.shifts, 4);
      expect(ready.deviceCounts.sleepRecords, 2);
      expect(ready.deviceCounts.shifts, 3);
      expect(ready.exportedAt, DateTime.utc(2026, 11, 30, 0, 12));
      expect(ready.payload.tables['sleep_records']!.single['id'], 'f1');
      expect(fake.calls, ['isSleeping', 'openDocument', 'readForExport']);
    });

    test('1 段目では DB・prefs に書かない', () async {
      await service.prepareImport();
      expect(fake.calls.where(_writes.contains), isEmpty);
    });

    test('キャンセル・二度押しは知らせずに止める', () async {
      for (final answer in [DocumentOpenResult.cancelled, DocumentOpenResult.alreadyActive]) {
        fake.calls.clear();
        fake.openDocument = answer;
        final result = await service.prepareImport();
        expect((result as DataImportPrepareStopped).message, isNull);
        expect(fake.calls, ['isSleeping', 'openDocument']);
      }
    });

    test('大きすぎる → 大きすぎるの知らせ', () async {
      fake.openDocument = DocumentOpenResult.tooLarge;
      final result = await service.prepareImport();
      expect((result as DataImportPrepareStopped).message, (text: transferFileTooLargeText, warning: true));
    });

    test('開けない（failed・例外）→ 開けなかったの知らせ', () async {
      for (final answer in <Object>[DocumentOpenResult.failed, Exception('channel')]) {
        fake.openDocument = answer;
        final result = await service.prepareImport();
        expect((result as DataImportPrepareStopped).message, (text: dataImportOpenFailedText, warning: true));
      }
    });

    test('壊れたファイル → 壊れているの知らせ（この端末の件数は読まない）', () async {
      fake.openDocument = DocumentOpenResult.opened(Uint8List.fromList(utf8.encode('{"format":')));
      final result = await service.prepareImport();
      expect((result as DataImportPrepareStopped).message, (text: transferFileBrokenText, warning: true));
      expect(fake.calls, ['isSleeping', 'openDocument']);
    });

    test('版が新しいファイル → アプリを更新してからの知らせ', () async {
      fake.openDocument = DocumentOpenResult.opened(_fileBytes(formatVersion: 2));
      final result = await service.prepareImport();
      expect((result as DataImportPrepareStopped).message, (text: transferFileNewerText, warning: true));
    });

    test('この端末の記録を読めなければ（null・例外）止める', () async {
      for (final answer in <Object?>[null, Exception('db')]) {
        fake.readForExport = answer;
        final result = await service.prepareImport();
        expect((result as DataImportPrepareStopped).message, (text: dataImportDeviceReadFailedText, warning: true));
      }
    });
  });

  group('replaceWithImport（2 段目）', () {
    test('DB → prefs → 片付け → 有給の自動生成の順。完了の知らせは片付けの文言', () async {
      final payload = _payload();
      final result = await service.replaceWithImport(payload);
      expect(result.outcome, DataImportOutcome.completed);
      expect(fake.calls, [
        'isSleeping',
        'backupPrefs',
        'replaceDb',
        'writePrefs',
        'resetDeviceState',
        'autoGenerateAccruals',
      ]);
      expect(result.messages, deviceStateResetMessages(DeviceStateResetReason.dataImport, DeviceStateAlarmOutcome.registered));
      expect(result.messages.first.text, startsWith('📦 記録を読み込みました。'));
    });

    test('ファイルの中身と控えをそのまま渡す', () async {
      final payload = _payload();
      await service.replaceWithImport(payload);
      expect(fake.replacedWith, same(payload));
      expect(fake.prefsWritten!.values, same(payload.prefs));
      expect(fake.prefsWritten!.backup, same(_backup));
    });

    test('もう一度確かめて睡眠中なら止める（何も変えない）', () async {
      fake.isSleeping = true;
      final result = await service.replaceWithImport(_payload());
      _expectStopped(result, dataImportBecameSleepingText);
      expect(fake.calls, ['isSleeping']);
    });

    test('睡眠中かどうかを確かめられなければ止める', () async {
      fake.isSleeping = Exception('prefs');
      final result = await service.replaceWithImport(_payload());
      expect(result.outcome, DataImportOutcome.stopped);
      expect(fake.calls, ['isSleeping']);
    });

    test('prefs を控えられなければ（null・例外）DB を置き換えない', () async {
      for (final answer in <Object?>[null, Exception('prefs')]) {
        fake.calls.clear();
        fake.backupPrefs = answer;
        final result = await service.replaceWithImport(_payload());
        _expectStopped(result, dataImportFailedText);
        expect(fake.calls, ['isSleeping', 'backupPrefs']);
      }
    });

    test('DB を置き換えられなければ（failed・例外）prefs・片付け・自動生成を呼ばない', () async {
      for (final answer in <Object>[TransferDbWriteResult.failed, Exception('db')]) {
        fake.calls.clear();
        fake.replaceDb = answer;
        final result = await service.replaceWithImport(_payload());
        _expectStopped(result, dataImportFailedText);
        expect(fake.calls, ['isSleeping', 'backupPrefs', 'replaceDb']);
      }
    });

    test('prefs を書けなければ（戻せた・戻しきれない・例外）⚠️ を足して続ける', () async {
      for (final answer in <Object>[
        TransferPrefsWriteResult.failedRestored,
        TransferPrefsWriteResult.failedNotRestored,
        Exception('prefs'),
      ]) {
        fake.calls.clear();
        fake.writePrefs = answer;
        final result = await service.replaceWithImport(_payload());
        expect(result.outcome, DataImportOutcome.completed, reason: '$answer');
        expect(result.messages.first, (text: dataImportPrefsFailedText, warning: true));
        expect(result.messages.where((m) => m.text == dataImportPrefsFailedText), hasLength(1));
        expect(fake.calls.last, 'autoGenerateAccruals');
      }
    });

    test('片付けの ⚠️（アラームを登録し直せなかった）もそのまま並べる', () async {
      fake.resetDeviceState = _resetResult(DeviceStateAlarmOutcome.failed);
      final result = await service.replaceWithImport(_payload());
      expect(result.messages.map((m) => m.text), [
        '$deviceStateImportedPrefix$deviceStateNothingToRegisterText',
        deviceStateRescheduleFailedText,
      ]);
    });

    test('片付けで例外が出たら、登録し直せなかった ⚠️ を足して自動生成へ進む', () async {
      fake.resetDeviceState = Exception('reset');
      final result = await service.replaceWithImport(_payload());
      expect(result.outcome, DataImportOutcome.completed);
      expect(result.messages, [(text: deviceStateRescheduleFailedText, warning: true)]);
      expect(fake.calls.last, 'autoGenerateAccruals');
    });

    test('有給の自動生成で例外が出たら ⚠️ を最後に足す（完了のまま）', () async {
      fake.autoGenerateAccruals = Exception('vacation');
      final result = await service.replaceWithImport(_payload());
      expect(result.outcome, DataImportOutcome.completed);
      expect(result.messages.last, (text: dataImportAccrualFailedText, warning: true));
    });

    test('知らせの並び：prefs → 片付け → 有給', () async {
      fake.writePrefs = TransferPrefsWriteResult.failedRestored;
      fake.resetDeviceState = _resetResult(DeviceStateAlarmOutcome.alarmOff);
      fake.autoGenerateAccruals = Exception('vacation');
      final result = await service.replaceWithImport(_payload());
      expect(result.messages.map((m) => m.text), [
        dataImportPrefsFailedText,
        '$deviceStateImportedPrefix$deviceStateAlarmOffText',
        dataImportAccrualFailedText,
      ]);
    });

    test('2 段目ではファイルを選ぶ画面・DB の読み込みを使わない', () async {
      await service.replaceWithImport(_payload());
      expect(fake.calls, isNot(contains('openDocument')));
      expect(fake.calls, isNot(contains('readForExport')));
    });
  });

  group('closeBeforeExit', () {
    test('DB を閉じる', () async {
      await service.closeBeforeExit();
      expect(fake.calls, ['closeDatabase']);
    });

    test('閉じられなくても例外を外に出さない', () async {
      fake.closeDatabase = Exception('close');
      await service.closeBeforeExit();
      expect(fake.calls, ['closeDatabase']);
    });
  });
}
