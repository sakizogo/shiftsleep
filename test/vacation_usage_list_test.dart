import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/models/vacation_model.dart';
import 'package:shiftsleep/repositories/vacation_repository.dart';
import 'package:shiftsleep/services/shift_draft.dart';
import 'package:shiftsleep/services/vacation_usage_list.dart';

// N232 1/3：有休の取得日の一覧の純関数のテスト。today はすべて固定する

VacationUsage usage(DateTime date, [double days = 1.0]) {
  return VacationUsage.create(
    userId: 'test_user',
    usageDate: date,
    daysUsed: days,
  );
}

VacationDraft draftOf(Map<DateTime, ({double? days, double? baseDays})> entries) {
  return VacationDraft({
    for (final e in entries.entries)
      e.key: VacationDraftEntry(days: e.value.days, baseDays: e.value.baseDays),
  });
}

List<String> texts(List<VacationUsageRow> rows) => [for (final r in rows) '${r.dateText} ${r.label}'];

void main() {
  final first = DateTime(2020, 10, 1);
  final current = FiscalYear(start: DateTime(2026, 10, 1), end: DateTime(2027, 9, 30));
  final today = DateTime(2026, 12, 2, 15, 30);  // 時刻つき（日付だけで比べることも確かめる）

  group('previousFiscalYear', () {
    test('1. 付与年度：1 つ前の付与日〜今年度の開始日の前日', () {
      final prev = previousFiscalYear(current, first)!;
      expect(prev.start, DateTime(2025, 10, 1));
      expect(prev.end, DateTime(2026, 9, 30));
      expect(prev.isCalendarYear, isFalse);
    });

    test('2. 今年度が初回の付与の年度 → null', () {
      final fy = FiscalYear(start: DateTime(2020, 10, 1), end: DateTime(2021, 9, 30));
      expect(previousFiscalYear(fy, first), isNull);
    });

    test('3. 今年度が 2 回目の付与の年度 → 初回の付与の年度', () {
      final fy = FiscalYear(start: DateTime(2021, 10, 1), end: DateTime(2022, 9, 30));
      final prev = previousFiscalYear(fy, first)!;
      expect(prev.start, DateTime(2020, 10, 1));
      expect(prev.end, DateTime(2021, 9, 30));
    });

    test('4. 初回 2/29：今年度 2025/2/28〜 → 前年度 2024/2/29〜2025/2/27', () {
      final leapFirst = DateTime(2020, 2, 29);
      final fy = VacationRepository.fiscalYearOn(leapFirst, DateTime(2025, 6, 1))!;
      expect(fy.start, DateTime(2025, 2, 28));
      final prev = previousFiscalYear(fy, leapFirst)!;
      expect(prev.start, DateTime(2024, 2, 29));
      expect(prev.end, DateTime(2025, 2, 27));
    });

    test('5. 初回 2/29：今年度 2024/2/29〜 → 前年度 2023/2/28〜2024/2/28', () {
      final leapFirst = DateTime(2020, 2, 29);
      final fy = VacationRepository.fiscalYearOn(leapFirst, DateTime(2024, 6, 1))!;
      expect(fy.start, DateTime(2024, 2, 29));
      final prev = previousFiscalYear(fy, leapFirst)!;
      expect(prev.start, DateTime(2023, 2, 28));
      expect(prev.end, DateTime(2024, 2, 28));
    });

    test('6. 時刻つきの初回付与日（9 時）でも、前年度は日付だけ', () {
      final prev = previousFiscalYear(current, DateTime(2020, 10, 1, 9))!;
      expect(prev.start, DateTime(2025, 10, 1));
      expect(prev.end, DateTime(2026, 9, 30));
    });

    test('7. 暦年に戻しているとき → 前の暦年（付与日がなくても）', () {
      final calendar = FiscalYear(start: DateTime(2026, 1, 1), end: DateTime(2026, 12, 31), isCalendarYear: true);
      final prev = previousFiscalYear(calendar, null)!;
      expect(prev.start, DateTime(2025, 1, 1));
      expect(prev.end, DateTime(2025, 12, 31));
      expect(prev.isCalendarYear, isTrue);
    });

    test('8. 付与年度なのに初回付与日が null → null', () {
      expect(previousFiscalYear(current, null), isNull);
    });

    test('9. 前年度の終わりと今年度の始まりがすき間なくつながる', () {
      final prev = previousFiscalYear(current, first)!;
      expect(prev.end.add(const Duration(days: 1)), current.start);
    });
  });

  group('vacationUsageListRange', () {
    test('10. 前年度があれば前年度の開始日〜今年度の終了日', () {
      final range = vacationUsageListRange(current, previousFiscalYear(current, first));
      expect(range.start, DateTime(2025, 10, 1));
      expect(range.end, DateTime(2027, 9, 30));
    });

    test('11. 前年度がなければ今年度だけ', () {
      final range = vacationUsageListRange(current, null);
      expect(range.start, DateTime(2026, 10, 1));
      expect(range.end, DateTime(2027, 9, 30));
    });
  });

  group('文字', () {
    test('12. 見出しの開始日：年は下 2 桁（25/10/1〜・26/1/1〜・2005 年は 05）', () {
      expect(fiscalYearShortLabel(FiscalYear(start: DateTime(2025, 10, 1), end: DateTime(2026, 9, 30))), '25/10/1〜');
      expect(
        fiscalYearShortLabel(FiscalYear(start: DateTime(2026, 1, 1), end: DateTime(2026, 12, 31), isCalendarYear: true)),
        '26/1/1〜',
      );
      expect(fiscalYearShortLabel(FiscalYear(start: DateTime(2005, 4, 1), end: DateTime(2006, 3, 31))), '05/4/1〜');
    });

    test('13. 行の日付は M/d（0 を付けない）', () {
      expect(vacationRowDateText(DateTime(2027, 1, 5)), '1/5');
      expect(vacationRowDateText(DateTime(2026, 12, 24)), '12/24');
    });

    test('14. 行の右の文字：1.0 は有休・0.5 は半休・それ以外は日数', () {
      expect(vacationRowLabel(1.0), '有休');
      expect(vacationRowLabel(0.5), '半休');
      expect(vacationRowLabel(1.5), '1.5日');
    });

    test('15. 計は小数 1 桁（0 日・0.5 日単位）', () {
      expect(vacationTotalText(0), '計 0.0 日');
      expect(vacationTotalText(3.5), '計 3.5 日');
      expect(vacationTotalText(12), '計 12.0 日');
    });

    test('16. 行の文字に絵文字・曜日・「（未確定）」を付けない', () {
      final row = VacationUsageRow(date: DateTime(2026, 12, 24), days: 0.5, kind: VacationUsageRowKind.pending);
      expect('${row.dateText} ${row.label}', '12/24 半休');
    });
  });

  group('buildVacationUsageColumn', () {
    test('17. 今日より前は取得済み・今日ちょうどと今日より後は予定（どちらも古い順）', () {
      final column = buildVacationUsageColumn(
        fiscalYear: current,
        usages: [
          usage(DateTime(2027, 1, 5)),
          usage(DateTime(2026, 10, 3), 0.5),
          usage(DateTime(2026, 12, 2)),
          usage(DateTime(2026, 12, 1)),
        ],
        draft: const VacationDraft(),
        today: today,
      );
      expect(texts(column.taken), ['10/3 半休', '12/1 有休']);
      expect(texts(column.planned), ['12/2 有休', '1/5 有休']);
      expect(column.pending, isEmpty);
      expect(column.taken.every((r) => r.kind == VacationUsageRowKind.taken), isTrue);
      expect(column.planned.every((r) => r.kind == VacationUsageRowKind.planned), isTrue);
    });

    test('18. 年度の境目：開始日と終了日は入る・前の日と次の付与日は入らない', () {
      final column = buildVacationUsageColumn(
        fiscalYear: current,
        usages: [
          usage(DateTime(2026, 9, 30)),
          usage(DateTime(2026, 10, 1)),
          usage(DateTime(2027, 9, 30)),
          usage(DateTime(2027, 10, 1)),
        ],
        draft: const VacationDraft(),
        today: today,
      );
      expect(texts(column.taken), ['10/1 有休']);
      expect(texts(column.planned), ['9/30 有休']);
      expect(column.total, 2.0);
    });

    test('19. Z つき・時刻つきの行も同じ日として分ける（toLocal しない）', () {
      final column = buildVacationUsageColumn(
        fiscalYear: current,
        usages: [
          VacationUsage.fromMap({
            'id': 'z1',
            'user_id': 'test_user',
            'usage_date': '2026-12-01T00:00:00.000Z',
            'days_used': 1.0,
            'created_at': '2026-12-01T00:00:00.000',
            'updated_at': '2026-12-01T00:00:00.000',
          }),
          usage(DateTime(2026, 12, 2, 23, 59)),
        ],
        draft: const VacationDraft(),
        today: today,
      );
      expect(texts(column.taken), ['12/1 有休']);
      expect(texts(column.planned), ['12/2 有休']);
      expect(column.planned.single.date, DateTime(2026, 12, 2));
    });

    test('20. 計は確定済みだけ（0.5 日単位・取得済みと予定の両方）。未確定は入れない', () {
      final column = buildVacationUsageColumn(
        fiscalYear: current,
        usages: [
          usage(DateTime(2026, 10, 3), 0.5),
          usage(DateTime(2026, 11, 10), 0.5),
          usage(DateTime(2027, 2, 1)),
        ],
        draft: draftOf({DateTime(2026, 12, 24): (days: 1.0, baseDays: null)}),
        today: today,
      );
      expect(column.total, 2.0);
      expect(column.totalText, '計 2.0 日');
    });

    test('21. 未確定：追加・変更は日数、削除は「取消」（日付順。過去の日も未確定に入る）', () {
      final column = buildVacationUsageColumn(
        fiscalYear: current,
        usages: [usage(DateTime(2026, 12, 28)), usage(DateTime(2027, 1, 7))],
        draft: draftOf({
          DateTime(2026, 12, 28): (days: null, baseDays: 1.0),  // 削除
          DateTime(2026, 12, 24): (days: 0.5, baseDays: null),  // 追加
          DateTime(2027, 1, 7): (days: 0.5, baseDays: 1.0),  // 変更
          DateTime(2026, 11, 20): (days: 1.0, baseDays: null),  // 過去の日の追加
        }),
        today: today,
      );
      expect(texts(column.pending), ['11/20 有休', '12/24 半休', '12/28 取消', '1/7 半休']);
      expect(column.pending.every((r) => r.kind == VacationUsageRowKind.pending), isTrue);
      expect(column.pending[2].days, isNull);
      // DB の行はそのまま予定に残る（D1）
      expect(texts(column.planned), ['12/28 有休', '1/7 有休']);
      expect(column.total, 2.0);
    });

    test('22. 年度の外の未確定は入れない', () {
      final column = buildVacationUsageColumn(
        fiscalYear: current,
        usages: const [],
        draft: draftOf({
          DateTime(2026, 9, 30): (days: 1.0, baseDays: null),
          DateTime(2027, 10, 1): (days: 0.5, baseDays: null),
        }),
        today: today,
      );
      expect(column.pending, isEmpty);
      expect(column.hasAnyRows, isFalse);
    });

    test('23. 前年度の列：今日が今年度なので全部取得済み', () {
      final prev = previousFiscalYear(current, first)!;
      final column = buildVacationUsageColumn(
        fiscalYear: prev,
        usages: [
          usage(DateTime(2026, 10, 3)),  // 今年度（入らない）
          usage(DateTime(2026, 9, 30), 0.5),
          usage(DateTime(2025, 10, 1)),
        ],
        draft: const VacationDraft(),
        today: today,
      );
      expect(texts(column.taken), ['10/1 有休', '9/30 半休']);
      expect(column.planned, isEmpty);
      expect(column.total, 1.5);
      expect(column.startText, '25/10/1〜');
    });

    test('24. 同じ日が 2 行あっても並びが決まる（日数の少ない順）', () {
      final column = buildVacationUsageColumn(
        fiscalYear: current,
        usages: [usage(DateTime(2026, 11, 1)), usage(DateTime(2026, 11, 1), 0.5)],
        draft: const VacationDraft(),
        today: today,
      );
      expect(texts(column.taken), ['11/1 半休', '11/1 有休']);
      expect(column.total, 1.5);
    });

    test('25. 記録がない → 行なし・計 0.0 日', () {
      final column = buildVacationUsageColumn(
        fiscalYear: current,
        usages: const [],
        draft: const VacationDraft(),
        today: today,
      );
      expect(column.hasRecords, isFalse);
      expect(column.hasAnyRows, isFalse);
      expect(column.totalText, '計 0.0 日');
    });
  });

  group('showPreviousColumn', () {
    final prev = previousFiscalYear(current, first)!;

    test('26. 前年度の期間がない → 出さない', () {
      expect(showPreviousColumn(null), isFalse);
    });

    test('27. 前年度が 0 件 → 出さない（今年度だけを幅いっぱい）', () {
      final column = buildVacationUsageColumn(
        fiscalYear: prev,
        usages: const [],
        draft: const VacationDraft(),
        today: today,
      );
      expect(showPreviousColumn(column), isFalse);
    });

    test('28. 前年度に 1 件でもあれば出す', () {
      final column = buildVacationUsageColumn(
        fiscalYear: prev,
        usages: [usage(DateTime(2026, 3, 1), 0.5)],
        draft: const VacationDraft(),
        today: today,
      );
      expect(showPreviousColumn(column), isTrue);
    });

    test('29. 前年度に未確定だけがあっても出す（未確定が見えなくならないように）', () {
      final column = buildVacationUsageColumn(
        fiscalYear: prev,
        usages: const [],
        draft: draftOf({DateTime(2026, 9, 1): (days: 1.0, baseDays: null)}),
        today: today,
      );
      expect(column.hasRecords, isFalse);
      expect(showPreviousColumn(column), isTrue);
    });
  });

  group('useTwoColumns', () {
    test('30. 1 列の幅（(幅 − すき間) ÷ 2）がいちばん長いもの以上なら 2 列', () {
      expect(useTwoColumns(availableWidth: 328, widestContentWidth: 150, gap: 16), isTrue);
    });

    test('31. ちょうど同じ幅なら 2 列・少しでも足りなければ上下', () {
      expect(useTwoColumns(availableWidth: 316, widestContentWidth: 150, gap: 16), isTrue);
      expect(useTwoColumns(availableWidth: 315.9, widestContentWidth: 150, gap: 16), isFalse);
    });

    test('32. 文字 2.0 倍（幅が倍）なら 360dp では上下', () {
      expect(useTwoColumns(availableWidth: 328, widestContentWidth: 150 * 2.0, gap: 16), isFalse);
    });
  });
}
