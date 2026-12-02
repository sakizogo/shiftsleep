// N209 5/5：設定画面の「📦 記録の書き出し・読み込み」の欄とダイアログのテスト
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/services/data_transfer_format.dart';
import 'package:shiftsleep/services/data_transfer_service.dart';
import 'package:shiftsleep/services/data_transfer_store.dart';
import 'package:shiftsleep/services/device_state_reset.dart';
import 'package:shiftsleep/services/document_channel.dart';
import 'package:shiftsleep/widgets/data_transfer_section.dart';

const _t = '2026-12-01T09:10:00.000';
final _exportedAt = DateTime.utc(2026, 11, 30, 0, 12);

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

/// この端末（睡眠 2 件・シフト 3 日）
TransferExportData _deviceData() => (
      tables: {
        'sleep_records': [_sleep('s1'), _sleep('s2')],
        'shifts': [_shift('h1', 1), _shift('h2', 2), _shift('h3', 3)],
      },
      prefs: const {},
    );

/// ファイル（睡眠 1 件・シフト 4 日）
Uint8List _fileBytes() => Uint8List.fromList(utf8.encode(buildTransferJson(
      tables: {
        'sleep_records': [_sleep('f1')],
        'shifts': [_shift('g1', 1), _shift('g2', 2), _shift('g3', 3), _shift('g4', 4)],
      },
      prefs: const {},
      appVersion: '1.0.0+4',
      dbVersion: 19,
      exportedAt: _exportedAt,
    )));

DeviceStateResetResult _resetResult(DeviceStateAlarmOutcome outcome) => (
      keysRemoved: true,
      markerCleared: false,
      recordDeleted: false,
      alarmOutcome: outcome,
      messages: deviceStateResetMessages(DeviceStateResetReason.dataImport, outcome),
    );

/// 偽物の外部。呼ばれた順を calls に残す。Exception を入れると投げる、Completer を入れると完了まで待つ
class _Fake {
  final List<String> calls = [];

  Object isSleeping = false;
  Object? readForExport = _deviceData();
  Object? backupPrefs = const TransferPrefsBackup({});
  Object replaceDb = TransferDbWriteResult.written;
  Object writePrefs = TransferPrefsWriteResult.written;
  Object createDocument = DocumentSaveOutcome.saved;
  Object openDocument = DocumentOpenResult.opened(_fileBytes());
  Object resetDeviceState = _resetResult(DeviceStateAlarmOutcome.registered);
  Object autoGenerateAccruals = 0;

  Future<T> _answer<T>(String name, Object? value) async {
    calls.add(name);
    if (value is Exception) throw value;
    if (value is Completer) return await value.future as T;
    return value as T;
  }

  DataTransferService service() => DataTransferService(DataTransferDeps(
        isSleeping: () => _answer('isSleeping', isSleeping),
        readForExport: () => _answer('readForExport', readForExport),
        backupPrefs: () => _answer('backupPrefs', backupPrefs),
        replaceDb: (_) => _answer('replaceDb', replaceDb),
        writePrefs: (_, __) => _answer('writePrefs', writePrefs),
        createDocument: ({required fileName, required mimeType, required bytes}) =>
            _answer('createDocument', createDocument),
        openDocument: () => _answer('openDocument', openDocument),
        appVersion: () => _answer('appVersion', '1.0.0+4'),
        resetDeviceState: () => _answer('resetDeviceState', resetDeviceState),
        autoGenerateAccruals: () => _answer('autoGenerateAccruals', autoGenerateAccruals),
        closeDatabase: () => _answer('closeDatabase', null),
        now: () => DateTime(2026, 12, 2, 9, 30),
      ));
}

void main() {
  late _Fake fake;
  late int draftDays;

  setUp(() {
    fake = _Fake();
    draftDays = 0;
  });

  Future<void> pumpSection(
    WidgetTester tester, {
    bool enabled = true,
    bool sleeping = false,
    bool ringing = false,
    double scale = 1.0,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        // ダイアログにも文字の大きさが効くように、MaterialApp の builder で包む
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: Scaffold(
          body: SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: DataTransferSection(
                enabled: enabled,
                isSleeping: sleeping,
                isAlarmRinging: ringing,
                pendingDraftCount: () => draftDays,
                service: fake.service(),
                exitApp: () async => fake.calls.add('exitApp'),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// スピナーが回っている間は pumpAndSettle が終わらないので、決まった時間だけ進める
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Finder button(String label) => find.widgetWithText(FilledButton, label);
  bool canPress(WidgetTester tester, String label) => tester.widget<FilledButton>(button(label)).onPressed != null;
  Finder inDialog(Finder finder) => find.descendant(of: find.byType(AlertDialog), matching: finder);

  /// 読み込みを押して、確認ダイアログまで進める
  Future<void> openConfirm(WidgetTester tester) async {
    await tester.tap(button(dataImportButtonLabel));
    await settle(tester);
    expect(find.text(importConfirmTitle), findsOneWidget);
  }

  group('押せる・押せないの表示', () {
    testWidgets('見出し・説明・2 つのボタン（押せる）', (tester) async {
      await pumpSection(tester);
      expect(find.text(dataTransferSectionTitle), findsOneWidget);
      expect(find.text(dataTransferSectionDescription), findsOneWidget);
      expect(canPress(tester, dataExportButtonLabel), isTrue);
      expect(canPress(tester, dataImportButtonLabel), isTrue);
      expect(find.text(dataTransferSleepingNote), findsNothing);
      expect(find.text(dataTransferRingingNote), findsNothing);
    });

    testWidgets('ボタンは Wong の Blue と白い文字', (tester) async {
      await pumpSection(tester);
      final style = tester.widget<FilledButton>(button(dataExportButtonLabel)).style!;
      expect(style.backgroundColor!.resolve({}), const Color(0xFF0072B2));
      expect(style.foregroundColor!.resolve({}), Colors.white);
    });

    testWidgets('設定を読み込めていない・アラームの処理中（enabled が false）は両方押せない', (tester) async {
      await pumpSection(tester, enabled: false);
      expect(canPress(tester, dataExportButtonLabel), isFalse);
      expect(canPress(tester, dataImportButtonLabel), isFalse);
    });

    testWidgets('睡眠中は両方押せず、理由を文字で出す', (tester) async {
      await pumpSection(tester, sleeping: true);
      expect(canPress(tester, dataExportButtonLabel), isFalse);
      expect(canPress(tester, dataImportButtonLabel), isFalse);
      expect(find.text(dataTransferSleepingNote), findsOneWidget);
    });

    testWidgets('アラームが鳴っている間は読み込みだけ押せず、理由を文字で出す', (tester) async {
      await pumpSection(tester, ringing: true);
      expect(canPress(tester, dataExportButtonLabel), isTrue);
      expect(canPress(tester, dataImportButtonLabel), isFalse);
      expect(find.text(dataTransferRingingNote), findsOneWidget);
    });

    testWidgets('睡眠中で鳴っているときは、睡眠中の理由だけを出す', (tester) async {
      await pumpSection(tester, sleeping: true, ringing: true);
      expect(find.text(dataTransferSleepingNote), findsOneWidget);
      expect(find.text(dataTransferRingingNote), findsNothing);
    });
  });

  group('書き出し', () {
    testWidgets('処理中はスピナーと「書き出し中…」、もう 1 つも押せない。終わったら ✅ の SnackBar', (tester) async {
      final saving = Completer<DocumentSaveOutcome>();
      fake.createDocument = saving;
      await pumpSection(tester);
      await tester.tap(button(dataExportButtonLabel));
      await tester.pump();
      expect(find.text(dataExportBusyLabel), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(canPress(tester, dataImportButtonLabel), isFalse);

      saving.complete(DocumentSaveOutcome.saved);
      await settle(tester);
      expect(find.text('✅ 記録を書き出しました（睡眠 2 件・シフト 3 日ほか）'), findsOneWidget);
      expect(find.text(dataExportBusyLabel), findsNothing);
      expect(canPress(tester, dataExportButtonLabel), isTrue);
      expect(canPress(tester, dataImportButtonLabel), isTrue);
    });

    testWidgets('キャンセルなら SnackBar を出さない', (tester) async {
      fake.createDocument = DocumentSaveOutcome.cancelled;
      await pumpSection(tester);
      await tester.tap(button(dataExportButtonLabel));
      await settle(tester);
      expect(find.byType(SnackBar), findsNothing);
    });

    testWidgets('書けなければ ⚠️ の SnackBar', (tester) async {
      fake.createDocument = DocumentSaveOutcome.writeFailed;
      await pumpSection(tester);
      await tester.tap(button(dataExportButtonLabel));
      await settle(tester);
      expect(find.text(dataExportFailedText), findsOneWidget);
    });

    testWidgets('未確定のシフトがあれば先に知らせる。［やめる］なら書き出さない', (tester) async {
      draftDays = 3;
      await pumpSection(tester);
      await tester.tap(button(dataExportButtonLabel));
      await settle(tester);
      expect(find.text(draftExportDialogTitle), findsOneWidget);
      expect(find.text(draftExportDialogBody(3)), findsOneWidget);
      expect(draftExportDialogBody(3), 'シフト管理に未確定の変更が 3 日分あります。書き出すのは確定したシフトだけです');

      await tester.tap(find.text(draftExportCancelLabel));
      await settle(tester);
      expect(find.text(draftExportDialogTitle), findsNothing);
      expect(fake.calls, isNot(contains('createDocument')));
      expect(canPress(tester, dataExportButtonLabel), isTrue);
    });

    testWidgets('未確定の注意で［このまま書き出す］なら書き出す', (tester) async {
      draftDays = 2;
      await pumpSection(tester);
      await tester.tap(button(dataExportButtonLabel));
      await settle(tester);
      await tester.tap(find.text(draftExportContinueLabel));
      await settle(tester);
      expect(fake.calls, contains('createDocument'));
      expect(find.text('✅ 記録を書き出しました（睡眠 2 件・シフト 3 日ほか）'), findsOneWidget);
    });

    testWidgets('未確定のシフトがなければ注意を出さずに書き出す', (tester) async {
      await pumpSection(tester);
      await tester.tap(button(dataExportButtonLabel));
      await settle(tester);
      expect(find.text(draftExportDialogTitle), findsNothing);
      expect(fake.calls, contains('createDocument'));
    });
  });

  group('読み込み：確認まで', () {
    testWidgets('ファイルを選ぶ画面でキャンセルしたら何も出さない', (tester) async {
      fake.openDocument = DocumentOpenResult.cancelled;
      await pumpSection(tester);
      await tester.tap(button(dataImportButtonLabel));
      await settle(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.byType(SnackBar), findsNothing);
      expect(canPress(tester, dataImportButtonLabel), isTrue);
    });

    testWidgets('読み込めないファイルなら ⚠️ の SnackBar（確認ダイアログは出さない）', (tester) async {
      fake.openDocument = DocumentOpenResult.opened(Uint8List.fromList(utf8.encode('{"format":')));
      await pumpSection(tester);
      await tester.tap(button(dataImportButtonLabel));
      await settle(tester);
      expect(find.text(transferFileBrokenText), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('処理中はスピナーと「読み込み中…」、もう 1 つも押せない', (tester) async {
      final opening = Completer<DocumentOpenResult>();
      fake.openDocument = opening;
      await pumpSection(tester);
      await tester.tap(button(dataImportButtonLabel));
      await tester.pump();
      expect(find.text(dataImportBusyLabel), findsOneWidget);
      expect(canPress(tester, dataExportButtonLabel), isFalse);
      opening.complete(DocumentOpenResult.cancelled);
      await settle(tester);
      expect(find.text(dataImportBusyLabel), findsNothing);
    });

    testWidgets('確認ダイアログ：置き換えの注意・書き出した日時・件数（この端末 → ファイル）', (tester) async {
      await pumpSection(tester);
      await openConfirm(tester);
      expect(inDialog(find.textContaining(importConfirmLeadBold)), findsOneWidget);
      expect(inDialog(find.text('ファイル：${dataImportExportedAtText(_exportedAt)}')), findsOneWidget);
      expect(inDialog(find.text('睡眠の記録：2 件 → 1 件')), findsOneWidget);
      expect(inDialog(find.text('シフト：3 日 → 4 日')), findsOneWidget);
      expect(inDialog(find.text('有給の付与：0 件 → 0 件')), findsOneWidget);
      expect(inDialog(find.text(importConfirmSettingsNote)), findsOneWidget);
      expect(inDialog(find.text(importConfirmCloseNote)), findsOneWidget);
      expect(inDialog(find.textContaining('未確定のシフト')), findsNothing);
      for (final label in [importConfirmCancelLabel, importConfirmExportFirstLabel, importConfirmReplaceLabel]) {
        expect(inDialog(find.text(label)), findsOneWidget);
      }
    });

    testWidgets('「置き換えます」は太字', (tester) async {
      await pumpSection(tester);
      await openConfirm(tester);
      final rich = tester.widget<RichText>(inDialog(find.byWidgetPredicate(
        (w) => w is RichText && w.text.toPlainText().contains(importConfirmLeadBold),
      )));
      final spans = <TextSpan>[];
      rich.text.visitChildren((span) {
        if (span is TextSpan && span.text == importConfirmLeadBold) spans.add(span);
        return true;
      });
      expect(spans.single.style!.fontWeight, FontWeight.w700);
    });

    testWidgets('［置き換える］は Wong の Blue と白い文字', (tester) async {
      await pumpSection(tester);
      await openConfirm(tester);
      final style = tester.widget<FilledButton>(find.widgetWithText(FilledButton, importConfirmReplaceLabel)).style!;
      expect(style.backgroundColor!.resolve({}), const Color(0xFF0072B2));
      expect(style.foregroundColor!.resolve({}), Colors.white);
    });

    testWidgets('未確定のシフトがあれば「未確定のシフト N 日分は消えます。」', (tester) async {
      draftDays = 4;
      await pumpSection(tester);
      await openConfirm(tester);
      expect(inDialog(find.text('未確定のシフト 4 日分は消えます。')), findsOneWidget);
    });

    testWidgets('［やめる］なら置き換えない', (tester) async {
      await pumpSection(tester);
      await openConfirm(tester);
      await tester.tap(find.text(importConfirmCancelLabel));
      await settle(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(fake.calls, isNot(contains('replaceDb')));
      expect(fake.calls, isNot(contains('backupPrefs')));
      expect(canPress(tester, dataImportButtonLabel), isTrue);
    });

    testWidgets('［先に書き出す］は書き出して SnackBar を出し、同じ確認ダイアログに戻る', (tester) async {
      await pumpSection(tester);
      await openConfirm(tester);
      await tester.tap(find.text(importConfirmExportFirstLabel));
      await settle(tester);
      expect(fake.calls, contains('createDocument'));
      expect(find.text('✅ 記録を書き出しました（睡眠 2 件・シフト 3 日ほか）'), findsOneWidget);
      expect(find.text(importConfirmTitle), findsOneWidget);
      expect(inDialog(find.text('シフト：3 日 → 4 日')), findsOneWidget);
      expect(fake.calls, isNot(contains('replaceDb')));
    });

    testWidgets('［先に書き出す］がキャンセル・失敗でも確認ダイアログに戻る', (tester) async {
      for (final answer in [DocumentSaveOutcome.cancelled, DocumentSaveOutcome.writeFailed]) {
        fake = _Fake()..createDocument = answer;
        await pumpSection(tester);
        await openConfirm(tester);
        await tester.tap(find.text(importConfirmExportFirstLabel));
        await settle(tester);
        expect(find.text(importConfirmTitle), findsOneWidget, reason: answer.name);
        await tester.tap(find.text(importConfirmCancelLabel));
        await settle(tester);
      }
    });

    testWidgets('［先に書き出す］で未確定の注意を［やめる］にしても確認ダイアログに戻る', (tester) async {
      draftDays = 1;
      await pumpSection(tester);
      await openConfirm(tester);
      await tester.tap(find.text(importConfirmExportFirstLabel));
      await settle(tester);
      expect(find.text(draftExportDialogTitle), findsOneWidget);
      await tester.tap(find.text(draftExportCancelLabel));
      await settle(tester);
      expect(fake.calls, isNot(contains('createDocument')));
      expect(find.text(importConfirmTitle), findsOneWidget);
    });
  });

  group('読み込み：置き換え', () {
    testWidgets('置き換えている間は閉じられない「読み込み中…」', (tester) async {
      final replacing = Completer<TransferDbWriteResult>();
      fake.replaceDb = replacing;
      await pumpSection(tester);
      await openConfirm(tester);
      await tester.tap(find.text(importConfirmReplaceLabel));
      await settle(tester);
      expect(inDialog(find.text(dataImportBusyLabel)), findsOneWidget);

      await tester.tapAt(const Offset(5, 5));  // 外を押しても閉じない
      await settle(tester);
      await tester.state<NavigatorState>(find.byType(Navigator).last).maybePop();  // 戻るでも閉じない
      await settle(tester);
      expect(inDialog(find.text(dataImportBusyLabel)), findsOneWidget);

      replacing.complete(TransferDbWriteResult.failed);
      await settle(tester);
    });

    testWidgets('stopped なら「読み込み中…」を閉じて SnackBar（完了ダイアログは出さない）', (tester) async {
      fake.replaceDb = TransferDbWriteResult.failed;
      await pumpSection(tester);
      await openConfirm(tester);
      await tester.tap(find.text(importConfirmReplaceLabel));
      await settle(tester);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text(dataImportFailedText), findsOneWidget);
      expect(find.text(dataImportCompletedText), findsNothing);
      expect(fake.calls, isNot(contains('exitApp')));
      expect(canPress(tester, dataImportButtonLabel), isTrue);
    });

    testWidgets('確認のあいだに睡眠中になったら、止めた知らせの SnackBar', (tester) async {
      await pumpSection(tester);
      await openConfirm(tester);
      fake.isSleeping = true;
      await tester.tap(find.text(importConfirmReplaceLabel));
      await settle(tester);
      expect(find.text(dataImportBecameSleepingText), findsOneWidget);
      expect(fake.calls, isNot(contains('replaceDb')));
    });

    testWidgets('completed なら閉じられない完了ダイアログ。知らせを並べる', (tester) async {
      fake.writePrefs = TransferPrefsWriteResult.failedRestored;
      fake.resetDeviceState = _resetResult(DeviceStateAlarmOutcome.failed);
      await pumpSection(tester);
      await openConfirm(tester);
      await tester.tap(find.text(importConfirmReplaceLabel));
      await settle(tester);
      expect(find.text(dataImportCompletedText), findsOneWidget);
      expect(inDialog(find.text(dataImportPrefsFailedText)), findsOneWidget);
      expect(inDialog(find.text('$deviceStateImportedPrefix$deviceStateNothingToRegisterText')), findsOneWidget);
      expect(inDialog(find.text(deviceStateRescheduleFailedText)), findsOneWidget);
      expect(inDialog(find.text(dataImportBusyLabel)), findsNothing);
      expect(inDialog(find.widgetWithText(FilledButton, importCompletedCloseLabel)), findsOneWidget);
      expect(inDialog(find.text(importConfirmCancelLabel)), findsNothing);

      await tester.tapAt(const Offset(5, 5));
      await settle(tester);
      await tester.state<NavigatorState>(find.byType(Navigator).last).maybePop();
      await settle(tester);
      expect(find.text(dataImportCompletedText), findsOneWidget);
      expect(fake.calls, isNot(contains('exitApp')));
    });

    testWidgets('［アプリを閉じる］で DB を閉じてからアプリを閉じる', (tester) async {
      await pumpSection(tester);
      await openConfirm(tester);
      await tester.tap(find.text(importConfirmReplaceLabel));
      await settle(tester);
      expect(fake.calls, isNot(contains('closeDatabase')));
      await tester.tap(find.text(importCompletedCloseLabel));
      await settle(tester);
      expect(fake.calls.sublist(fake.calls.length - 2), ['closeDatabase', 'exitApp']);
      expect(fake.calls, containsAllInOrder(['backupPrefs', 'replaceDb', 'writePrefs', 'resetDeviceState', 'autoGenerateAccruals', 'closeDatabase', 'exitApp']));
    });
  });

  group('文字の大きさ 2.0 倍・幅 360dp', () {
    Future<void> useNarrowScreen(WidgetTester tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
    }

    testWidgets('欄（普段・睡眠中・処理中）が崩れない', (tester) async {
      await useNarrowScreen(tester);
      await pumpSection(tester, scale: 2.0, sleeping: true);
      expect(tester.takeException(), isNull);
      await pumpSection(tester, scale: 2.0, ringing: true);
      expect(tester.takeException(), isNull);
      fake.createDocument = Completer<DocumentSaveOutcome>();
      await pumpSection(tester, scale: 2.0);
      await tester.tap(button(dataExportButtonLabel));
      await tester.pump();
      expect(find.text(dataExportBusyLabel), findsOneWidget);
      expect(tester.takeException(), isNull);
      (fake.createDocument as Completer<DocumentSaveOutcome>).complete(DocumentSaveOutcome.cancelled);
      await settle(tester);
    });

    testWidgets('未確定の注意・確認ダイアログが崩れない', (tester) async {
      await useNarrowScreen(tester);
      draftDays = 12;
      await pumpSection(tester, scale: 2.0);
      await tester.tap(button(dataExportButtonLabel));
      await settle(tester);
      expect(find.text(draftExportDialogTitle), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text(draftExportCancelLabel));
      await settle(tester);

      await openConfirm(tester);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text(importConfirmCancelLabel));
      await settle(tester);
    });

    testWidgets('完了ダイアログが崩れない', (tester) async {
      await useNarrowScreen(tester);
      fake.writePrefs = TransferPrefsWriteResult.failedNotRestored;
      fake.resetDeviceState = _resetResult(DeviceStateAlarmOutcome.failed);
      fake.autoGenerateAccruals = Exception('vacation');
      await pumpSection(tester, scale: 2.0);
      await openConfirm(tester);
      await tester.tap(find.text(importConfirmReplaceLabel));
      await settle(tester);
      expect(find.text(dataImportCompletedText), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
