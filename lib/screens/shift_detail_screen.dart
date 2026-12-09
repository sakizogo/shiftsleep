import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';  // N258 4/5
import 'package:shiftsleep/constants/calendar_range.dart';
import 'package:shiftsleep/constants/colors.dart';
import 'package:shiftsleep/constants/dimensions.dart';
import 'package:shiftsleep/constants/text_styles.dart';
import 'package:shiftsleep/constants/shift_enums.dart';
import 'package:shiftsleep/models/shift_pattern_model.dart';
import 'package:shiftsleep/repositories/shift_repository.dart';
import 'package:shiftsleep/services/alarm_service.dart';
import 'package:shiftsleep/services/confirm_alarm_plan.dart';
import 'package:shiftsleep/services/pre_cancel_warning.dart';  // N257 5/5
import 'package:shiftsleep/services/shift_draft.dart';  // N140
import 'package:shiftsleep/services/wake_cancelled_pre.dart';  // N258 4/5
import 'shift_management_screen.dart';

class ShiftDetailScreen extends StatefulWidget {
  final Map<DateTime, ShiftData> shiftDataMap;
  final List<ShiftPatternModel> patterns;

  // ========== Week 3 Day 5 追加: 戻るコールバック ==========
  final VoidCallback? onBack;
  // ======================================================
  // N140：DB に書けた直後に呼ぶ（タブを切り替えたあとでも呼ぶ。未確定の差分を空にするため）
  final VoidCallback? onConfirmed;
  // N140 2/4：編集・削除のたびに呼ぶ（バッジの件数を変えるため）
  // N140 3/4：その日の有休・半休もカレンダーと同じ規則で変えるため、変える前後のパターンも渡す（削除は newPattern が null）
  final void Function(DateTime date, ShiftPatternModel? oldPattern, ShiftPatternModel? newPattern)? onChanged;
  // N140 2/4：確定済みのシフトの日数（0 日で確定するときの確認に使う）
  // 基準を預かるのはこの画面を作ったあとなので、値ではなく、押した時点で読む関数で受け取る
  final int Function()? confirmedDays;
  // N140 3/4：有休・半休の未確定（確定で同じトランザクションに書く。表示にも使う）
  final VacationDraft Function()? vacationDraft;
  // N245：シフトの未確定の差分（過去の日の（📝未確定 n）とカードの印。表示だけに使う）
  final ShiftDraft Function()? shiftDraft;

  const ShiftDetailScreen({
    Key? key,
    required this.shiftDataMap,
    required this.patterns,
    this.onBack,  // ← 追加
    this.onConfirmed,
    this.onChanged,
    this.confirmedDays,
    this.vacationDraft,
    this.shiftDraft,
  }) : super(key: key);

  @override
  State<ShiftDetailScreen> createState() => _ShiftDetailScreenState();
}

class _ShiftDetailScreenState extends State<ShiftDetailScreen> {
  late TimeOfDay _customStartTime;
  late TimeOfDay _customEndTime;
  final ShiftRepository _shiftRepository = ShiftRepository();  // ========== Week 3 Day 6-2 追加 ==========
  bool _isSaving = false;  // N117：確定の処理中（上下 2 つの確定ボタンを押せなくする）
  bool _showPastDays = false;  // N245：過去の日を開いているか（覚えない。毎回たたんだ状態で始める）

  @override
  void initState() {
    super.initState();
    _customStartTime = const TimeOfDay(hour: 8, minute: 30);
    _customEndTime = const TimeOfDay(hour: 17, minute: 0);
  }

  @override
  Widget build(BuildContext context) {
    // シフトデータを日付順にソート
    final sortedDates = widget.shiftDataMap.keys.toList()..sort();
    // N140 3/4：有休・半休の未確定（確定でシフトと一緒に書く）
    final vacationDraft = widget.vacationDraft?.call() ?? const VacationDraft();
    // N245：過去の日はたたむ（表示だけ。widget.shiftDataMap は変えず、確定は全部を使う）
    // 区切り・数え方は登録中の一覧（N244）と同じ。カードはシフトだけなので、有休・半休だけの行は数えない（G1）
    final shiftDraft = widget.shiftDraft?.call() ?? const ShiftDraft();
    final splitDates = splitPastDays(sortedDates, (date) => date, DateTime.now());
    final pastCounts = pastDaysCounts(
      pastShiftDates: splitDates.past,
      pastVacationOnlyDates: const [],
      draft: shiftDraft,
    );

    return Scaffold(
      backgroundColor: AppColors.backgroundLight,
      appBar: AppBar(
        backgroundColor: AppColors.backgroundLight,
        elevation: 0,
        centerTitle: true,
        // ========== Week 3 Day 5 削除: 戻るボタンを削除（タブ機能で戻る） ==========
        // leading: IconButton(...) を削除
        // ================================================================
        title: Text(
          'シフト詳細確認',
          style: AppTextStyles.headerStyle,
        ),
        foregroundColor: AppColors.textPrimary,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(1.0),
          child: Container(
            color: AppColors.borderDefault,
            height: 1.0,
          ),
        ),
      ),
      body: SingleChildScrollView(
        child: Padding(
          padding: const EdgeInsets.symmetric(
            vertical: AppDimensions.sectionPaddingVertical,
            horizontal: AppDimensions.sectionPaddingHorizontal,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // ========================
              // サマリー
              // ========================
              Container(
                padding: const EdgeInsets.all(AppDimensions.paddingMedium),
                decoration: BoxDecoration(
                  color: AppColors.primaryGradientStart.withOpacity(0.1),
                  border: Border.all(
                    color: AppColors.primaryGradientStart.withOpacity(0.3),
                  ),
                  borderRadius: BorderRadius.circular(
                    AppDimensions.borderRadiusMedium,
                  ),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '設定済みシフト',
                          style: AppTextStyles.bodyTextStyle.copyWith(
                            fontSize: 12,
                            color: AppColors.textSecondary,  // N241
                          ),
                        ),
                        const SizedBox(height: 4.0),
                        Text(
                          '${widget.shiftDataMap.length}日間',
                          style: AppTextStyles.largeNumberStyle.copyWith(
                            fontSize: 28,
                            color: AppColors.primaryGradientStart,
                          ),
                        ),
                      ],
                    ),
                    Icon(
                      Icons.check_circle,
                      size: 48,
                      color: AppColors.primaryGradientStart,
                    ),
                  ],
                ),
              ),

              const SizedBox(height: AppDimensions.paddingLarge),
              // ========== Week 3 Day 7: 上部シフト保存ボタン ==========
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _isSaving ? null : _saveShifts,  // N117：処理中は押せない
                  style: ElevatedButton.styleFrom(
                     backgroundColor: AppColors.primaryGradientStart,
                     padding: EdgeInsets.symmetric(
                       vertical: AppDimensions.paddingMedium,
                     ),
                     shape: RoundedRectangleBorder(
                       borderRadius: BorderRadius.circular(
                         AppDimensions.borderRadiusMedium,
                       ),
                     ),
                   ),
                   child: Text(
                     'シフトを確定',
                     style: AppTextStyles.bodyTextStyle.copyWith(
                       color: Colors.white,
                       fontWeight: FontWeight.w600,
                       fontSize: 16,
                     ),
                   ),
                 ),
               ),

const SizedBox(height: AppDimensions.paddingLarge),
// ================================================================
              // N140 3/4：有休・半休の未確定（半休は一覧に出ないので、ここで中身が分かるようにする）
              if (!vacationDraft.isEmpty) ...[
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
                  decoration: const BoxDecoration(
                    color: AppColors.draftBannerBg,
                    border: Border(left: BorderSide(color: AppColors.draftAccent, width: 4)),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        vacationDraftHeader(vacationDraft.length),
                        style: AppTextStyles.bodyTextStyle.copyWith(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      ...vacationDraftLines(vacationDraft).map((line) => Padding(
                            padding: const EdgeInsets.only(top: 4.0),
                            child: Text(
                              line,
                              style: AppTextStyles.bodyTextStyle.copyWith(
                                fontSize: 12,
                                color: AppColors.textPrimary,
                              ),
                            ),
                          )),
                    ],
                  ),
                ),
                const SizedBox(height: AppDimensions.paddingLarge),
              ],
              // ========================
              // シフト一覧
              // ========================
              Text(
                'シフト一覧',
                style: AppTextStyles.sectionTitleStyle,
              ),
              const SizedBox(height: AppDimensions.paddingMedium),

              if (sortedDates.isEmpty)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      vertical: AppDimensions.paddingLarge,
                    ),
                    child: Text(
                      'シフトが設定されていません',
                      style: AppTextStyles.bodyTextStyle.copyWith(
                        color: AppColors.textSecondary,  // N241
                      ),
                    ),
                  ),
                )
              else ...[
                // N245：過去の日は見出しのすぐ下の 1 行にたたむ（0 件なら出さない）。開くと過去のカード → 今日以降のカード
                if (pastCounts.count > 0) _buildPastDaysToggle(pastCounts.count, pastCounts.pending),
                if (_showPastDays) ...splitDates.past.map((date) => _buildShiftCardRow(date, shiftDraft)),
                ...splitDates.current.map((date) => _buildShiftCardRow(date, shiftDraft)),
              ],

              const SizedBox(height: AppDimensions.paddingMedium),

              // ========== Week 3 Day 7: シフト一覧下の保存ボタン ==========
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _isSaving ? null : _saveShifts,  // N117：処理中は押せない
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primaryGradientStart,
                    padding: EdgeInsets.symmetric(
                      vertical: AppDimensions.paddingMedium,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(
                        AppDimensions.borderRadiusMedium,
                      ),
                    ),
                  ),
                  child: Text(
                    'シフトを確定',
                    style: AppTextStyles.bodyTextStyle.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 16,
                    ),
                  ),
                ),
              ),
              // ================================================================

              
              const SizedBox(height: AppDimensions.paddingLarge),
            ],
          ),
        ),
      ),
    );
  }

  /// N245：一覧の 1 枚（カードの下の余白つき。過去の日も今日以降も同じ形）
  /// 📝未確定の印は登録中の一覧（N244）と同じ判定（同じ差分にその日があるか）
  Widget _buildShiftCardRow(DateTime date, ShiftDraft shiftDraft) {
    return Padding(
      padding: const EdgeInsets.only(
        bottom: AppDimensions.paddingSmall,
      ),
      child: _buildShiftCard(
        date,
        widget.shiftDataMap[date]!,
        pending: shiftDraft.entries.containsKey(date),
      ),
    );
  }

  /// N245：過去の日をたたむ・開く行（登録中の一覧 N244 と同じ作り。押せる高さ 48dp 以上。大きい文字では折り返す）
  Widget _buildPastDaysToggle(int count, int pending) {
    return Semantics(
      button: true,  // TalkBack でボタンと伝わるように
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() => _showPastDays = !_showPastDays),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48.0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  pastDaysToggleLabel(count: count, pending: pending, expanded: _showPastDays),
                  style: AppTextStyles.bodyTextStyle.copyWith(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.primaryGradientStart,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// ========== Week 6 Fix C: シフトカード（色表示機能追加） ==========
  /// シフトカード
  /// N245：pending なら日付の後ろに「📝未確定」を付ける（G2）
  Widget _buildShiftCard(DateTime date, ShiftData shiftData, {required bool pending}) {
    final pattern = shiftData.pattern;
    final patternColor = pattern?.color ?? AppColors.textMuted;

    // ========== Fix C 修正: ClipRRectで角丸を実現 ==========
    return ClipRRect(
      borderRadius: BorderRadius.circular(
        AppDimensions.borderRadiusMedium,
      ),
      child: Container(
        padding: const EdgeInsets.all(AppDimensions.paddingMedium),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border(
            left: BorderSide(
              color: patternColor,
              width: 8.0,  // ← 色付き左枠の幅
            ),
            top: BorderSide(
              color: AppColors.borderDefault,
            ),
            right: BorderSide(
              color: AppColors.borderDefault,
            ),
            bottom: BorderSide(
              color: AppColors.borderDefault,
            ),
          ),
        ),
        // ===================================================================
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 日付 + 曜日
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // N242：年も出す。大きい文字では「休日」の札を押し出さないよう折り返す
              Flexible(
                child: Text(
                  '${shiftDateText(date)}${pending ? ' 📝未確定' : ''}',  // N245：登録中の一覧と同じ印
                  style: AppTextStyles.bodyTextStyle.copyWith(
                    fontWeight: FontWeight.w600,
                    fontSize: 14,
                  ),
                ),
              ),
              // N104：削除済みの仮パターンも種類は dayOff だが、「休日」の札は出さない
              if (pattern?.patternType == ShiftType.dayOff && pattern?.isDeleted != true)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppDimensions.paddingSmall,
                    vertical: 2.0,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.cardBgAlert,
                    borderRadius: BorderRadius.circular(
                      AppDimensions.borderRadiusSmall,
                    ),
                  ),
                  child: Text(
                    '休日',
                    style: AppTextStyles.bodyTextStyle.copyWith(
                      fontSize: 11,
                      color: AppColors.warningRed,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: AppDimensions.paddingSmall),

          // ========== Fix C 追加: パターン名の前に色付き■を追加 ==========
          // パターン名
          if (pattern != null)
            Row(
              children: [
                // 色を示す小さな■（12×12px）
                Container(
                  width: 12.0,
                  height: 12.0,
                  decoration: BoxDecoration(
                    color: patternColor,
                    borderRadius: BorderRadius.circular(2.0),
                  ),
                ),
                const SizedBox(width: 8.0),
                // パターン名
                Expanded(
                  child: Text(
                    pattern.patternName,
                    style: AppTextStyles.bodyTextStyle.copyWith(
                      fontSize: 13,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          // ===================================================================

          // 時間情報
          if (pattern?.patternType == ShiftType.work &&
              pattern?.startTime != null &&
              pattern?.endTime != null)
            Padding(
              padding: const EdgeInsets.only(
                top: AppDimensions.paddingSmall,
              ),
              child: Text(
                '${pattern!.startTime!.hour.toString().padLeft(2, '0')}:${pattern!.startTime!.minute.toString().padLeft(2, '0')} ～ ${pattern!.endTime!.hour.toString().padLeft(2, '0')}:${pattern!.endTime!.minute.toString().padLeft(2, '0')}',
                style: AppTextStyles.bodyTextStyle.copyWith(
                  fontSize: 12,
                  color: AppColors.textSecondary,  // N241
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),

          // 編集ボタン
          const SizedBox(height: AppDimensions.paddingSmall),
          Align(
            alignment: Alignment.centerRight,
            child: GestureDetector(
              onTap: () {
                _showEditDialog(date, shiftData);
              },
              child: Text(
                '編集',
                style: AppTextStyles.bodyTextStyle.copyWith(
                  fontSize: 12,
                  color: AppColors.primaryGradientStart,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        ],
      ),
      ),  // ← Container と ClipRRect の閉じタグ
    );
  }
  // ==============================================================================

  /// 編集ダイアログ
  void _showEditDialog(DateTime date, ShiftData shiftData) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          title: Text(
            '${shiftDateText(date)}のシフト編集',  // N242
            style: AppTextStyles.sectionTitleStyle,
          ),
          content: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'パターン選択',
                  style: AppTextStyles.bodyTextStyle.copyWith(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
                const SizedBox(height: 8.0),
                ...widget.patterns.map((pattern) {
                  final isSelected = shiftData.pattern?.id == pattern.id;
                  return GestureDetector(
                    onTap: () {
                      setState(() {
                        widget.shiftDataMap[date] = ShiftData(
                          date: date,
                          pattern: pattern,
                        );
                      });
                      widget.onChanged?.call(date, shiftData.pattern, pattern);  // N140 2/4・3/4
                      Navigator.pop(context);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8.0,
                        vertical: 6.0,
                      ),
                      margin: const EdgeInsets.only(bottom: 6.0),
                      decoration: BoxDecoration(
                        color: isSelected
                            ? AppColors.primaryGradientStart.withOpacity(0.1)
                            : AppColors.cardBgGray,
                        borderRadius: BorderRadius.circular(
                          AppDimensions.borderRadiusSmall,
                        ),
                      ),
                      child: Text(
                        pattern.patternName,
                        style: AppTextStyles.bodyTextStyle.copyWith(
                          fontSize: 13,
                          color: isSelected
                              ? AppColors.primaryGradientStart
                              : AppColors.textSecondary,
                          fontWeight:
                              isSelected ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ),
                  );
                }).toList(),
                const SizedBox(height: 16.0),
                Text(
                  '削除',
                  style: AppTextStyles.bodyTextStyle.copyWith(
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                    color: AppColors.warningRed,
                  ),
                ),
                const SizedBox(height: 8.0),
                GestureDetector(
                  onTap: () {
                    print('🔍 削除ボタンタップ開始 - date: $date');

                    // N117：ここではアラームを取り消さない（DB はまだ変わらないため）
                    // 「シフトを確定」で DB に書けたあと、消した日の pre はまとめて取り消される
                    setState(() {
                      widget.shiftDataMap.remove(date);
                    });
                    widget.onChanged?.call(date, shiftData.pattern, null);  // N140 2/4・3/4

                    print('🔍 ダイアログを閉じる');
                    Navigator.pop(context);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8.0,
                      vertical: 6.0,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.cardBgAlert,
                      borderRadius: BorderRadius.circular(
                        AppDimensions.borderRadiusSmall,
                      ),
                    ),
                    child: Text(
                      'このシフトを削除',
                      style: AppTextStyles.bodyTextStyle.copyWith(
                        fontSize: 13,
                        color: AppColors.warningRed,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(
                'キャンセル',
                style: AppTextStyles.bodyTextStyle.copyWith(
                  color: AppColors.textSecondary,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  /// ========== Phase 3.2 修正: シフト保存 + アラームスケジュール ==========
  /// シフトを保存 + アラームをスケジュール
  /// N117：処理中は確定ボタンを押せない（二度押しで全件削除と作り直しが入り混じらないように）
  Future<void> _saveShifts() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);
    try {
      if (!await _confirmDeleteAllIfNeeded()) return;
      await _saveShiftsAndScheduleAlarms();
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  /// N140 2/4：0 日で確定するときだけ、全部消してよいか確かめる。進んでよければ true
  Future<bool> _confirmDeleteAllIfNeeded() async {
    final confirmedDays = widget.confirmedDays?.call() ?? 0;
    if (!shouldConfirmDeleteAll(
      shiftDays: widget.shiftDataMap.length,
      confirmedDays: confirmedDays,
    )) {
      return true;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text(deleteAllDialogTitle),
        content: Text(deleteAllDialogBody(confirmedDays)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('やめる'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('削除して確定'),
          ),
        ],
      ),
    );
    return confirmed == true && mounted;
  }

  /// N258 4/5：起きて取り消した pre の記録（wakeCancelledPreKey）を読む（reschedule の _readWakeCancelledPre と同じ中身）
  /// 記録がない・壊れている・読めない（例外）→ null（呼び出し元は今までどおり登録する）。例外は外に出さない
  Future<WakeCancelledPre?> _readWakeCancelledPre() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(wakeCancelledPreKey);
      if (raw == null) return null;
      final memory = decodeWakeCancelledPre(raw);
      if (memory == null) {
        debugPrint('⚠️ [ShiftDetail] 起きて取り消した pre の記録が壊れていたため無視します');
      }
      return memory;
    } catch (e) {
      debugPrint('❌ [ShiftDetail] 起きて取り消した pre の記録を読めませんでした（今までどおり登録します）: $e');
      return null;
    }
  }

  Future<void> _saveShiftsAndScheduleAlarms() async {
    // N133：登録の途中でタブを切り替えても結果を知らせるよう、最初の await より前に取得
    final messenger = ScaffoldMessenger.of(context);
    final onConfirmed = widget.onConfirmed;  // N140：同じく最初の await より前に取得
    // ========== デバッグログ追加 ==========
    print('💾 保存開始 - シフト数: ${widget.shiftDataMap.length}');
    print('💾 保存データ:');
    for (final entry in widget.shiftDataMap.entries) {
      print('  - ${entry.key.toIso8601String()}: ${entry.value.pattern?.patternName}');
    }
    // ====================================

    // Map<DateTime, ShiftData> を Map<DateTime, ShiftPatternModel?> に変換
    final Map<DateTime, ShiftPatternModel?> patternMap = {};
    for (final entry in widget.shiftDataMap.entries) {
      patternMap[entry.key] = entry.value.pattern;
    }

    // ✅ ShiftPre: 出勤前アラームの設定値を1回だけ取得（行がなければ既定の30分）
    // N118：読めなかったら確定ごとやめる（シフト・アラームには触らず、未確定は ShiftDraftStore に残る）
    // N118 2b：タブを移っていても、先に取った messenger で知らせる
    // N124：音も同じ設定から読む（行がなければ 'default'）
    final int alarmTimeBeforeShift;
    final String selectedAlarmSound;
    try {
      final alarmSettings = await _shiftRepository.getAppSettings('test_user');
      alarmTimeBeforeShift = alarmSettings?.alarmTimeBeforeShift ?? 30;
      selectedAlarmSound = alarmSettings?.selectedAlarmSound ?? 'default';
    } catch (e) {
      debugPrint('Error loading settings before saving shifts: $e');
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        const SnackBar(
          content: Text('❌ 設定を読み込めなかったため、確定しませんでした。入れたシフトは未確定のまま残っています。もう一度「シフトを確定」を押してください'),
          backgroundColor: AppColors.warningRed,
          duration: Duration(seconds: 4),
        ),
      );
      return;
    }

    // N117：全件削除と作り直しを 1 つのトランザクションで行う（失敗したら確定前の行に戻る）
    // アラームはこれが成功してから動かす（失敗したらアラームには一切触らない）
    // N140 3/4：有休・半休の未確定も同じトランザクションで書く（押した時点の差分）
    final vacationChanges = vacationSaveChanges(widget.vacationDraft?.call() ?? const VacationDraft());
    final List<({String shiftDate, String? patternId})> oldShifts;
    try {
      oldShifts = await _shiftRepository.replaceAllShifts(patternMap, vacationChanges: vacationChanges);
    } catch (e) {
      // 詳細確認画面に残り（編集した内容はそのまま）、アラームには進まない
      debugPrint('Error saving shifts: $e');
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        SnackBar(
          content: Text('❌ シフトの保存に失敗しました: $e'),
          backgroundColor: AppColors.warningRed,
          duration: const Duration(seconds: 4),
        ),
      );
      return;
    }

    print('✅ DB保存完了');
    onConfirmed?.call();  // N140：アラームの結果に関係なく、DB に書けたら未確定はなくなる

    // N117：古い行の日の pre を取り消し、新しい出勤日の pre を登録する（どちらも今日〜CalendarRange の終わり）
    // N180 3/3：昨日から（前日の欄の 0:00〜4:59 開始の pre は今日鳴ることがあるため）
    final confirmedAt = DateTime.now();
    final plan = confirmAlarmPlan(
      oldShifts,
      patternMap,
      DateTime(confirmedAt.year, confirmedAt.month, confirmedAt.day - 1),
      CalendarRange.lastDate,
    );
    String? alarmErrorCode;  // ✅ Step2-2: 取り消し・登録の失敗を記録（EXACT_ALARM_DENIED を優先）

    // ✅ H3: pre だけを取り消す（main＝起床アラームは残す）。1 日失敗しても最後まで続ける
    // N257 5/5（N237）：false（取り消しの失敗）も例外も数え、登録の ⚠️ とは別の ⚠️ で知らせる
    final preCancelFailedDays = await cancelPreAlarmsCountingFailures(plan.cancel, AlarmService.cancelPreAlarm);
    print('🔕 古いシフトの出勤前アラーム（pre）を取り消し: ${plan.cancel.length}件（失敗 $preCancelFailedDays件）');

    // ✅ ========== Phase 3.2 追加: アラームをスケジュール ==========
    print('⏰ アラームスケジュール開始...');
    // N258 4/5：起きて取り消した pre（欄の日付・鳴る時刻が同じもの）は登録しない
    // 見送りは alarmErrorCode に入れない（⚠️ を出さない）。SnackBar も変えない
    var skippedByWake = 0;
    // N117：シフトは保存できているので、ここで例外が起きても「保存に失敗」にはせず、アラームの ⚠️ で知らせる
    try {
      // ✅ ShiftPre: 出勤前アラームの設定値は確定の前に読んだもの（N118）を使う
      // ✅ ShiftPre: 出勤前アラームが「無効（0）」なら登録しない
      if (alarmTimeBeforeShift <= 0) {
        print('ℹ️ 出勤前アラームが無効（0）のため、シフト勤務アラームは登録しません');
      } else {
        // 記録を読めない・壊れているときは null（今までどおり登録する）
        final wakeCancelled = plan.schedule.isEmpty ? null : await _readWakeCancelledPre();
        for (final shift in plan.schedule) {
          if (confirmPreSkippedByWake(wakeCancelled, shift.date, shift.startAt, alarmTimeBeforeShift, confirmedAt)) {
            debugPrint('⏭️ [ShiftDetail] 起きて取り消した pre のため登録しません'
                '（欄 ${shift.date}、鳴る ${shift.startAt.subtract(Duration(minutes: alarmTimeBeforeShift))}）');
            skippedByWake++;
            continue;
          }
          print('🔔 アラームスケジュール: ${shift.date}, 出勤時刻: ${shift.startTime.hour}:${shift.startTime.minute}');

          // N180 3/3：pre だけを、実際の開始（startAt。0:00〜4:59 開始は翌日）から登録する。ID は登録した日
          final errorCode = await AlarmService.schedulePreAlarm(
            shiftDate: shift.date,
            startAt: shift.startAt,
            minutes: alarmTimeBeforeShift,  // ✅ ShiftPre: 5分前固定を廃止し、設定値を使用
            selectedAlarmSound: selectedAlarmSound,  // N124：設定の音（確定の前に読んだもの）
          );
          if (errorCode != null && alarmErrorCode != 'EXACT_ALARM_DENIED') {
            alarmErrorCode = errorCode;
          }
        }
      }
      // ✅ Step1-B: 過去時刻はスキップされ得るため「完了」と断定しない
      print('📨 アラーム登録処理を実行完了（${plan.schedule.length - skippedByWake}件、起床で見送り $skippedByWake件） ※登録/スキップの結果は [AlarmService] ログを参照');
    } catch (e) {
      debugPrint('Error scheduling shift alarms: $e');
      if (alarmErrorCode != 'EXACT_ALARM_DENIED') alarmErrorCode = 'SCHEDULE_FAILED';
    }
    // ==============================================================

    // 成功メッセージ
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: const Text('✅ シフトを保存しました'),
        backgroundColor: AppColors.primaryGradientStart,
        duration: const Duration(seconds: 2),
      ),
    );
    // ✅ Step2-2: アラームの取り消し・登録に失敗した場合は、保存完了の後に警告を1回だけ表示
    final alarmError = AlarmService.alarmErrorMessage(alarmErrorCode);
    if (alarmError != null) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(alarmError),
          backgroundColor: Colors.orange,
          duration: const Duration(seconds: 6),
        ),
      );
    }
    // N257 5/5（N237）：取り消せなかった pre があれば、前を消さずに続けて出す
    if (preCancelFailedDays > 0) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(preCancelFailedText(preCancelFailedDays)),
          backgroundColor: Colors.orange,
          duration: const Duration(seconds: 6),
        ),
      );
    }

    // onBack コールバック実行で戻る（タブを切り替えたあとは、別の画面の入力を消さないよう呼ばない）
    if (!mounted) return;
    if (widget.onBack != null) {
      widget.onBack!();
    }
  }
  // ==============================================================================
  // ==============================================================================
}