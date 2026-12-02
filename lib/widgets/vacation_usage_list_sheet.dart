// N232 2/3：有休の取得日の一覧のボトムシート
//
// - 中身は 1/3 の VacationUsageColumn を受け取って出すだけ（DB は読まない）
// - 2 列（左が前年度・右が今年度。同じ幅）か、入りきらなければ上下（今年度が上）
//   今の textScaler で TextPainter を使って「いちばん長いもの（行・見出し・計・区切り）」を測り、useTwoColumns で決める
// - 行は「日付（決まった幅・数字の幅をそろえる）」と「有休・半休・取消（列の右端にそろえる）」
// - 上から 取得済み →「── 予定 ──」と予定の行 →「── 未確定 ──」と未確定の行。行がない区切りは出さない
// - 列の下に「計 ○ 日」（右そろえ。確定済みだけ）
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:shiftsleep/constants/colors.dart';
import 'package:shiftsleep/services/vacation_usage_list.dart';

/// 列に出す行が 1 行もないときの 1 行（列の幅で折り返してよいので、幅は測らない）
const vacationUsageListEmptyText = 'まだ記録はありません';

/// 列の見出しの文字の大きさ・行の文字の大きさなど
const double _titleFontSize = 16;
const double _columnTitleFontSize = 14;
const double _startFontSize = 12;
const double _rowFontSize = 14;
const double _dividerFontSize = 12;
const double _totalFontSize = 14;

/// 日付と「有休・半休」のあいだの最低のすき間
const double _rowGap = 12;

/// 2 列のあいだのすき間
const double vacationUsageColumnGap = 24;

/// 上下に並べたときの列のあいだ
const double _stackedGap = 24;

/// 日付の幅を決めるために測る、いちばん長い日付（数字の幅はそろえるので、どの数字でも同じ幅）
const String _widestDateSample = '12/31';

/// シートの背景（白。予定・未確定の文字のコントラストはこの色で確かめる）
const Color vacationUsageListSheetBackground = Colors.white;

/// シートの高さの上限（画面の高さに対する割合）
const double _maxSheetHeightFactor = 0.8;

/// 有休の取得日の一覧のシートを開く。previous は前年度の列（なければ null）
Future<void> showVacationUsageListSheet(
  BuildContext context,
  VacationUsageColumn? previous,
  VacationUsageColumn current,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,  // 高さは下の ConstrainedBox で画面の 8 割までにする
    // 予定・未確定の文字の 4.5:1 は白い背景で確かめた値。Material 3 の既定（少し色のついた背景）だと予定の文字が 4.5:1 を下回る
    backgroundColor: vacationUsageListSheetBackground,
    builder: (sheetContext) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetContext).height * _maxSheetHeightFactor,
        ),
        child: VacationUsageListSheet(previous: previous, current: current),
      ),
    ),
  );
}

/// シートの中身（見出しは止めたまま、一覧はスクロールできる）
class VacationUsageListSheet extends StatelessWidget {
  final VacationUsageColumn? previous;
  final VacationUsageColumn current;

  const VacationUsageListSheet({super.key, required this.previous, required this.current});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Text(
            vacationUsageListTitle,
            style: TextStyle(fontSize: _titleFontSize, fontWeight: FontWeight.bold),
          ),
        ),
        Flexible(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
            child: _VacationUsageColumns(previous: previous, current: current),
          ),
        ),
      ],
    );
  }
}

/// 文字の形（DefaultTextStyle に重ねたもの。表示と幅を測るのに同じものを使う）
class _Styles {
  final TextStyle columnTitle;
  final TextStyle start;
  final TextStyle row;
  final TextStyle divider;
  final TextStyle total;
  final TextStyle empty;

  _Styles(TextStyle base)
      : columnTitle = base.merge(const TextStyle(fontSize: _columnTitleFontSize, fontWeight: FontWeight.bold)),
        start = base.merge(TextStyle(
          fontSize: _startFontSize,
          color: AppColors.textSecondary,
          fontFeatures: const [FontFeature.tabularFigures()],
        )),
        row = base.merge(TextStyle(
          fontSize: _rowFontSize,
          color: AppColors.textPrimary,
          fontFeatures: const [FontFeature.tabularFigures()],
        )),
        divider = base.merge(const TextStyle(fontSize: _dividerFontSize, fontWeight: FontWeight.w600)),
        total = base.merge(TextStyle(
          fontSize: _totalFontSize,
          fontWeight: FontWeight.bold,
          color: AppColors.textPrimary,
          fontFeatures: const [FontFeature.tabularFigures()],
        )),
        empty = base.merge(TextStyle(fontSize: _rowFontSize, color: AppColors.textSecondary));

  /// 行の文字の色（取得済みはふつう・予定はオレンジ・未確定は灰色）
  TextStyle rowFor(VacationUsageRowKind kind) {
    switch (kind) {
      case VacationUsageRowKind.taken:
        return row;
      case VacationUsageRowKind.planned:
        return row.copyWith(color: AppColors.vacationPlannedText);
      case VacationUsageRowKind.pending:
        return row.copyWith(color: AppColors.vacationPendingText);
    }
  }
}

/// 1 行の幅（今の文字の大きさで測る）
double _textWidth(String text, TextStyle style, TextScaler textScaler) {
  final painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    textScaler: textScaler,
    maxLines: 1,
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

class _VacationUsageColumns extends StatelessWidget {
  final VacationUsageColumn? previous;
  final VacationUsageColumn current;

  const _VacationUsageColumns({required this.previous, required this.current});

  @override
  Widget build(BuildContext context) {
    final styles = _Styles(DefaultTextStyle.of(context).style);
    final textScaler = MediaQuery.textScalerOf(context);
    final dateWidth = _textWidth(_widestDateSample, styles.row, textScaler);
    final previousColumn = showPreviousColumn(previous) ? previous : null;

    Widget columnOf(VacationUsageColumn column, String title, String keyName) => _VacationUsageColumnView(
          key: ValueKey('vacationUsageColumn-$keyName'),
          column: column,
          title: title,
          styles: styles,
          dateWidth: dateWidth,
        );

    final currentView = columnOf(current, vacationUsageCurrentYearTitle, 'current');
    if (previousColumn == null) return currentView;  // 前年度を出さない：今年度だけを幅いっぱいに
    final previousView = columnOf(previousColumn, vacationUsagePreviousYearTitle, 'previous');

    final widest = math.max(
      _widestContentWidth(previousColumn, vacationUsagePreviousYearTitle, styles, textScaler, dateWidth),
      _widestContentWidth(current, vacationUsageCurrentYearTitle, styles, textScaler, dateWidth),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final twoColumns = useTwoColumns(
          availableWidth: constraints.maxWidth,
          widestContentWidth: widest,
          gap: vacationUsageColumnGap,
        );
        if (twoColumns) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: previousView),
              const SizedBox(width: vacationUsageColumnGap),
              Expanded(child: currentView),
            ],
          );
        }
        // 上下：今年度が上
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            currentView,
            const SizedBox(height: _stackedGap),
            previousView,
          ],
        );
      },
    );
  }

  /// 列の中でいちばん長いもの（行・見出し・開始日・区切り・計）の幅。「記録なし」の 1 行は折り返すので入れない
  static double _widestContentWidth(
    VacationUsageColumn column,
    String title,
    _Styles styles,
    TextScaler textScaler,
    double dateWidth,
  ) {
    final widths = <double>[
      _textWidth(title, styles.columnTitle, textScaler),
      _textWidth(column.startText, styles.start, textScaler),
      _textWidth(column.totalText, styles.total, textScaler),
      if (column.planned.isNotEmpty) _textWidth(vacationUsagePlannedDivider, styles.divider, textScaler),
      if (column.pending.isNotEmpty) _textWidth(vacationUsagePendingDivider, styles.divider, textScaler),
      for (final row in [...column.taken, ...column.planned, ...column.pending])
        dateWidth + _rowGap + _textWidth(row.label, styles.row, textScaler),
    ];
    return widths.fold(0.0, math.max);
  }
}

/// 1 つの年度の列
class _VacationUsageColumnView extends StatelessWidget {
  final VacationUsageColumn column;
  final String title;
  final _Styles styles;
  final double dateWidth;

  const _VacationUsageColumnView({
    super.key,
    required this.column,
    required this.title,
    required this.styles,
    required this.dateWidth,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(title, style: styles.columnTitle),
        Text(column.startText, style: styles.start),
        const SizedBox(height: 8),
        if (!column.hasAnyRows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Text(vacationUsageListEmptyText, style: styles.empty),
          ),
        for (final row in column.taken) _row(row),
        if (column.planned.isNotEmpty) ...[
          _divider(vacationUsagePlannedDivider, AppColors.vacationPlannedLine, AppColors.vacationPlannedText),
          for (final row in column.planned) _row(row),
        ],
        if (column.pending.isNotEmpty) ...[
          _divider(vacationUsagePendingDivider, AppColors.vacationPendingLine, AppColors.vacationPendingText),
          for (final row in column.pending) _row(row),
        ],
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: Text(column.totalText, style: styles.total),
        ),
      ],
    );
  }

  /// 1 行：左に日付（決まった幅）、右端に「有休・半休・取消」
  Widget _row(VacationUsageRow row) {
    final style = styles.rowFor(row.kind);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: dateWidth,
            child: Text(row.dateText, style: style, maxLines: 1, softWrap: false),
          ),
          const SizedBox(width: _rowGap),
          Expanded(
            child: Text(row.label, style: style, textAlign: TextAlign.right, maxLines: 1, softWrap: false),
          ),
        ],
      ),
    );
  }

  /// 区切り（例：── 予定 ──）。「──」は線の色、言葉は文字の色。読み上げは言葉だけ
  Widget _divider(String text, Color lineColor, Color textColor) {
    final parts = text.split(' ');
    final hasDashes = parts.length == 3;
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 2),
      child: Text.rich(
        TextSpan(
          style: styles.divider.copyWith(color: textColor),
          children: hasDashes
              ? [
                  TextSpan(text: '${parts[0]} ', style: TextStyle(color: lineColor)),
                  TextSpan(text: parts[1]),
                  TextSpan(text: ' ${parts[2]}', style: TextStyle(color: lineColor)),
                ]
              : [TextSpan(text: text)],
        ),
        textAlign: TextAlign.center,
        semanticsLabel: hasDashes ? parts[1] : text,
      ),
    );
  }
}
