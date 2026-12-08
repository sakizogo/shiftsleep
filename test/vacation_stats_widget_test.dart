import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/constants/colors.dart';  // N255：控えめな 1 行の色
import 'package:shiftsleep/models/vacation_model.dart';
import 'package:shiftsleep/repositories/vacation_repository.dart';
import 'package:shiftsleep/services/shift_draft.dart';
import 'package:shiftsleep/services/vacation_allocation.dart';
import 'package:shiftsleep/services/vacation_load_state.dart';
import 'package:shiftsleep/services/vacation_usage_list.dart';
import 'package:shiftsleep/widgets/vacation_stats_widget.dart';
import 'package:shiftsleep/widgets/vacation_usage_list_sheet.dart';

// N232 3/3：有給の統計カードから有休の取得日の一覧を開くテスト
// DB は使わず、VacationRepository を差し替える。today は 2026/12/2 に固定する

final _first = DateTime(2020, 10, 1);
final _current = FiscalYear(start: DateTime(2026, 10, 1), end: DateTime(2027, 9, 30));
final _today = DateTime(2026, 12, 2, 9, 0);

VacationUsage usage(DateTime date, [double days = 1.0]) {
  return VacationUsage.create(userId: 'test_user', usageDate: date, daysUsed: days);
}

/// 統計カードが呼ぶメソッドだけを持つ差し替え
class FakeVacationRepository implements VacationRepository {
  FiscalYear fiscalYear;
  DateTime? firstAccrualDate;
  List<VacationUsage> usages;
  bool fail = false;
  Completer<void>? hold;  // 完了するまで読み込み中のまま
  Map<String, dynamic>? nextExpiring;  // N254：getNextExpiringAccrual が返す値（既定は消滅予定なし）

  int rangeCalls = 0;
  ({DateTime start, DateTime end})? lastRange;

  FakeVacationRepository({required this.fiscalYear, this.firstAccrualDate, this.usages = const []});

  @override
  Future<FiscalYear> getCurrentFiscalYear(String userId) async {
    final h = hold;
    if (h != null) await h.future;
    if (fail) throw Exception('read failed');
    return fiscalYear;
  }

  @override
  Future<DateTime?> getFirstAccrualDate(String userId) async => firstAccrualDate;

  @override
  Future<List<VacationUsage>> getVacationUsageInRange(String userId, DateTime startDate, DateTime endDate) async {
    rangeCalls++;
    lastRange = (start: startDate, end: endDate);
    final range = FiscalYear(start: startDate, end: endDate);
    return usages.where((u) => range.contains(u.usageDate)).toList();
  }

  @override
  Future<VacationBalance> getVacationBalance(String userId) async =>
      const VacationBalance(accruals: [], unallocatedDays: 0);

  @override
  Future<Map<String, dynamic>?> getNextExpiringAccrual(String userId) async => nextExpiring;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// 前年度 2 件（1.5 日）・今年度 4 件（3.0 日。うち 2 件は今日以降）・次の年度 1 件
List<VacationUsage> sampleUsages() => [
      usage(DateTime(2025, 12, 1)),
      usage(DateTime(2026, 3, 12), 0.5),
      usage(DateTime(2026, 10, 3), 0.5),
      usage(DateTime(2026, 11, 10)),
      usage(DateTime(2026, 12, 28)),
      usage(DateTime(2027, 1, 5), 0.5),
      usage(DateTime(2027, 10, 1)),  // 次の年度（どこにも入らない）
    ];

Future<void> pumpCard(
  WidgetTester tester,
  FakeVacationRepository repository, {
  VacationDraft draft = const VacationDraft(),
  double scale = 1.0,
  Key? key,
  bool settle = true,
}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
      child: child!,
    ),
    home: Scaffold(
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),  // シフト管理の画面と同じ余白
        child: VacationStatsWidget(
          key: key,
          userId: 'test_user',
          vacationDraft: draft,
          repository: repository,
          clock: () => _today,
        ),
      ),
    ),
  ));
  if (settle) await tester.pumpAndSettle();
}

/// N254：getNextExpiringAccrual の Map（カードが使うキーだけ）
/// N255：年は expiryDate から読む。既定の 2027-03-02 はテストの今日 2026/12/2 からちょうど 90 日（カードが出る）
Map<String, dynamic> expiring(double days, {String expiryDate = '2027-03-02'}) {
  final date = DateTime.parse(expiryDate);
  return {'expiryDate': expiryDate, 'expiryMonth': date.month, 'expiryDay': date.day, 'daysRemaining': days};
}

/// N255：90 日より先のときの控えめな 1 行
Finder expiryNote() => find.textContaining('次の失効');

Finder linkText() => find.text(vacationUsageListLinkText);
Finder linkIcon() => find.byIcon(Icons.chevron_right);  // N236
Finder sheet() => find.byType(VacationUsageListSheet);
Finder inSheetColumn(String keyName, Finder f) => find.descendant(
      of: find.byKey(ValueKey('vacationUsageColumn-$keyName')),
      matching: f,
    );

void main() {
  group('読み込み', () {
    testWidgets('1. 前年度の開始日〜今年度の終了日を 1 回だけ読む', (tester) async {
      final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages());
      await pumpCard(tester, repo);
      expect(repo.rangeCalls, 1);
      expect(repo.lastRange!.start, DateTime(2025, 10, 1));
      expect(repo.lastRange!.end, DateTime(2027, 9, 30));
    });

    testWidgets('2. 今年度の使用日数は今までと同じ（今年度の行だけ・予定も含む）', (tester) async {
      final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages());
      await pumpCard(tester, repo);
      // 今まで：今年度だけを読んで usedDaysInFiscalYear で足した値
      final before = VacationRepository.usedDaysInFiscalYear(
        sampleUsages().where((u) => _current.contains(u.usageDate)).toList(),
        _current,
      );
      expect(before, 3.0);
      expect(find.text(vacationStatsDaysText(before)), findsOneWidget);
      expect(find.text('使用日数（10/1〜）'), findsOneWidget);
    });

    testWidgets('3. 初回の付与の年度（前年度なし）→ 今年度だけを読む', (tester) async {
      final firstYear = FiscalYear(start: DateTime(2026, 10, 1), end: DateTime(2027, 9, 30));
      final repo = FakeVacationRepository(
        fiscalYear: firstYear,
        firstAccrualDate: DateTime(2026, 10, 1),
        usages: sampleUsages(),
      );
      await pumpCard(tester, repo);
      expect(repo.lastRange!.start, DateTime(2026, 10, 1));
      expect(find.text('3.0日'), findsOneWidget);
    });
  });

  group('一覧 ›', () {
    testWidgets('4. 読み込めたら「一覧 ›」が出て、押すとシートが開く（前年度・今年度の列）', (tester) async {
      final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages());
      await pumpCard(tester, repo);
      expect(linkText(), findsOneWidget);
      expect(linkIcon(), findsOneWidget);
      await tester.tap(linkText());
      await tester.pumpAndSettle();
      expect(sheet(), findsOneWidget);
      expect(find.text(vacationUsageListTitle), findsOneWidget);
      expect(inSheetColumn('previous', find.text('25/10/1〜')), findsOneWidget);
      expect(inSheetColumn('previous', find.text('計 1.5 日')), findsOneWidget);
      expect(inSheetColumn('current', find.text('26/10/1〜')), findsOneWidget);
      expect(inSheetColumn('current', find.text('計 3.0 日')), findsOneWidget);
      // 今日（12/2）より後は予定の区切りの下
      expect(inSheetColumn('current', find.text(vacationUsagePlannedDivider)), findsOneWidget);
      // 次の年度の行は出ない
      expect(find.text('10/1'), findsNothing);
    });

    testWidgets('5. 使用日数の箱のどこを押しても開く・残日数の箱では開かない', (tester) async {
      final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages());
      await pumpCard(tester, repo);
      await tester.tap(find.text('残日数'));
      await tester.pumpAndSettle();
      expect(sheet(), findsNothing);
      await tester.tap(find.text('使用日数（10/1〜）'));
      await tester.pumpAndSettle();
      expect(sheet(), findsOneWidget);
    });

    testWidgets('6. 前年度の記録がない → シートは今年度だけ', (tester) async {
      final repo = FakeVacationRepository(
        fiscalYear: _current,
        firstAccrualDate: _first,
        usages: sampleUsages().where((u) => !u.usageDate.isBefore(DateTime(2026, 10, 1))).toList(),
      );
      await pumpCard(tester, repo);
      await tester.tap(linkText());
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('vacationUsageColumn-previous')), findsNothing);
      expect(find.byKey(const ValueKey('vacationUsageColumn-current')), findsOneWidget);
    });

    testWidgets('7. 未確定を渡すと、シートの未確定の区切りの下に出る（計には入らない）', (tester) async {
      final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages());
      final draft = VacationDraft({
        DateTime(2026, 12, 24): const VacationDraftEntry(days: 0.5, baseDays: null),
        DateTime(2026, 12, 28): const VacationDraftEntry(days: null, baseDays: 1.0),
      });
      await pumpCard(tester, repo, draft: draft);
      await tester.tap(linkText());
      await tester.pumpAndSettle();
      expect(inSheetColumn('current', find.text(vacationUsagePendingDivider)), findsOneWidget);
      final divider = tester.getRect(inSheetColumn('current', find.text(vacationUsagePendingDivider)));
      expect(tester.getRect(inSheetColumn('current', find.text('12/24'))).top, greaterThan(divider.top));
      expect(inSheetColumn('current', find.text('取消')), findsOneWidget);
      expect(inSheetColumn('current', find.text('計 3.0 日')), findsOneWidget);
    });

    testWidgets('8. 作り直されたあと（確定のあと）は読み直した中身で開く', (tester) async {
      final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages());
      await pumpCard(tester, repo, key: const ValueKey(1));
      repo.usages = [...sampleUsages(), usage(DateTime(2026, 12, 24), 0.5)];
      await pumpCard(tester, repo, key: const ValueKey(2));
      expect(repo.rangeCalls, 2);
      expect(find.text('3.5日'), findsOneWidget);
      await tester.tap(linkText());
      await tester.pumpAndSettle();
      expect(inSheetColumn('current', find.text('12/24')), findsOneWidget);
      expect(inSheetColumn('current', find.text('計 3.5 日')), findsOneWidget);
    });

    testWidgets('15. 「一覧」の文字に絵文字になる ▶（U+25B6）を使わず、矢印はアイコンで出す（N236）', (tester) async {
      expect(vacationUsageListLinkText.contains('▶'), isFalse);
      final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages());
      await pumpCard(tester, repo);
      expect(find.textContaining('▶'), findsNothing);
      // アイコンは「一覧」の右に並ぶ
      expect(tester.getRect(linkIcon()).left, greaterThanOrEqualTo(tester.getRect(linkText()).right));
      // アイコンを押しても開く
      await tester.tap(linkIcon());
      await tester.pumpAndSettle();
      expect(sheet(), findsOneWidget);
    });
  });

  group('読み込み中・失敗中', () {
    testWidgets('9. 読み込み中は「一覧 ›」が出ない', (tester) async {
      final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages())
        ..hold = Completer<void>();
      await pumpCard(tester, repo, settle: false);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(linkText(), findsNothing);
      expect(linkIcon(), findsNothing);
      repo.hold!.complete();
      await tester.pumpAndSettle();
      expect(linkText(), findsOneWidget);
      expect(linkIcon(), findsOneWidget);
    });

    testWidgets('10. 失敗中は「—」と［再読み込み］・「一覧 ›」は出ず、箱を押しても開かない', (tester) async {
      final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages())
        ..fail = true;
      await pumpCard(tester, repo);
      expect(find.text(vacationStatsLoadFailedText), findsOneWidget);
      expect(find.text('—'), findsNWidgets(2));
      expect(linkText(), findsNothing);
      expect(linkIcon(), findsNothing);
      await tester.tap(find.text('使用日数'));
      await tester.pumpAndSettle();
      expect(sheet(), findsNothing);
    });

    testWidgets('11. ［再読み込み］で読めたら「一覧 ›」が出て開ける', (tester) async {
      final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages())
        ..fail = true;
      await pumpCard(tester, repo);
      repo.fail = false;
      await tester.tap(find.text('再読み込み'));
      await tester.pumpAndSettle();
      expect(linkText(), findsOneWidget);
      await tester.tap(linkText());
      await tester.pumpAndSettle();
      expect(sheet(), findsOneWidget);
    });
  });

  group('N254：有給消滅予定のカード', () {
    testWidgets('16. 消える日数が 0.0 → カードも 1 行も出さない（90 日以内・より先とも）', (tester) async {
      for (final date in ['2027-03-02', '2027-09-30']) {
        final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages())
          ..nextExpiring = expiring(0.0, expiryDate: date);
        await pumpCard(tester, repo, key: ValueKey(date));
        expect(find.text('有給消滅予定'), findsNothing, reason: date);
        expect(find.textContaining('消滅します'), findsNothing, reason: date);
        expect(expiryNote(), findsNothing, reason: date);
      }
    });

    testWidgets('17. 6.0・90 日 → 「2027年3月2日までに有休6.0日が消滅します（あと 90 日）」・1 行なし（N255）', (tester) async {
      final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages())
        ..nextExpiring = expiring(6.0);
      await pumpCard(tester, repo);
      expect(find.text('有給消滅予定'), findsOneWidget);
      expect(find.text('2027年3月2日までに有休6.0日が消滅します（あと 90 日）'), findsOneWidget);
      expect(expiryNote(), findsNothing);
    });

    testWidgets('18. 読み込みに失敗したとき → 6.0 でもカードも 1 行も出さない（90 日以内・より先とも）', (tester) async {
      for (final date in ['2027-03-02', '2027-09-30']) {
        final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages())
          ..nextExpiring = expiring(6.0, expiryDate: date)
          ..fail = true;
        await pumpCard(tester, repo, key: ValueKey(date));
        expect(find.text(vacationStatsLoadFailedText), findsOneWidget, reason: date);
        expect(find.text('有給消滅予定'), findsNothing, reason: date);
        expect(find.textContaining('消滅します'), findsNothing, reason: date);
        expect(expiryNote(), findsNothing, reason: date);
      }
    });

    testWidgets('19. 0.5 → 「有休0.5日が消滅します」と出る（N89 とそろえる）', (tester) async {
      final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages())
        ..nextExpiring = expiring(0.5);
      await pumpCard(tester, repo);
      expect(find.text('有給消滅予定'), findsOneWidget);
      expect(find.text('2027年3月2日までに有休0.5日が消滅します（あと 90 日）'), findsOneWidget);
    });

    testWidgets('20. expiryDate のない Map → カードも 1 行も出さない（N255：年のない文言に戻さない）', (tester) async {
      final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages())
        ..nextExpiring = (expiring(6.0)..remove('expiryDate'));
      await pumpCard(tester, repo);
      expect(find.text('有給消滅予定'), findsNothing);
      expect(find.textContaining('消滅します'), findsNothing);
      expect(expiryNote(), findsNothing);
    });
  });

  group('N255：失効まで 90 日より先の控えめな 1 行', () {
    testWidgets('21. 91 日 → カードは出ず、統計カードの中に「次の失効：2027年3月3日に 6.0日（あと 91 日）」', (tester) async {
      final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages())
        ..nextExpiring = expiring(6.0, expiryDate: '2027-03-03');
      await pumpCard(tester, repo);
      expect(find.text('有給消滅予定'), findsNothing);
      expect(find.textContaining('消滅します'), findsNothing);
      const note = '次の失効：2027年3月3日に 6.0日（あと 91 日）';
      expect(find.text(note), findsOneWidget);
      // 統計カード（「今年度の有給統計」の Card）の中にある
      final statsCard = find.ancestor(of: find.text('📅 今年度の有給統計'), matching: find.byType(Card));
      expect(find.descendant(of: statsCard, matching: find.text(note)), findsOneWidget);
      // 色は textSecondary・12px（アイコンや枠は付けない）
      final style = tester.widget<Text>(find.text(note)).style!;
      expect(style.color, AppColors.textSecondary);
      expect(style.fontSize, 12);
    });

    testWidgets('22. 302 日 → 「次の失効：2027年9月30日に 6.0日（あと 302 日）」', (tester) async {
      final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages())
        ..nextExpiring = expiring(6.0, expiryDate: '2027-09-30');
      await pumpCard(tester, repo);
      expect(find.text('有給消滅予定'), findsNothing);
      expect(find.text('次の失効：2027年9月30日に 6.0日（あと 302 日）'), findsOneWidget);
    });

    testWidgets('23. 文字の倍率 2.0 で 1 行を出してもはみ出さない', (tester) async {
      final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages())
        ..nextExpiring = expiring(6.0, expiryDate: '2027-09-30');
      await pumpCard(tester, repo, scale: 2.0);
      expect(tester.takeException(), isNull);
      expect(expiryNote(), findsOneWidget);
    });
  });

  group('文字の大きさ', () {
    for (final scale in [1.0, 1.3, 2.0]) {
      testWidgets('12. 幅 360dp・$scale 倍：カードがはみ出さず、「一覧 ›」が使用日数の箱の中に出る', (tester) async {
        final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages());
        await pumpCard(tester, repo, scale: scale);
        expect(tester.takeException(), isNull);
        expect(linkText(), findsOneWidget);
        final box = tester.getRect(find.ancestor(of: linkText(), matching: find.byType(InkWell)).first);
        final link = tester.getRect(linkText());
        expect(link.right, lessThanOrEqualTo(box.right));
        expect(link.bottom, lessThanOrEqualTo(box.bottom));
        expect(link.left, greaterThanOrEqualTo(box.left));
        // N236：アイコンも箱の中
        final icon = tester.getRect(linkIcon());
        expect(icon.right, lessThanOrEqualTo(box.right));
        expect(icon.bottom, lessThanOrEqualTo(box.bottom));
      });
    }

    testWidgets('13. 2 つの箱の高さがそろう（「一覧 ›」の 1 行があっても）', (tester) async {
      final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages());
      await pumpCard(tester, repo, scale: 2.0);
      final used = tester.getRect(find.ancestor(of: linkText(), matching: find.byType(InkWell)).first);
      final remaining = tester.getRect(find.ancestor(of: find.text('残日数'), matching: find.byType(Container)).first);
      expect(remaining.height, moreOrLessEquals(used.height));
    });

    testWidgets('14. 2.0 倍で開いたシートもはみ出さない', (tester) async {
      final repo = FakeVacationRepository(fiscalYear: _current, firstAccrualDate: _first, usages: sampleUsages());
      await pumpCard(tester, repo, scale: 2.0);
      await tester.tap(linkText());
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(sheet(), findsOneWidget);
    });
  });
}
