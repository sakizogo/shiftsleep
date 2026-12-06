// N232 1/3：有休の取得日の一覧（統計カードの使用日数の箱から開くボトムシート）の純関数
//
// - 年度は付与日で区切る（統計カードの「使用日数（10/1〜）」と同じ FiscalYear）
// - 1 つの列は「取得済み（今日より前）」「予定（今日以降）」「未確定（シフト管理の VacationDraft）」の 3 つに分ける
// - 計は確定済み（DB の行）だけ。未確定は入れない（統計カードの使用日数とそろえる）
// - 日付は年・月・日だけで比べる（toLocal() は通さない。Z つきの行も同じ日になる）
import 'package:shiftsleep/models/vacation_model.dart';
import 'package:shiftsleep/repositories/vacation_repository.dart';
import 'package:shiftsleep/services/shift_draft.dart';
import 'package:shiftsleep/services/vacation_days_text.dart';  // N246

/// 使用日数の箱に足す、押せると分かる小さな文字
/// N236：▶（U+25B6）は端末によって絵文字になるので使わない。右に Icons.chevron_right を並べる
const vacationUsageListLinkText = '一覧';

/// ボトムシートの見出し
const vacationUsageListTitle = '有休の取得日';

/// 列の見出し
const vacationUsagePreviousYearTitle = '前年度';
const vacationUsageCurrentYearTitle = '今年度';

/// 予定（今日以降）の区切り
const vacationUsagePlannedDivider = '── 予定 ──';

/// 未確定（シフト管理で入れて、まだ確定していない）の区切り
const vacationUsagePendingDivider = '── 未確定 ──';

/// 未確定の削除の行の文字
const vacationUsageCancelLabel = '取消';

/// 一覧の 1 行の種類
enum VacationUsageRowKind {
  /// 今日より前（取得済み）
  taken,

  /// 今日以降（予定）
  planned,

  /// 未確定（シフト管理の VacationDraft）
  pending,
}

/// 一覧の 1 行（例：「1/5 有休」「3/12 半休」「12/28 取消」）
class VacationUsageRow {
  /// その日（時刻なし）
  final DateTime date;

  /// 日数（1.0 か 0.5 など）。null は未確定の削除（取消）
  final double? days;

  final VacationUsageRowKind kind;

  const VacationUsageRow({required this.date, required this.days, required this.kind});

  /// 行の左の日付（例：1/5）
  String get dateText => vacationRowDateText(date);

  /// 行の右の文字（有休・半休・取消）
  String get label {
    final d = days;
    return d == null ? vacationUsageCancelLabel : vacationRowLabel(d);
  }
}

/// 1 つの年度の列
class VacationUsageColumn {
  final FiscalYear fiscalYear;

  /// 取得済み（今日より前・古い順）
  final List<VacationUsageRow> taken;

  /// 予定（今日以降・古い順）
  final List<VacationUsageRow> planned;

  /// 未確定（日付順）
  final List<VacationUsageRow> pending;

  /// 確定済みの合計（未確定は入れない）
  final double total;

  const VacationUsageColumn({
    required this.fiscalYear,
    required this.taken,
    required this.planned,
    required this.pending,
    required this.total,
  });

  /// 見出しの下の短い開始日（例：25/10/1〜）
  String get startText => fiscalYearShortLabel(fiscalYear);

  /// 列の下の合計（例：計 3.5 日）
  String get totalText => vacationTotalText(total);

  /// 確定済みの行があるか
  bool get hasRecords => taken.isNotEmpty || planned.isNotEmpty;

  /// 何か 1 行でも出すものがあるか（確定済みか未確定）
  bool get hasAnyRows => hasRecords || pending.isNotEmpty;
}

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);

/// 今年度の 1 つ前の年度。求まらなければ null
/// - 暦年に戻しているとき（付与日が未登録・初回の付与がまだ）：前の暦年（1/1〜12/31）
/// - 付与年度のとき：1 つ前の付与日〜今年度の開始日の前日。今年度が初回の付与の年度なら null
///   （付与日は accrualDateForYear で求める。初回が 2/29 の人も N61 と同じ規則になる）
FiscalYear? previousFiscalYear(FiscalYear current, DateTime? firstAccrualDate) {
  if (current.isCalendarYear) {
    final year = current.start.year - 1;
    return FiscalYear(
      start: DateTime(year, 1, 1),
      end: DateTime(year, 12, 31),
      isCalendarYear: true,
    );
  }
  if (firstAccrualDate == null) return null;
  final index = current.start.year - firstAccrualDate.year;
  if (index <= 0) return null;
  final start = VacationRepository.accrualDateForYear(firstAccrualDate, index - 1);
  final currentStart = _dateOnly(current.start);
  if (!start.isBefore(currentStart)) return null;  // 万一のため（今年度の開始日が付与日とずれているとき）
  return FiscalYear(
    start: start,
    end: DateTime(currentStart.year, currentStart.month, currentStart.day - 1),
  );
}

/// 一覧のために vacation_usage を読む期間（前年度があればその開始日〜今年度の終了日）
({DateTime start, DateTime end}) vacationUsageListRange(FiscalYear current, FiscalYear? previous) {
  return (start: previous?.start ?? current.start, end: current.end);
}

/// 見出しの下の短い開始日（年は下 2 桁。例：25/10/1〜）
String fiscalYearShortLabel(FiscalYear fiscalYear) {
  final start = fiscalYear.start;
  final yy = (start.year % 100).toString().padLeft(2, '0');
  return '$yy/${start.month}/${start.day}〜';
}

/// 行の日付（例：1/5）
String vacationRowDateText(DateTime date) => '${date.month}/${date.day}';

/// 行の右の文字。0.5 は半休、1.0 は有休、それ以外（読み込みや昔のデータ）は日数
String vacationRowLabel(double days) {
  if (days == 0.5) return '半休';
  if (days == 1.0) return '有休';
  return vacationDaysText(days);
}

/// 列の下の合計（統計カードと同じく小数 1 桁。例：計 3.5 日）
String vacationTotalText(double total) => '計 ${total.toStringAsFixed(1)} 日';

int _compareRows(VacationUsageRow a, VacationUsageRow b) {
  final byDate = a.date.compareTo(b.date);
  if (byDate != 0) return byDate;
  return (a.days ?? 0).compareTo(b.days ?? 0);  // 同じ日が 2 行あっても並びを決める（N234）
}

/// 1 つの年度の列を作る
/// - usages：DB の行（年度の外の行は捨てる。並びは問わない）
/// - draft：シフト管理の未確定（年度の外の日は捨てる）。過去の日でも「未確定」に入れる
/// - today：取得済みと予定の境目（今日ちょうどは予定）
VacationUsageColumn buildVacationUsageColumn({
  required FiscalYear fiscalYear,
  required List<VacationUsage> usages,
  required VacationDraft draft,
  required DateTime today,
}) {
  final todayDate = _dateOnly(today);
  final taken = <VacationUsageRow>[];
  final planned = <VacationUsageRow>[];
  double total = 0.0;
  for (final usage in usages) {
    if (!fiscalYear.contains(usage.usageDate)) continue;
    final date = _dateOnly(usage.usageDate);
    total += usage.daysUsed;
    if (date.isBefore(todayDate)) {
      taken.add(VacationUsageRow(date: date, days: usage.daysUsed, kind: VacationUsageRowKind.taken));
    } else {
      planned.add(VacationUsageRow(date: date, days: usage.daysUsed, kind: VacationUsageRowKind.planned));
    }
  }
  final pending = <VacationUsageRow>[
    for (final entry in draft.entries.entries)
      if (fiscalYear.contains(entry.key))
        VacationUsageRow(date: _dateOnly(entry.key), days: entry.value.days, kind: VacationUsageRowKind.pending),
  ];
  taken.sort(_compareRows);
  planned.sort(_compareRows);
  pending.sort(_compareRows);
  return VacationUsageColumn(
    fiscalYear: fiscalYear,
    taken: taken,
    planned: planned,
    pending: pending,
    total: total,
  );
}

/// 前年度の列を出すか（D2：前年度の期間がないか、出す行が 1 行もなければ今年度だけ）
/// 未確定だけがある前年度も出す（未確定の行が見えなくならないように）
bool showPreviousColumn(VacationUsageColumn? previous) => previous != null && previous.hasAnyRows;

/// 2 列（左右）に並べるか。入りきらなければ上下（今年度が上）
/// - availableWidth：シートの中で使える幅
/// - widestContentWidth：今の文字の大きさで測った、列の中でいちばん長いもの（行・見出し・計）の幅
/// - gap：2 列のあいだの幅
bool useTwoColumns({
  required double availableWidth,
  required double widestContentWidth,
  required double gap,
}) {
  final columnWidth = (availableWidth - gap) / 2;
  return columnWidth >= widestContentWidth;
}
