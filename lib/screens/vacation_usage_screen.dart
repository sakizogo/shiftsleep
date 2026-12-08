import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shiftsleep/constants/colors.dart';  // N86
import 'package:shiftsleep/constants/shift_enums.dart';
import 'package:shiftsleep/models/shift_pattern_model.dart';  // N226 3/3
import 'package:shiftsleep/models/vacation_model.dart';
import 'package:shiftsleep/repositories/shift_repository.dart';
import 'package:shiftsleep/repositories/vacation_repository.dart';
import 'package:shiftsleep/services/alarm_service.dart';
import 'package:shiftsleep/services/vacation_days_text.dart';  // N246
import 'package:shiftsleep/services/vacation_load_state.dart';  // N118 3/4 3c
import 'package:shiftsleep/services/pre_cancel_warning.dart';  // N257 5/5
import 'package:shiftsleep/services/vacation_usage_shift.dart';  // N226 3/3

/// N208：有給の「保存」の色（有給設定の［設定を保存］と同じ案内の青。白い文字と 5.19:1）
/// - 緑（Colors.green）は白い文字と 2.78:1 で、1 型では削除の赤と見分けにくかった
const Color vacationSaveColor = AppColors.infoBlue;

/// N208：有給の「削除」の色（ゴミ箱・確認ダイアログの「削除」。ダイアログの地と 4.59:1）
const Color vacationDeleteColor = AppColors.darkWarning;

class VacationUsageScreen extends StatefulWidget {
  final String userId;

  const VacationUsageScreen({
    Key? key,
    required this.userId,
  }) : super(key: key);

  @override
  State<VacationUsageScreen> createState() => _VacationUsageScreenState();
}

class _VacationUsageScreenState extends State<VacationUsageScreen> {
  late VacationRepository _repository;
  final ShiftRepository _shiftRepository = ShiftRepository();  // N101
  late TextEditingController _reasonController;
  // N120：画面全体を 1 つのスクロールに。追加フォームを開いたら一番上へ戻す
  final ScrollController _scrollController = ScrollController();

  DateTime? _selectedUsageDate;
  double? _selectedDaysUsed;  // ========== Week 14 追加：選択された使用日数（1.0 or 0.5） ==========
  bool _showAddForm = false;
  // N118 3/4 3c：読み込みの状態。loaded 以外（読み込み中・失敗中）は追加・削除・使用日の選択を押せない
  VacationLoadState _loadState = VacationLoadState.loading;
  // N118 3/4 3c：再読み込み中（二度押し防止）
  bool _isReloading = false;
  // N226 3/3：記録中（確認のダイアログを出しているあいだも含む。二度押し・ダイアログの二重表示を防ぐ）
  bool _isRecording = false;

  bool get _canEdit => canAddVacationUsage(_loadState);

  double _totalRemainingDays = 0.0;
  VacationSummary? _summary;
  List<VacationUsage> _usageList = [];

  @override
  void initState() {
    super.initState();
    _repository = VacationRepository();
    _reasonController = TextEditingController();
    _loadData();
  }

  @override
  void dispose() {
    _reasonController.dispose();
    _scrollController.dispose();  // N120
    super.dispose();
  }

  // データを読み込む
  /// N118 3/4 3c：読めたら true。どれか 1 つでも読めなければ、画面全体を ❌ にして false
  /// （一部だけ読めた値は出さない。記録・削除のあとの読み直しで失敗したときも ❌ にする）
  Future<bool> _loadData() async {
    try {
      final remaining = await _repository.calculateRemainingDays(widget.userId);
      final summary = await _repository.getAccrualSummary(widget.userId);
      
      // N66：一覧は付与年度（今日より後の予定も含む）。求まらなければ暦年
      final fiscalYear = await _repository.getCurrentFiscalYear(widget.userId);
      final usageList = await _repository.getVacationUsageInFiscalYear(
        widget.userId,
        fiscalYear,
      );

      if (!mounted) return false;
      setState(() {
        _totalRemainingDays = remaining;
        _summary = summary;
        _usageList = usageList;
        _loadState = VacationLoadState.loaded;
      });
      return true;
    } catch (e) {
      debugPrint('❌ N118 3/4 3c: 有給使用記録の読み込みに失敗: $e');
      if (mounted) {
        setState(() => _loadState = VacationLoadState.failed);
      }
      return false;
    }
  }

  /// N118 3/4 3c：［再読み込み］。成功したら通常の画面に戻る。結果は SnackBar でも知らせる（3b と同じ）
  Future<void> _reloadData() async {
    if (!canReloadVacationSettings(reloading: _isReloading)) return;
    final messenger = ScaffoldMessenger.of(context);  // await 前に取得
    setState(() => _isReloading = true);
    final bool succeeded;
    try {
      succeeded = await _loadData();
    } finally {
      if (mounted) setState(() => _isReloading = false);
    }
    if (!mounted) return;
    final message = vacationUsageReloadMessage(succeeded: succeeded);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(message.text),
        backgroundColor: message.color,
        duration: Duration(seconds: message.color == Colors.orange ? 6 : 2),
      ),
    );
  }

  /// N118 3/4 3c：読み込めなかったときの画面（AppBar の戻るボタンはそのまま使える）
  Widget _buildLoadFailedView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              vacationUsageLoadFailedTitle,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 12),
            const Text(
              vacationUsageLoadFailedBody,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13),
            ),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: canReloadVacationSettings(reloading: _isReloading) ? _reloadData : null,
              icon: _isReloading
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
              label: Text(_isReloading ? '読み込み中…' : '再読み込み'),
            ),
          ],
        ),
      ),
    );
  }

  // 使用日をピッカーで選択
  Future<void> _selectUsageDate() async {
    if (!_canEdit) return;  // N118 3/4 3c
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: _selectedUsageDate ?? DateTime.now(),
      firstDate: DateTime(DateTime.now().year - 3, 1, 1),
      lastDate: DateTime.now(),
    );

    if (!mounted) return;  // N118 3/4 3c
    if (pickedDate != null) {
      setState(() {
        _selectedUsageDate = pickedDate;
      });
    }
  }

  // 有給使用を記録
  // N226 3/3：記録中は記録ボタンを押せない（二度押し・ダイアログの二重表示を防ぐ）
  Future<void> _recordVacationUsage() async {
    if (!_canEdit || _isRecording) return;  // N118 3/4 3c
    if (_selectedUsageDate == null) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('⚠️ 使用日を選択してください')),
      );
      return;
    }

    // ========== Week 14 修正：_selectedDaysUsed をチェック ==========
    if (_selectedDaysUsed == null) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('⚠️ 使用日数を選択してください')),
      );
      return;
    }

    final usageDate = _selectedUsageDate!;
    final day = DateTime(usageDate.year, usageDate.month, usageDate.day);
    final daysUsed = _selectedDaysUsed!;  // ボタンで選択した 1.0 or 0.5 を使う
    final reason = _reasonController.text.isEmpty ? null : _reasonController.text;
    // N118 3/4 3c：失敗の ❌ は画面を閉じたあとでも出す（await 前に取得）
    // N226 3/3：✅・⚠️ も同じ messenger で出す
    final messenger = ScaffoldMessenger.of(context);

    setState(() => _isRecording = true);
    try {
      // N226 3/3：その日のシフトのパターンを先に読む（確認を出すかの判定と、N101 の半休の判定に使う）
      // 読めなければ何も記録しない
      final ShiftPatternModel? pattern;
      try {
        pattern = await _shiftPatternOn(day);
      } catch (e) {
        debugPrint('❌ N226: $day のシフトを読めなかったため、有休を記録しません: $e');
        _showRecordResult(messenger, vacationRecordFailedText);
        return;
      }

      var choice = VacationUsageShiftChoice.recordOnly;
      if (shouldAskReplaceWithVacation(daysUsed: daysUsed, pattern: pattern)) {
        if (!mounted) return;
        choice = await _askReplaceWithVacation(
          day,
          pattern!.patternName,
          isToday: isVacationUsageToday(day, DateTime.now()),
        );
      }

      switch (choice) {
        case VacationUsageShiftChoice.cancel:
          debugPrint('ℹ️ N226: $day の有休の記録をやめました');
          return;
        case VacationUsageShiftChoice.replace:
          await _recordReplacingShift(messenger, day, pattern!, reason);
        case VacationUsageShiftChoice.recordOnly:
          await _recordUsageOnly(messenger, usageDate, day, daysUsed, pattern, reason);
      }
    } finally {
      if (mounted) setState(() => _isRecording = false);
    }
  }

  /// 今までの記録（N226 の［有休だけ記録する］と、確認を出さないとき）
  /// N226 3/3（D6）：❌ に例外の中身を入れない（debugPrint にだけ出す）
  Future<void> _recordUsageOnly(
    ScaffoldMessengerState messenger,
    DateTime usageDate,
    DateTime day,
    double daysUsed,
    ShiftPatternModel? pattern,
    String? reason,
  ) async {
    var preCancelFailed = false;
    try {
      // N101：有休パターンの日に半休を入れたら、N99 と同じく有休パターンを外す（シフトなし＋半休にする）
      // 出勤・休日などは残す（N77 の共存）。1.0 はシフトに触らない
      if (daysUsed == 0.5 && pattern?.patternType == ShiftType.vacation) {
        await _shiftRepository.deleteShift(day);
        // N257 5/5（N237）：取り消せなくても（false・例外）記録は続け、✅ のあとに ⚠️ で知らせる
        preCancelFailed = await cancelPreAlarmsCountingFailures([day], AlarmService.cancelPreAlarm) > 0;
      }
      await _repository.recordVacationUsage(
        widget.userId,
        usageDate,
        daysUsed,
        reason,
      );
    } catch (e) {
      debugPrint('Error recording vacation usage: $e');
      _showRecordResult(messenger, vacationRecordFailedText);
      if (!mounted) return;
      // シフトだけ消えて行が入らなかった場合もあるので、画面を DB に合わせる
      _loadData();
      return;
    }

    _showRecordResult(messenger, '✅ 有給使用を記録しました');
    if (preCancelFailed) _showPreCancelFailed(messenger);
    _finishRecorded();
  }

  /// N226 3/3：［置き換える］。シフトを有休のパターンに置き換えて有休を記録し（1 つの transaction）、
  /// 書けたらその日の pre を時刻に関係なく 1 回取り消す
  Future<void> _recordReplacingShift(
    ScaffoldMessengerState messenger,
    DateTime day,
    ShiftPatternModel pattern,
    String? reason,
  ) async {
    try {
      await _shiftRepository.replaceShiftWithVacation(
        date: day,
        expectedPatternId: pattern.id,
        userId: widget.userId,
        reason: reason,
      );
    } on ShiftChangedException catch (e) {
      debugPrint('❌ N226: シフトが変わっていたため、記録しませんでした: $e');
      _showRecordResult(messenger, vacationReplaceShiftChangedText);
      return;
    } catch (e) {
      debugPrint('❌ N226: シフトを有休に置き換えられませんでした（何も変えていません）: $e');
      _showRecordResult(messenger, vacationRecordFailedText);
      return;
    }

    var preCancelled = false;
    try {
      preCancelled = await AlarmService.cancelPreAlarm(day);
    } catch (e) {
      debugPrint('❌ N226: $day の出勤前アラームを取り消せませんでした: $e');
    }
    if (!preCancelled) debugPrint('⚠️ N226: $day の出勤前アラームを取り消せませんでした');

    _showRecordResult(messenger, vacationReplacedMessage(day, isToday: isVacationUsageToday(day, DateTime.now())));
    if (!preCancelled) _showPreCancelFailed(messenger);
    _finishRecorded();
  }

  /// pre を取り消せなかったときの ⚠️（✅ を消さずに続けて出す。N226 3/3 の［置き換える］・N257 5/5 で共通）
  void _showPreCancelFailed(ScaffoldMessengerState messenger) {
    messenger.showSnackBar(
      const SnackBar(
        content: Text(vacationReplacePreCancelFailedText),
        backgroundColor: Colors.orange,
        duration: Duration(seconds: 6),
      ),
    );
  }

  /// N226 3/3：記録の結果（✅・❌）を、前の SnackBar を消してから出す（色は今までと同じ既定の色）
  void _showRecordResult(ScaffoldMessengerState messenger, String text) {
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(content: Text(text)));
  }

  /// 記録できたあと：入力を消してフォームを閉じ、一覧を読み直す（画面が閉じていれば何もしない）
  void _finishRecorded() {
    if (!mounted) return;
    setState(() {
      _reasonController.clear();
      _selectedDaysUsed = null;  // ========== Week 14 修正：リセット ==========
      _selectedUsageDate = null;
      _showAddForm = false;
    });
    _loadData();
  }

  /// N226 3/3：出勤のシフトがある日に有休（1.0 日）を記録するときの確認
  /// ［やめる］・ダイアログの外 → cancel
  Future<VacationUsageShiftChoice> _askReplaceWithVacation(
    DateTime day,
    String patternName, {
    required bool isToday,
  }) async {
    final choice = await showDialog<VacationUsageShiftChoice>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text(replaceWithVacationDialogTitle),
        content: Text(replaceWithVacationDialogBody(day, patternName, isToday: isToday)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(VacationUsageShiftChoice.cancel),
            child: const Text(replaceWithVacationCancelLabel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(VacationUsageShiftChoice.recordOnly),
            child: const Text(replaceWithVacationRecordOnlyLabel),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(VacationUsageShiftChoice.replace),
            child: const Text(replaceWithVacationReplaceLabel),
          ),
        ],
      ),
    );
    return choice ?? VacationUsageShiftChoice.cancel;
  }

  /// N226 3/3：その日のシフトのパターン（シフトがない・pattern_id がない・パターンが見つからないときは null）
  /// 読めなければ例外（呼び出し元で失敗として扱う）
  Future<ShiftPatternModel?> _shiftPatternOn(DateTime day) async {
    final shifts = await _shiftRepository.getShiftsForDateRange(day, day);
    if (shifts.isEmpty) return null;
    final patternId = shifts.first['pattern_id'] as String?;
    if (patternId == null) return null;
    return _shiftRepository.getPatternById(patternId);
  }

  /// N101：その日のシフトのパターンの種類（シフトがないときは null ＝シフトなし扱い）
  Future<ShiftType?> _shiftTypeOn(DateTime day) async => (await _shiftPatternOn(day))?.patternType;

  // 使用履歴を削除
  Future<void> _deleteVacationUsage(VacationUsage usage) async {
    if (!_canEdit) return;  // N118 3/4 3c
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('確認'),
        content: const Text('この使用履歴を削除してもよろしいですか？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('キャンセル'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('削除', style: TextStyle(color: vacationDeleteColor)),  // N208
          ),
        ],
      ),
    );

    if (confirmed != true) return;
    if (!mounted) return;  // N118 3/4 3c
    // N118 3/4 3c：失敗の ❌ は画面を閉じたあとでも出す（await 前に取得）
    final messenger = ScaffoldMessenger.of(context);

    // 年・月・日の数字をそのまま使う（Z つきの行も toLocal() は通さない）
    final day = DateTime(usage.usageDate.year, usage.usageDate.month, usage.usageDate.day);
    var preCancelFailed = false;
    try {
      // N101：有休パターン＋1.0／半休パターン＋0.5 の日は、N98 と同じくシフトも一緒に消す
      // シフトを先に消す（行の削除で失敗しても 🏖️／🌤️ の行だけ残る状態になるように）
      final shiftType = await _shiftTypeOn(day);
      final removeShift = (usage.daysUsed == 1.0 && shiftType == ShiftType.vacation) ||
          (usage.daysUsed == 0.5 && shiftType == ShiftType.halfVacation);
      if (removeShift) {
        await _shiftRepository.deleteShift(day);
        // N257 5/5（N237）：取り消せなくても（false・例外）削除は続け、✅ のあとに ⚠️ で知らせる
        preCancelFailed = await cancelPreAlarmsCountingFailures([day], AlarmService.cancelPreAlarm) > 0;
      }
      await _repository.deleteVacationUsage(usage.id);
    } catch (e) {
      debugPrint('Error deleting vacation usage: $e');
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(content: Text('❌ 削除に失敗しました: $e')),
      );
      if (!mounted) return;
      // シフトだけ消えて行が残った場合もあるので、画面を DB に合わせる
      _loadData();
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).hideCurrentSnackBar();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('✅ 使用履歴を削除しました')),
    );
    if (preCancelFailed) _showPreCancelFailed(ScaffoldMessenger.of(context));
    _loadData();
  }

  /// N120：追加フォームを開く。履歴を下まで見ていてもフォームが見えるよう、一番上へ戻す
  void _openAddForm() {
    setState(() {
      _showAddForm = true;
      _selectedUsageDate = null;
      _selectedDaysUsed = null;  // ========== Week 14 修正：リセット ==========
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    });
  }

  /// N120（D3）：追加フォームの「閉じる」。今までの ✕ と同じく入力を消してから閉じる
  void _closeAddForm() {
    setState(() {
      _showAddForm = false;
      _reasonController.clear();
      _selectedDaysUsed = null;  // ========== Week 14 修正：リセット ==========
      _selectedUsageDate = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loadState == VacationLoadState.loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('有給使用記録')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    // N118 3/4 3c（D6）：読み込めなかったら画面全体を ❌ と［再読み込み］にする
    // 統計・一覧（削除ボタン）・［使用記録を追加］は出さない。追加フォームの入力は消さずに残す
    if (_loadState == VacationLoadState.failed) {
      return Scaffold(
        appBar: AppBar(title: const Text('有給使用記録')),
        body: _buildLoadFailedView(),
      );
    }

    // N246：統計カードの 3 つの文字（付与がなく _summary が null でも「0.0日」）
    final stats = vacationUsageStatsTexts(summary: _summary, remainingDays: _totalRemainingDays);
    return Scaffold(
      appBar: AppBar(
        title: const Text('有給使用記録'),
        elevation: 0,
      ),
      // N120：統計・フォーム・履歴をまとめて 1 つのスクロールに。下は「使用記録を追加」とかぶらない余白（N217：ナビゲーションバーの分も足す）
      body: ListView(
        controller: _scrollController,
        padding: EdgeInsets.only(bottom: 96.0 + MediaQuery.paddingOf(context).bottom),
        children: [
          // 📊 統計情報
          Padding(
            padding: const EdgeInsets.all(16.0),
            child: Card(
              elevation: 2,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '📊 有給統計',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 16),
                    
                    // メインの残日数表示
                    // N66：ラベルが長くなったので、各列を Expanded にして折り返せるようにする（横にはみ出さない）
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // N85：数字を上・ラベルを下に。N86：付与の数字は textPrimary
                              Text(
                                stats.granted,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              const Text('有効な付与日数（持ち越し含む）',
                                  style: TextStyle(color: AppColors.textSecondary)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // N86：ホームの有給統計と同じ色（赤をやめる）
                              Text(
                                stats.used,
                                style: const TextStyle(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.vacationUsedText,
                                ),
                              ),
                              const Text('うち使用（予定含む）',
                                  style: TextStyle(color: AppColors.textSecondary)),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                stats.remaining,
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                  color: AppColors.vacationRemainingText,
                                ),
                              ),
                              const Text('残日数',
                                  style: TextStyle(color: AppColors.textSecondary)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),

          // 失効予定の警告セクション
          if (_summary != null && _summary!.expiryWarningMessage != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Container(
                padding: const EdgeInsets.all(16.0),
                decoration: BoxDecoration(
                  color: Colors.orange.shade50,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.orange.shade300),
                ),
                child: Row(
                  children: [
                    Icon(Icons.warning, color: Colors.orange.shade700),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _summary!.expiryWarningMessage!,
                        style: TextStyle(
                          fontSize: 13,
                          color: Colors.orange.shade700,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

          const SizedBox(height: 16),

          // ➕ フォーム（展開可能）
          if (_showAddForm)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16.0),
              child: Card(
                elevation: 1,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16.0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '📝 使用記録を追加',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        '💡 過去の有給使用も登録できます（けが・病欠など）',
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.textSecondary,  // N241
                          fontStyle: FontStyle.italic,
                        ),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton.icon(
                        onPressed: _selectUsageDate,
                        icon: const Icon(Icons.calendar_today),
                        label: Text(
                          _selectedUsageDate == null
                              ? '使用日を選択'
                              : DateFormat('yyyy年M月d日')
                                  .format(_selectedUsageDate!),
                        ),
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size(double.infinity, 48),
                        ),
                      ),
                      const SizedBox(height: 12),
                      
                      // ========== Week 14 追加：ボタングループで使用日数を選択 ==========
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            '使用日数を選択',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              // 「1日」ボタン
                              Expanded(
                                child: ElevatedButton(
                                  onPressed: () {
                                    setState(() {
                                      _selectedDaysUsed = 1.0;
                                    });
                                  },
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: _selectedDaysUsed == 1.0
                                        ? AppColors.infoBlue  // N251
                                        : Colors.grey[300],
                                    padding: const EdgeInsets.symmetric(vertical: 12),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  child: Text(
                                    '🏖️ 1日',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.bold,
                                      color: _selectedDaysUsed == 1.0
                                          ? Colors.white
                                          : Colors.black87,
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              // 「半休」ボタン
                              Expanded(
                                child: ElevatedButton(
                                  onPressed: () {
                                    setState(() {
                                      _selectedDaysUsed = 0.5;
                                    });
                                  },
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: _selectedDaysUsed == 0.5
                                        ? AppColors.infoBlue  // N251
                                        : Colors.grey[300],
                                    padding: const EdgeInsets.symmetric(vertical: 12),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                  ),
                                  child: Text(
                                    '🌤️ 半休',
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.bold,
                                      color: _selectedDaysUsed == 0.5
                                          ? Colors.white
                                          : Colors.black87,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      // ========== Week 14 追加ここまで ==========

                      const SizedBox(height: 12),
                      TextField(
                        controller: _reasonController,
                        decoration: InputDecoration(
                          labelText: '使用理由（任意）',
                          hintText: '例: 個人の用事、医者の予約、けが',
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          suffixIcon: const Icon(Icons.note),
                        ),
                        maxLines: 2,
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: _isRecording ? null : _recordVacationUsage,  // N226 3/3：記録中は押せない
                        style: ElevatedButton.styleFrom(
                          minimumSize: const Size(double.infinity, 48),
                          backgroundColor: vacationSaveColor,  // N208
                        ),
                        child: const Text(
                          '💾 記録を保存',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      // N120（D1・D3）：✕ の代わりの「閉じる」。今の ✕ と同じく入力を消してから閉じる
                      const SizedBox(height: 8),
                      OutlinedButton(
                        onPressed: _closeAddForm,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(double.infinity, 48),
                        ),
                        child: const Text('閉じる'),
                      ),
                    ],
                  ),
                ),
              ),
            ),

          const SizedBox(height: 16),

          // 📝 使用履歴一覧
          // N120：外側の ListView に並べる（記録がないときは上下に余白をつけて出す）
          if (_usageList.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 32.0),
              child: Column(
                children: [
                  Icon(
                    Icons.calendar_today_outlined,
                    size: 48,
                    color: Colors.grey[400],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    '有給使用記録がありません',
                    style: TextStyle(
                      fontSize: 16,
                      color: AppColors.textSecondary,  // N241
                    ),
                  ),
                ],
              ),
            )
          else
            ..._usageList.map((usage) {
              // N66：今日より後の使用は「予定」。色だけでなく文字でも分かるようにする
              final now = DateTime.now();
              final isPlanned = DateTime(usage.usageDate.year, usage.usageDate.month, usage.usageDate.day)
                  .isAfter(DateTime(now.year, now.month, now.day));
              return Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16.0),
                child: Card(
                  elevation: 1,
                  margin: const EdgeInsets.only(bottom: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: ListTile(
                    leading: Container(
                      width: 48,
                      height: 48,
                      decoration: BoxDecoration(
                        color: Colors.blue.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Center(
                        child: Text(
                          usage.daysUsed == 0.5 ? '🌤️' : '🏖️',
                          style: const TextStyle(fontSize: 24),
                        ),
                      ),
                    ),
                    // N51 F（L4）：大きい文字で「予定」の札が入らないときは次の行に落とす
                    title: Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          DateFormat('M月d日(E)', 'ja_JP')
                              .format(usage.usageDate),
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
                        if (isPlanned)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              border: Border.all(color: Colors.grey.shade600),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '予定',
                              style: TextStyle(
                                fontSize: 11,
                                color: Colors.grey.shade800,
                              ),
                            ),
                          ),
                      ],
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const SizedBox(height: 4),
                        Text(
                          isPlanned
                              ? '${vacationDaysText(usage.daysUsed)}使用（予定）'
                              : '${vacationDaysText(usage.daysUsed)}使用',
                          style: const TextStyle(
                            fontSize: 14,
                            color: AppColors.textSecondary,  // N241
                          ),
                        ),
                        if (usage.reason != null &&
                            usage.reason!.isNotEmpty)
                          Text(
                            usage.reason!,
                            style: const TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondary,  // N241
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                      ],
                    ),
                    trailing: IconButton(
                      tooltip: '削除',  // N208
                      icon: const Icon(Icons.delete_outline,
                          color: vacationDeleteColor),  // N208
                      onPressed: () =>
                          _deleteVacationUsage(usage),
                    ),
                  ),
                ),
              );
            }),
        ],
      ),
      // N120：✕ の FAB はやめ、フォームを開いている間はボタンを出さない（閉じるはフォームの中）
      floatingActionButton: !_showAddForm
          ? FloatingActionButton.extended(
              onPressed: _openAddForm,
              icon: const Icon(Icons.add),
              label: const Text('使用記録を追加'),
            )
          : null,
    );
  }
}