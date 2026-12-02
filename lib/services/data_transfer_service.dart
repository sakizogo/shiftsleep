// N209 4/5：記録の書き出し・読み込みの流れ全体
//
// - exportRecords：睡眠中なら止める → DB と prefs を読む → JSON → UTF-8 → 保存先に書く。結果と知らせの文言を返す
// - 読み込みは、画面の確認ダイアログをはさむので 2 段に分ける
//   1. prepareImport（選んで確かめる）：睡眠中なら止める → ファイルを選ぶ → 確かめる → この端末の件数を数える
//      DB・prefs には書かない（読むのはこの端末の件数だけ）
//   2. replaceWithImport（置き換える）：もう一度、睡眠中か確かめる → prefs を控える → DB を置き換える →
//      prefs を書く → 端末ごとの状態の片付け（DeviceStateReset.run(dataImport)）→ 有給の自動生成を 1 回
//      DB を置き換えたら、そのあとで何が失敗しても completed（アプリを閉じる）。知らせは完了ダイアログに並べる
// - closeBeforeExit：完了ダイアログの［アプリを閉じる］の前に DB を閉じる（アプリを閉じるのは画面）
// - 外部は DataTransferDeps で差し替えられる（テスト用）
// - 例外は外に出さない。例外の中身は debugPrint にだけ出す（文言には入れない）
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shiftsleep/database/database_helper.dart';
import 'package:shiftsleep/repositories/vacation_repository.dart';
import 'package:shiftsleep/services/data_transfer_format.dart';
import 'package:shiftsleep/services/data_transfer_store.dart';
import 'package:shiftsleep/services/device_state_reset.dart';
import 'package:shiftsleep/services/document_channel.dart';
import 'package:shiftsleep/services/sleep_preference_service.dart';

/// 知らせ（warning が true ならオレンジ。DeviceStateReset の知らせと同じ形）
typedef TransferMessage = ({String text, bool warning});

// ===== 書き出しの文言 =====

/// 書き出せたとき（件数は書き出した中身から数える）
String dataExportSavedText(TransferCounts counts) =>
    '✅ 記録を書き出しました（睡眠 ${counts.sleepRecords} 件・シフト ${counts.shifts} 日ほか）';

/// 保存先に書けなかったとき
const String dataExportFailedText = '⚠️ 書き出せませんでした。保存先を変えてもう一度お試しください';

/// この端末の記録を読めなかったとき（保存先の画面を開く前）
const String dataExportReadFailedText = '⚠️ 記録を読めなかったため、書き出せませんでした。もう一度お試しください';

/// 睡眠中のとき
const String dataExportSleepingText = '😴 睡眠中は書き出せません。起きてから操作してください';

// ===== 読み込みの文言 =====

/// 1 段目：睡眠中のとき
const String dataImportSleepingText = '😴 睡眠中は読み込めません。起きてから操作してください';

/// 1 段目：ファイルを開けなかったとき
const String dataImportOpenFailedText = '⚠️ ファイルを開けませんでした';

/// 1 段目：この端末の記録を読めなかったとき（件数を見せられないので、置き換えない）
const String dataImportDeviceReadFailedText = '⚠️ この端末の記録を読めなかったため、読み込めません。もう一度お試しください';

/// 2 段目：確認のあいだに睡眠中になったとき
const String dataImportBecameSleepingText = '⚠️ 睡眠中になったため読み込みをやめました';

/// 2 段目：DB を置き換えられなかったとき・prefs を控えられなかったとき（どちらも何も変えていない）
const String dataImportFailedText = '⚠️ 読み込めませんでした。この端末の記録は元のままです';

/// 完了ダイアログの見出し
const String dataImportCompletedText = '✅ 読み込みが完了しました。アプリを開き直してください';

/// 完了ダイアログ：prefs の一部を書けなかったとき（控えに戻せたかどうかは分けない）
const String dataImportPrefsFailedText = '⚠️ 一部の設定を読み込めませんでした';

/// 完了ダイアログ：有給の付与を作れなかったとき
const String dataImportAccrualFailedText = '⚠️ 有給の付与を作り直せませんでした。有給管理の画面で付与の記録を確かめてください';

/// 確認ダイアログの「いつ書き出したファイルか」（端末の時刻。読めなければ分からないと出す）
String dataImportExportedAtText(DateTime? exportedAt) {
  if (exportedAt == null) return '書き出した日時は分かりません';
  final local = exportedAt.toLocal();
  final minute = local.minute.toString().padLeft(2, '0');
  return '${local.year}/${local.month}/${local.day} ${local.hour}:$minute に書き出し';
}

// ===== 結果 =====

/// 書き出しの結果
enum DataExportOutcome {
  /// 書けた
  saved,

  /// 保存先の画面でキャンセルした（知らせない）
  cancelled,

  /// ほかの保存先の画面を開いている（二度押し。知らせない）
  alreadyActive,

  /// 睡眠中なので止めた
  sleeping,

  /// この端末の記録を読めなかった（保存先の画面は開いていない）
  readFailed,

  /// 保存先に書けなかった・そのほかの失敗
  saveFailed,
}

/// 書き出しの結果と知らせ（message が null なら知らせない）
typedef DataExportResult = ({DataExportOutcome outcome, TransferMessage? message});

/// 読み込み 1 段目の結果
sealed class DataImportPrepareResult {
  const DataImportPrepareResult();
}

/// 確認ダイアログを出せる
final class DataImportReady extends DataImportPrepareResult {
  /// 確かめ終えたファイルの中身（2 段目に渡す）
  final TransferPayload payload;

  /// ファイルの件数
  final TransferCounts fileCounts;

  /// この端末の件数
  final TransferCounts deviceCounts;

  const DataImportReady({required this.payload, required this.fileCounts, required this.deviceCounts});

  /// 書き出した日時（UTC。読めなければ null）
  DateTime? get exportedAt => payload.exportedAt;
}

/// 止めた（キャンセル・二度押しなら message は null）
final class DataImportPrepareStopped extends DataImportPrepareResult {
  final TransferMessage? message;

  const DataImportPrepareStopped([this.message]);
}

/// 読み込み 2 段目の結果
enum DataImportOutcome {
  /// DB を置き換えた（このあとアプリを閉じる。messages は完了ダイアログに並べる）
  completed,

  /// 何も変えずに止めた（messages は SnackBar で知らせる）
  stopped,
}

/// 読み込み 2 段目の結果と知らせ
typedef DataImportResult = ({DataImportOutcome outcome, List<TransferMessage> messages});

// ===== 外部 =====

/// 保存先に書く（DocumentChannel.createDocument と同じ形）
typedef CreateDocumentFn = Future<DocumentSaveOutcome> Function({
  required String fileName,
  required String mimeType,
  required Uint8List bytes,
});

/// 流れが使う外部（テストでは偽物に差し替える）
class DataTransferDeps {
  final Future<bool> Function() isSleeping;
  final Future<TransferExportData?> Function() readForExport;
  final Future<TransferPrefsBackup?> Function() backupPrefs;
  final Future<TransferDbWriteResult> Function(TransferPayload payload) replaceDb;
  final Future<TransferPrefsWriteResult> Function(Map<String, Object?> values, TransferPrefsBackup backup) writePrefs;
  final CreateDocumentFn createDocument;
  final Future<DocumentOpenResult> Function() openDocument;
  final Future<String?> Function() appVersion;
  final Future<DeviceStateResetResult> Function() resetDeviceState;
  final Future<int> Function() autoGenerateAccruals;
  final Future<void> Function() closeDatabase;
  final DateTime Function() now;

  const DataTransferDeps({
    required this.isSleeping,
    required this.readForExport,
    required this.backupPrefs,
    required this.replaceDb,
    required this.writePrefs,
    required this.createDocument,
    required this.openDocument,
    required this.appVersion,
    required this.resetDeviceState,
    required this.autoGenerateAccruals,
    required this.closeDatabase,
    required this.now,
  });

  /// 本物
  factory DataTransferDeps.real() {
    final store = DataTransferStore.real();
    const channel = DocumentChannel();
    return DataTransferDeps(
      isSleeping: _isSleeping,
      readForExport: store.readForExport,
      backupPrefs: store.backupPrefs,
      replaceDb: store.replaceDb,
      writePrefs: store.writePrefs,
      createDocument: channel.createDocument,
      openDocument: channel.openDocument,
      appVersion: channel.appVersion,
      resetDeviceState: () => DeviceStateReset.run(DeviceStateResetReason.dataImport),
      autoGenerateAccruals: () => VacationRepository().autoGenerateAccrualsFromSettings(transferUserId),
      closeDatabase: DatabaseHelper().closeDatabase,
      now: DateTime.now,
    );
  }

  /// 睡眠の開始時刻があれば睡眠中。読めなければ睡眠中として扱う（置き換えてよいか分からないので止める）
  static Future<bool> _isSleeping() async {
    try {
      return (await SleepPreferenceService.readSleepStateOrThrow()).startTime != null;
    } catch (e) {
      debugPrint('❌ [DataTransfer] 睡眠中かどうかを読めなかったため、睡眠中として止めます: $e');
      return true;
    }
  }
}

// ===== 流れ =====

class DataTransferService {
  final DataTransferDeps _deps;

  DataTransferService([DataTransferDeps? deps]) : _deps = deps ?? DataTransferDeps.real();

  /// 睡眠中か（例外なら睡眠中として扱う）
  Future<bool> _isSleeping() async {
    try {
      return await _deps.isSleeping();
    } catch (e) {
      debugPrint('❌ [DataTransfer] 睡眠中かどうかを確かめられなかったため、睡眠中として止めます: $e');
      return true;
    }
  }

  /// 書き出す
  Future<DataExportResult> exportRecords() async {
    if (await _isSleeping()) {
      debugPrint('😴 [DataTransfer] 睡眠中のため書き出しません');
      return (outcome: DataExportOutcome.sleeping, message: (text: dataExportSleepingText, warning: true));
    }

    final TransferExportData? data;
    try {
      data = await _deps.readForExport();
    } catch (e) {
      debugPrint('❌ [DataTransfer] 書き出す記録を読めませんでした: $e');
      return _exportReadFailed;
    }
    if (data == null) return _exportReadFailed;

    try {
      final now = _deps.now();
      final json = buildTransferJson(
        tables: data.tables,
        prefs: data.prefs,
        appVersion: await _appVersion(),
        dbVersion: DatabaseHelper.dbVersion,
        exportedAt: now,
      );
      final outcome = await _deps.createDocument(
        fileName: transferFileName(now),
        mimeType: transferMimeType,
        bytes: Uint8List.fromList(utf8.encode(json)),
      );
      debugPrint('📤 [DataTransfer] 書き出しの結果: ${outcome.name}');
      switch (outcome) {
        case DocumentSaveOutcome.saved:
          return (
            outcome: DataExportOutcome.saved,
            message: (text: dataExportSavedText(transferCountsOf(data.tables)), warning: false),
          );
        case DocumentSaveOutcome.cancelled:
          return (outcome: DataExportOutcome.cancelled, message: null);
        case DocumentSaveOutcome.alreadyActive:
          return (outcome: DataExportOutcome.alreadyActive, message: null);
        case DocumentSaveOutcome.writeFailed:
        case DocumentSaveOutcome.failed:
          return _exportSaveFailed;
      }
    } catch (e) {
      debugPrint('❌ [DataTransfer] 書き出せませんでした: $e');
      return _exportSaveFailed;
    }
  }

  static const DataExportResult _exportReadFailed =
      (outcome: DataExportOutcome.readFailed, message: (text: dataExportReadFailedText, warning: true));
  static const DataExportResult _exportSaveFailed =
      (outcome: DataExportOutcome.saveFailed, message: (text: dataExportFailedText, warning: true));

  /// アプリのバージョン（読めなければ null のまま書き出す）
  Future<String?> _appVersion() async {
    try {
      return await _deps.appVersion();
    } catch (e) {
      debugPrint('⚠️ [DataTransfer] アプリのバージョンを読めませんでした: $e');
      return null;
    }
  }

  /// 読み込み 1 段目：ファイルを選んで確かめ、確認ダイアログの材料を返す（DB・prefs には書かない）
  Future<DataImportPrepareResult> prepareImport() async {
    if (await _isSleeping()) {
      debugPrint('😴 [DataTransfer] 睡眠中のため読み込みません');
      return const DataImportPrepareStopped((text: dataImportSleepingText, warning: true));
    }

    final DocumentOpenResult opened;
    try {
      opened = await _deps.openDocument();
    } catch (e) {
      debugPrint('❌ [DataTransfer] ファイルを開けませんでした: $e');
      return const DataImportPrepareStopped((text: dataImportOpenFailedText, warning: true));
    }
    debugPrint('📥 [DataTransfer] ファイルを選んだ結果: ${opened.outcome.name}');
    final Uint8List bytes;
    switch (opened.outcome) {
      case DocumentOpenOutcome.opened:
        bytes = opened.bytes!;
      case DocumentOpenOutcome.cancelled:
      case DocumentOpenOutcome.alreadyActive:
        return const DataImportPrepareStopped();
      case DocumentOpenOutcome.tooLarge:
        return const DataImportPrepareStopped((text: transferFileTooLargeText, warning: true));
      case DocumentOpenOutcome.failed:
        return const DataImportPrepareStopped((text: dataImportOpenFailedText, warning: true));
    }

    final TransferParseResult parsed;
    try {
      parsed = parseTransferBytes(bytes);
    } catch (e) {
      debugPrint('❌ [DataTransfer] ファイルを確かめられませんでした: $e');
      return const DataImportPrepareStopped((text: transferFileBrokenText, warning: true));
    }
    final TransferPayload payload;
    switch (parsed) {
      case TransferParseFailure(:final error, :final detail):
        debugPrint('⚠️ [DataTransfer] 読み込めないファイルです: ${error.name}: $detail');
        return DataImportPrepareStopped((text: transferFileErrorText(error), warning: true));
      case TransferParseOk(payload: final ok):
        payload = ok;
    }
    if (payload.ignoredNames.isNotEmpty) {
      debugPrint('ℹ️ [DataTransfer] 知らない項目を読み飛ばします（${payload.ignoredNames.length} 個）: ${payload.ignoredNames}');
    }

    // この端末の件数（書き出しと同じ条件で読む）
    final TransferExportData? device;
    try {
      device = await _deps.readForExport();
    } catch (e) {
      debugPrint('❌ [DataTransfer] この端末の記録を読めませんでした: $e');
      return const DataImportPrepareStopped((text: dataImportDeviceReadFailedText, warning: true));
    }
    if (device == null) {
      return const DataImportPrepareStopped((text: dataImportDeviceReadFailedText, warning: true));
    }

    return DataImportReady(
      payload: payload,
      fileCounts: transferCountsOf(payload.tables),
      deviceCounts: transferCountsOf(device.tables),
    );
  }

  /// 読み込み 2 段目：置き換える
  Future<DataImportResult> replaceWithImport(TransferPayload payload) async {
    // 確認のあいだに睡眠中になっていないか
    if (await _isSleeping()) {
      debugPrint('😴 [DataTransfer] 確認のあいだに睡眠中になったため、読み込みをやめます');
      return _stopped(dataImportBecameSleepingText);
    }

    // prefs を控える（控えられなければ、戻せないので読み込まない）
    final TransferPrefsBackup? backup;
    try {
      backup = await _deps.backupPrefs();
    } catch (e) {
      debugPrint('❌ [DataTransfer] 設定を控えられませんでした: $e');
      return _stopped(dataImportFailedText);
    }
    if (backup == null) return _stopped(dataImportFailedText);

    // DB を置き換える（failed なら transaction が戻っているので、何も変わっていない）
    TransferDbWriteResult dbResult;
    try {
      dbResult = await _deps.replaceDb(payload);
    } catch (e) {
      debugPrint('❌ [DataTransfer] DB を置き換えられませんでした: $e');
      dbResult = TransferDbWriteResult.failed;
    }
    if (dbResult == TransferDbWriteResult.failed) return _stopped(dataImportFailedText);

    // ここから先は DB が新しい中身なので、何が失敗しても completed（アプリを閉じる）
    final messages = <TransferMessage>[];

    // prefs を書く（書けなければ控えに戻っている。どちらも同じ ⚠️）
    try {
      final prefsResult = await _deps.writePrefs(payload.prefs, backup);
      debugPrint('📥 [DataTransfer] 設定の書き込みの結果: ${prefsResult.name}');
      if (prefsResult != TransferPrefsWriteResult.written) {
        messages.add((text: dataImportPrefsFailedText, warning: true));
      }
    } catch (e) {
      debugPrint('❌ [DataTransfer] 設定を書けませんでした: $e');
      messages.add((text: dataImportPrefsFailedText, warning: true));
    }

    // 端末ごとの状態の片付け（アラームの取り消し → 登録し直し）
    try {
      final reset = await _deps.resetDeviceState();
      messages.addAll(reset.messages);
    } catch (e) {
      debugPrint('❌ [DataTransfer] 端末ごとの状態を片付けられませんでした: $e');
      messages.add((text: deviceStateRescheduleFailedText, warning: true));
    }

    // 有給の自動生成を 1 回
    try {
      final created = await _deps.autoGenerateAccruals();
      debugPrint('🗓️ [DataTransfer] 有給の付与を $created 件作りました');
    } catch (e) {
      debugPrint('❌ [DataTransfer] 有給の付与を作れませんでした: $e');
      messages.add((text: dataImportAccrualFailedText, warning: true));
    }

    debugPrint('✅ [DataTransfer] 読み込み完了（知らせ ${messages.length} 件）');
    return (outcome: DataImportOutcome.completed, messages: messages);
  }

  static DataImportResult _stopped(String text) =>
      (outcome: DataImportOutcome.stopped, messages: [(text: text, warning: true)]);

  /// 完了ダイアログの［アプリを閉じる］の前に DB を閉じる（失敗してもアプリは閉じる）
  Future<void> closeBeforeExit() async {
    try {
      await _deps.closeDatabase();
      debugPrint('🔒 [DataTransfer] DB を閉じました');
    } catch (e) {
      debugPrint('❌ [DataTransfer] DB を閉じられませんでした（アプリは閉じます）: $e');
    }
  }
}
