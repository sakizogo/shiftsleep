// N209 5/5：設定画面の「📦 記録の書き出し・読み込み」の欄とダイアログ
//
// - 置き場所は［設定を保存］の下、AboutAppSection の上
// - ボタンは［📤 記録を書き出す］［📥 記録を読み込む］を縦に、幅いっぱい（Wong 2011 の Blue＋白い文字）
// - 押せない：設定を読み込めていない・アラームの処理中（enabled が false）・睡眠中・書き出しか読み込みの最中
//   読み込みは、アラームが鳴っている間も押せない。睡眠中と鳴っている間は、その理由を文字で出す
// - 処理中は、押したボタンの中を小さいスピナー＋「書き出し中…」「読み込み中…」にする
// - 書き出し：未確定のシフトがあれば先に知らせる → DataTransferService.exportRecords → SnackBar
// - 読み込み：prepareImport → 確認ダイアログ（［やめる］［先に書き出す］［置き換える］）→
//   閉じられない「読み込み中…」→ replaceWithImport → stopped なら SnackBar、completed なら閉じられない完了ダイアログ
//   →［アプリを閉じる］で closeBeforeExit → アプリを閉じる
// - 知らせの色は deviceStateResetSnackBarStyle にそろえる。⚠️ は文字でも分かる（色だけに頼らない）
// - service と exitApp は差し替えられる（テスト用）
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemNavigator;
import 'package:shiftsleep/constants/colors.dart';
import 'package:shiftsleep/constants/dimensions.dart';
import 'package:shiftsleep/constants/text_styles.dart';
import 'package:shiftsleep/services/data_transfer_format.dart';
import 'package:shiftsleep/services/data_transfer_service.dart';
import 'package:shiftsleep/services/device_state_reset.dart';

// ===== 文言 =====

const String dataTransferSectionTitle = '📦 記録の書き出し・読み込み';
const String dataTransferSectionDescription = '機種変更のときに使います。ファイルは選んだ保存先にだけ置かれ、開発者には送られません';
const String dataExportButtonLabel = '📤 記録を書き出す';
const String dataImportButtonLabel = '📥 記録を読み込む';
const String dataExportBusyLabel = '書き出し中…';
const String dataImportBusyLabel = '読み込み中…';
const String dataTransferSleepingNote = '😴 睡眠中は使えません。起きてから操作してください';
const String dataTransferRingingNote = '⏰ アラームを止めてから読み込んでください';

/// 未確定のシフトの注意（書き出しの前）
const String draftExportDialogTitle = '未確定のシフトがあります';
String draftExportDialogBody(int days) => 'シフト管理に未確定の変更が $days 日分あります。書き出すのは確定したシフトだけです';
const String draftExportCancelLabel = 'やめる';
const String draftExportContinueLabel = 'このまま書き出す';

/// 読み込みの確認ダイアログ
const String importConfirmTitle = '記録を読み込みますか？';
const String importConfirmLeadBefore = '⚠️ この端末の記録と設定を、ファイルの中身で';
const String importConfirmLeadBold = '置き換えます';
const String importConfirmLeadAfter = '。元に戻せません。';
const String importConfirmCountsHeader = '件数（この端末 → ファイル）';
const String importConfirmSettingsNote = 'アラーム・有給・睡眠の目安の設定も置き換わります。';
String importConfirmDraftNote(int days) => '未確定のシフト $days 日分は消えます。';
const String importConfirmCloseNote = '読み込みのあと、アプリを閉じます。';
const String importConfirmCancelLabel = 'やめる';
const String importConfirmExportFirstLabel = '先に書き出す';
const String importConfirmReplaceLabel = '置き換える';

/// 完了ダイアログのボタン
const String importCompletedCloseLabel = 'アプリを閉じる';

/// 確認ダイアログの件数の行（項目：この端末 → ファイル）
List<String> importConfirmCountLines(TransferCounts device, TransferCounts file) => [
      '睡眠の記録：${device.sleepRecords} 件 → ${file.sleepRecords} 件',
      'シフト：${device.shifts} 日 → ${file.shifts} 日',
      'シフトのパターン：${device.shiftPatterns} 件 → ${file.shiftPatterns} 件',
      '予定：${device.calendarEvents} 件 → ${file.calendarEvents} 件',
      '有給の使用：${device.vacationUsage} 件 → ${file.vacationUsage} 件',
      '有給の付与：${device.vacationAccruals} 件 → ${file.vacationAccruals} 件',
    ];

// ===== 色（Wong 2011） =====

/// ボタンの色（Blue。白い文字との明るさの差は約 5.2:1）
const Color dataTransferButtonColor = Color(0xFF0072B2);

/// 押せないときのボタンの色（文字は濃い灰色）
const Color dataTransferDisabledColor = Color(0xFFE0E0E0);
const Color dataTransferDisabledTextColor = Color(0xFF424242);

/// 完了ダイアログの ⚠️ の左の線（Orange。文字は ⚠️ で分かる）
const Color dataTransferWarningAccent = Color(0xFFE69F00);

/// アプリを閉じる関数（テストで差し替える）
typedef ExitApp = Future<void> Function();

Future<void> _systemExit() => SystemNavigator.pop();

enum _Busy { none, exporting, importing }

enum _ConfirmChoice { cancel, exportFirst, replace }

class DataTransferSection extends StatefulWidget {
  const DataTransferSection({
    super.key,
    required this.enabled,
    required this.isSleeping,
    required this.isAlarmRinging,
    required this.pendingDraftCount,
    this.service,
    this.exitApp = _systemExit,
  });

  /// 設定を読み込めていて、アラームの処理中でない
  final bool enabled;

  /// 睡眠中（両方押せない）
  final bool isSleeping;

  /// アラームが鳴っている（読み込みだけ押せない）
  final bool isAlarmRinging;

  /// 未確定のシフトの日数（押したときに読む）
  final int Function() pendingDraftCount;

  /// 流れ（省略すると本物）
  final DataTransferService? service;

  /// アプリを閉じる（省略すると SystemNavigator.pop）
  final ExitApp exitApp;

  @override
  State<DataTransferSection> createState() => _DataTransferSectionState();
}

class _DataTransferSectionState extends State<DataTransferSection> {
  late final DataTransferService _service = widget.service ?? DataTransferService();
  _Busy _busy = _Busy.none;

  bool get _canExport => widget.enabled && !widget.isSleeping && _busy == _Busy.none;
  bool get _canImport => _canExport && !widget.isAlarmRinging;

  void _showMessages(ScaffoldMessengerState messenger, List<TransferMessage> messages) {
    if (messages.isEmpty) return;
    messenger.hideCurrentSnackBar();
    showDeviceStateResetMessages(messenger, messages);
  }

  // ===== 書き出し =====

  Future<void> _onExport() async {
    if (!_canExport) return;
    final messenger = ScaffoldMessenger.of(context);  // await の前に取る
    setState(() => _busy = _Busy.exporting);
    try {
      await _export(messenger);
    } finally {
      if (mounted) setState(() => _busy = _Busy.none);
    }
  }

  /// 未確定のシフトがあれば知らせてから書き出し、結果を SnackBar で出す（［先に書き出す］でも使う）
  Future<void> _export(ScaffoldMessengerState messenger) async {
    final draftDays = widget.pendingDraftCount();
    if (draftDays > 0) {
      final proceed = await _showDraftDialog(draftDays);
      if (proceed != true || !mounted) return;
    }
    final result = await _service.exportRecords();
    final message = result.message;
    if (message != null) _showMessages(messenger, [message]);
  }

  Future<bool?> _showDraftDialog(int days) => showDialog<bool>(
        context: context,
        builder: (dialogContext) => AlertDialog(
          title: const Text(draftExportDialogTitle),
          content: SingleChildScrollView(child: Text(draftExportDialogBody(days))),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: const Text(draftExportCancelLabel),
            ),
            FilledButton(
              style: _filledStyle,
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: const Text(draftExportContinueLabel),
            ),
          ],
        ),
      );

  // ===== 読み込み =====

  Future<void> _onImport() async {
    if (!_canImport) return;
    final messenger = ScaffoldMessenger.of(context);  // await の前に取る
    setState(() => _busy = _Busy.importing);
    try {
      final prepared = await _service.prepareImport();
      if (!mounted) return;
      switch (prepared) {
        case DataImportPrepareStopped(:final message):
          if (message != null) _showMessages(messenger, [message]);
        case DataImportReady():
          await _confirmAndReplace(prepared, messenger);
      }
    } finally {
      if (mounted) setState(() => _busy = _Busy.none);
    }
  }

  /// 確認ダイアログ。［先に書き出す］のあとは同じダイアログに戻る
  Future<void> _confirmAndReplace(DataImportReady ready, ScaffoldMessengerState messenger) async {
    while (mounted) {
      final choice = await _showConfirmDialog(ready, widget.pendingDraftCount());
      if (!mounted) return;
      switch (choice) {
        case _ConfirmChoice.exportFirst:
          await _export(messenger);
          continue;
        case _ConfirmChoice.replace:
          await _replace(ready.payload, messenger);
          return;
        case _ConfirmChoice.cancel:
        case null:
          return;
      }
    }
  }

  Future<_ConfirmChoice?> _showConfirmDialog(DataImportReady ready, int draftDays) {
    final bodyStyle = AppTextStyles.bodyTextStyle.copyWith(fontSize: 14, color: AppColors.textPrimary);
    return showDialog<_ConfirmChoice>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text(importConfirmTitle),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text.rich(
                TextSpan(
                  style: bodyStyle,
                  children: const [
                    TextSpan(text: importConfirmLeadBefore),
                    TextSpan(text: importConfirmLeadBold, style: TextStyle(fontWeight: FontWeight.w700)),
                    TextSpan(text: importConfirmLeadAfter),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text('ファイル：${dataImportExportedAtText(ready.exportedAt)}', style: bodyStyle),
              const SizedBox(height: 12),
              Text(importConfirmCountsHeader, style: bodyStyle.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              for (final line in importConfirmCountLines(ready.deviceCounts, ready.fileCounts))
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text(line, style: bodyStyle),
                ),
              const SizedBox(height: 12),
              Text(importConfirmSettingsNote, style: bodyStyle),
              if (draftDays > 0) Text(importConfirmDraftNote(draftDays), style: bodyStyle),
              Text(importConfirmCloseNote, style: bodyStyle),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(_ConfirmChoice.cancel),
            child: const Text(importConfirmCancelLabel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(_ConfirmChoice.exportFirst),
            child: const Text(importConfirmExportFirstLabel),
          ),
          FilledButton(
            style: _filledStyle,
            onPressed: () => Navigator.of(dialogContext).pop(_ConfirmChoice.replace),
            child: const Text(importConfirmReplaceLabel),
          ),
        ],
      ),
    );
  }

  /// 閉じられない「読み込み中…」を出して置き換える
  Future<void> _replace(TransferPayload payload, ScaffoldMessengerState messenger) async {
    final navigator = Navigator.of(context, rootNavigator: true);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const PopScope(
        canPop: false,
        child: AlertDialog(
          content: Row(
            children: [
              SizedBox(width: 24, height: 24, child: CircularProgressIndicator(strokeWidth: 3)),
              SizedBox(width: 16),
              Flexible(child: Text(dataImportBusyLabel)),
            ],
          ),
        ),
      ),
    );

    final result = await _service.replaceWithImport(payload);
    navigator.pop();  // 「読み込み中…」を閉じる

    switch (result.outcome) {
      case DataImportOutcome.stopped:
        _showMessages(messenger, result.messages);
      case DataImportOutcome.completed:
        if (!mounted) {
          // DB はもう新しい中身なので、画面がなくてもアプリを閉じる
          await _service.closeBeforeExit();
          await widget.exitApp();
          return;
        }
        await _showCompletedDialog(result.messages);
    }
  }

  /// 閉じられない完了ダイアログ。［アプリを閉じる］で DB を閉じてからアプリを閉じる
  Future<void> _showCompletedDialog(List<TransferMessage> messages) {
    final bodyStyle = AppTextStyles.bodyTextStyle.copyWith(fontSize: 14, color: AppColors.textPrimary);
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text(dataImportCompletedText),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final message in messages)
                  Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.only(left: 8),
                    decoration: message.warning
                        ? const BoxDecoration(
                            border: Border(left: BorderSide(color: dataTransferWarningAccent, width: 4)),
                          )
                        : null,
                    child: Text(
                      message.text,
                      style: message.warning ? bodyStyle.copyWith(fontWeight: FontWeight.w600) : bodyStyle,
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            FilledButton(
              style: _filledStyle,
              onPressed: () async {
                await _service.closeBeforeExit();
                await widget.exitApp();
              },
              child: const Text(importCompletedCloseLabel),
            ),
          ],
        ),
      ),
    );
  }

  // ===== 見た目 =====

  static final ButtonStyle _filledStyle = FilledButton.styleFrom(
    backgroundColor: dataTransferButtonColor,
    foregroundColor: Colors.white,
  );

  Widget _button({
    required String label,
    required String busyLabel,
    required bool busy,
    required VoidCallback? onPressed,
  }) {
    return SizedBox(
      width: double.infinity,
      child: FilledButton(
        onPressed: onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: dataTransferButtonColor,
          foregroundColor: Colors.white,
          disabledBackgroundColor: dataTransferDisabledColor,
          disabledForegroundColor: dataTransferDisabledTextColor,
          padding: const EdgeInsets.symmetric(vertical: AppDimensions.paddingMedium, horizontal: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(AppDimensions.borderRadiusMedium)),
        ),
        child: busy
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: dataTransferDisabledTextColor),
                  ),
                  const SizedBox(width: 8),
                  Flexible(child: Text(busyLabel, textAlign: TextAlign.center)),
                ],
              )
            : Text(label, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w600)),
      ),
    );
  }

  Widget _note(String text) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(text, style: AppTextStyles.bodyTextStyle.copyWith(fontSize: 13, color: AppColors.textPrimary)),
      );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(dataTransferSectionTitle, style: AppTextStyles.sectionTitleStyle),
        const SizedBox(height: AppDimensions.paddingMedium),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(AppDimensions.paddingMedium),
          decoration: BoxDecoration(
            color: Colors.white,
            border: Border.all(color: AppColors.borderDefault),
            borderRadius: BorderRadius.circular(AppDimensions.borderRadiusMedium),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                dataTransferSectionDescription,
                style: AppTextStyles.bodyTextStyle.copyWith(fontSize: 13, color: AppColors.textPrimary),
              ),
              const SizedBox(height: AppDimensions.paddingMedium),
              _button(
                label: dataExportButtonLabel,
                busyLabel: dataExportBusyLabel,
                busy: _busy == _Busy.exporting,
                onPressed: _canExport ? _onExport : null,
              ),
              const SizedBox(height: 8),
              _button(
                label: dataImportButtonLabel,
                busyLabel: dataImportBusyLabel,
                busy: _busy == _Busy.importing,
                onPressed: _canImport ? _onImport : null,
              ),
              if (widget.isSleeping)
                _note(dataTransferSleepingNote)
              else if (widget.isAlarmRinging)
                _note(dataTransferRingingNote),
            ],
          ),
        ),
      ],
    );
  }
}
