import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/constants/colors.dart';
import 'package:shiftsleep/models/vacation_model.dart';
import 'package:shiftsleep/repositories/vacation_repository.dart';
import 'package:shiftsleep/services/shift_draft.dart';
import 'package:shiftsleep/services/vacation_usage_list.dart';
import 'package:shiftsleep/widgets/vacation_usage_list_sheet.dart';

// N232 2/3：有休の取得日の一覧のボトムシートのテスト。today は固定し、画面は幅 360dp（devicePixelRatio 1）にする

final _current = FiscalYear(start: DateTime(2026, 10, 1), end: DateTime(2027, 9, 30));
final _previous = FiscalYear(start: DateTime(2025, 10, 1), end: DateTime(2026, 9, 30));
final _today = DateTime(2026, 12, 2);

VacationUsage usage(DateTime date, [double days = 1.0]) {
  return VacationUsage.create(userId: 'test_user', usageDate: date, daysUsed: days);
}

VacationUsageColumn columnOf(
  FiscalYear fiscalYear,
  List<VacationUsage> usages, [
  Map<DateTime, ({double? days, double? baseDays})> draft = const {},
]) {
  return buildVacationUsageColumn(
    fiscalYear: fiscalYear,
    usages: usages,
    draft: VacationDraft({
      for (final e in draft.entries) e.key: VacationDraftEntry(days: e.value.days, baseDays: e.value.baseDays),
    }),
    today: _today,
  );
}

/// 今年度：取得済み 2・予定 2・未確定 2（追加と削除）
VacationUsageColumn fullCurrent() => columnOf(
      _current,
      [
        usage(DateTime(2026, 10, 3), 0.5),
        usage(DateTime(2026, 11, 10)),
        usage(DateTime(2026, 12, 28)),
        usage(DateTime(2027, 1, 5), 0.5),
      ],
      {
        DateTime(2026, 12, 24): (days: 0.5, baseDays: null),
        DateTime(2026, 12, 28): (days: null, baseDays: 1.0),
      },
    );

/// 前年度：取得済み 2
VacationUsageColumn fullPrevious() => columnOf(_previous, [
      usage(DateTime(2025, 12, 1)),
      usage(DateTime(2026, 3, 12), 0.5),
    ]);

Finder currentColumn() => find.byKey(const ValueKey('vacationUsageColumn-current'));
Finder previousColumn() => find.byKey(const ValueKey('vacationUsageColumn-previous'));
Finder inCurrent(Finder f) => find.descendant(of: currentColumn(), matching: f);
Finder inPrevious(Finder f) => find.descendant(of: previousColumn(), matching: f);

/// 幅 360dp・文字の大きさ scale で、シートの中身をそのまま出す
Future<void> pumpSheet(
  WidgetTester tester, {
  required VacationUsageColumn? previous,
  required VacationUsageColumn current,
  double scale = 1.0,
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
      body: Align(
        alignment: Alignment.bottomCenter,
        child: VacationUsageListSheet(previous: previous, current: current),
      ),
    ),
  ));
}

/// 幅 360dp・文字の大きさ scale で、ボタンから showVacationUsageListSheet を開く
Future<void> openSheet(
  WidgetTester tester, {
  required VacationUsageColumn? previous,
  required VacationUsageColumn current,
  double scale = 1.0,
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
      body: Builder(
        builder: (context) => Center(
          child: ElevatedButton(
            onPressed: () => showVacationUsageListSheet(context, previous, current),
            child: const Text('開く'),
          ),
        ),
      ),
    ),
  ));
  await tester.tap(find.text('開く'));
  await tester.pumpAndSettle();
}

/// 2 列（左右）に並んでいるか
bool isSideBySide(WidgetTester tester) {
  final prev = tester.getRect(previousColumn());
  final cur = tester.getRect(currentColumn());
  return prev.top == cur.top && prev.right < cur.left;
}

double contrastOnWhite(Color color) {
  final l = color.computeLuminance();
  return (1.0 + 0.05) / (l + 0.05);
}

void main() {
  group('2 列 ⇔ 上下', () {
    for (final scale in [1.0, 1.3]) {
      testWidgets('1. 幅 360dp・$scale 倍 → 2 列（左が前年度・右が今年度・同じ幅）・はみ出しなし', (tester) async {
        await openSheet(tester, previous: fullPrevious(), current: fullCurrent(), scale: scale);
        expect(tester.takeException(), isNull);
        expect(isSideBySide(tester), isTrue);
        final prev = tester.getRect(previousColumn());
        final cur = tester.getRect(currentColumn());
        expect(prev.width, moreOrLessEquals(cur.width));
        expect(cur.left - prev.right, moreOrLessEquals(vacationUsageColumnGap));
      });
    }

    testWidgets('2. 幅 360dp・2.0 倍 → 上下（今年度が上）・はみ出しなし', (tester) async {
      await openSheet(tester, previous: fullPrevious(), current: fullCurrent(), scale: 2.0);
      expect(tester.takeException(), isNull);
      expect(isSideBySide(tester), isFalse);
      final prev = tester.getRect(previousColumn());
      final cur = tester.getRect(currentColumn());
      expect(cur.bottom, lessThan(prev.top));
      expect(cur.width, moreOrLessEquals(prev.width));
    });

    testWidgets('3. 2.0 倍でも行の全部の文字が出ている（上下にしたので省かない）', (tester) async {
      await openSheet(tester, previous: fullPrevious(), current: fullCurrent(), scale: 2.0);
      expect(inCurrent(find.text('12/24')), findsOneWidget);
      expect(inCurrent(find.text('取消')), findsOneWidget);
      expect(inCurrent(find.text('計 3.0 日')), findsOneWidget);
    });

    testWidgets('4. 見出し：シートの「有休の取得日」と、列の「前年度」「今年度」とその下の開始日', (tester) async {
      await pumpSheet(tester, previous: fullPrevious(), current: fullCurrent());
      expect(find.text(vacationUsageListTitle), findsOneWidget);
      expect(inPrevious(find.text('前年度')), findsOneWidget);
      expect(inPrevious(find.text('25/10/1〜')), findsOneWidget);
      expect(inCurrent(find.text('今年度')), findsOneWidget);
      expect(inCurrent(find.text('26/10/1〜')), findsOneWidget);
      final title = tester.getRect(inCurrent(find.text('今年度')));
      final start = tester.getRect(inCurrent(find.text('26/10/1〜')));
      expect(start.top, greaterThanOrEqualTo(title.bottom));
    });
  });

  group('前年度なし', () {
    testWidgets('5. 前年度が null → 今年度だけを幅いっぱい', (tester) async {
      await pumpSheet(tester, previous: null, current: fullCurrent());
      expect(previousColumn(), findsNothing);
      expect(find.text('前年度'), findsNothing);
      // 幅 360 − 左右の余白 16×2
      expect(tester.getRect(currentColumn()).width, moreOrLessEquals(328));
    });

    testWidgets('6. 前年度が 0 件 → 今年度だけ', (tester) async {
      await pumpSheet(tester, previous: columnOf(_previous, const []), current: fullCurrent());
      expect(previousColumn(), findsNothing);
      expect(tester.getRect(currentColumn()).width, moreOrLessEquals(328));
    });

    testWidgets('7. 前年度に未確定だけがある → 2 列', (tester) async {
      await pumpSheet(
        tester,
        previous: columnOf(_previous, const [], {DateTime(2026, 9, 1): (days: 1.0, baseDays: null)}),
        current: fullCurrent(),
      );
      expect(previousColumn(), findsOneWidget);
      expect(inPrevious(find.text(vacationUsagePendingDivider)), findsOneWidget);
    });
  });

  group('区切り', () {
    testWidgets('8. 上から 取得済み → 予定の区切りと予定 → 未確定の区切りと未確定', (tester) async {
      await pumpSheet(tester, previous: null, current: fullCurrent());
      double top(String text) => tester.getRect(inCurrent(find.text(text))).top;
      expect(top('10/3'), lessThan(top('11/10')));
      expect(top('11/10'), lessThan(top(vacationUsagePlannedDivider)));
      // 12/28 は予定（DB の有休）と未確定（取消）の 2 行
      final rows28 = find.descendant(of: currentColumn(), matching: find.text('12/28'));
      expect(rows28, findsNWidgets(2));
      expect(top(vacationUsagePlannedDivider), lessThan(tester.getRect(rows28.at(0)).top));
      expect(top('1/5'), lessThan(top(vacationUsagePendingDivider)));
      expect(top(vacationUsagePendingDivider), lessThan(top('12/24')));
      expect(tester.getRect(rows28.at(1)).top, greaterThan(top(vacationUsagePendingDivider)));
    });

    testWidgets('9. 予定も未確定もない → 区切りを出さない', (tester) async {
      await pumpSheet(
        tester,
        previous: null,
        current: columnOf(_current, [usage(DateTime(2026, 10, 3))]),
      );
      expect(find.text(vacationUsagePlannedDivider), findsNothing);
      expect(find.text(vacationUsagePendingDivider), findsNothing);
    });

    testWidgets('10. 予定だけ → 予定の区切りだけ・未確定だけ → 未確定の区切りだけ', (tester) async {
      await pumpSheet(
        tester,
        previous: columnOf(_previous, const [], {DateTime(2026, 9, 1): (days: 1.0, baseDays: null)}),
        current: columnOf(_current, [usage(DateTime(2027, 2, 1))]),
      );
      expect(inCurrent(find.text(vacationUsagePlannedDivider)), findsOneWidget);
      expect(inCurrent(find.text(vacationUsagePendingDivider)), findsNothing);
      expect(inPrevious(find.text(vacationUsagePlannedDivider)), findsNothing);
      expect(inPrevious(find.text(vacationUsagePendingDivider)), findsOneWidget);
    });

    testWidgets('11. 区切りの読み上げは言葉だけ（「──」は読まない）', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpSheet(tester, previous: null, current: fullCurrent());
      expect(find.bySemanticsLabel('予定'), findsOneWidget);
      expect(find.bySemanticsLabel('未確定'), findsOneWidget);
      handle.dispose();
    });
  });

  group('色', () {
    test('12. 色の定数：予定の線 E69F00・予定の文字 B35900・未確定は灰色', () {
      expect(AppColors.vacationPlannedLine, const Color(0xFFE69F00));
      expect(AppColors.vacationPlannedText, const Color(0xFFB35900));
      final line = AppColors.vacationPendingLine;
      final text = AppColors.vacationPendingText;
      // 灰色：R・G・B が同じ
      expect(line.r == line.g && line.g == line.b, isTrue);
      expect(text.r == text.g && text.g == text.b, isTrue);
    });

    test('13. 予定・未確定の文字は白い背景で 4.5:1 以上', () {
      expect(contrastOnWhite(AppColors.vacationPlannedText), greaterThanOrEqualTo(4.5));
      expect(contrastOnWhite(AppColors.vacationPendingText), greaterThanOrEqualTo(4.5));
    });

    testWidgets('13b. シートの背景は白（Material 3 の既定の色つきの背景にしない）', (tester) async {
      await openSheet(tester, previous: null, current: fullCurrent());
      expect(vacationUsageListSheetBackground, Colors.white);
      expect(tester.widget<BottomSheet>(find.byType(BottomSheet)).backgroundColor, Colors.white);
    });

    testWidgets('14. 行の文字の色：取得済みはふつう・予定はオレンジ・未確定は灰色（日付と右の文字の両方）', (tester) async {
      await pumpSheet(tester, previous: null, current: fullCurrent());
      Color? colorOf(Finder f) => tester.widget<Text>(f).style?.color;
      expect(colorOf(inCurrent(find.text('10/3'))), AppColors.textPrimary);
      expect(colorOf(inCurrent(find.text('1/5'))), AppColors.vacationPlannedText);
      expect(colorOf(inCurrent(find.text('12/24'))), AppColors.vacationPendingText);
      expect(colorOf(inCurrent(find.text('取消'))), AppColors.vacationPendingText);
    });

    testWidgets('15. 区切り：「──」は線の色・言葉は文字の色', (tester) async {
      await pumpSheet(tester, previous: null, current: fullCurrent());
      TextSpan spanOf(String text) =>
          tester.widget<Text>(inCurrent(find.text(text))).textSpan! as TextSpan;
      final planned = spanOf(vacationUsagePlannedDivider);
      expect(planned.style?.color, AppColors.vacationPlannedText);
      final plannedParts = planned.children!.cast<TextSpan>();
      expect(plannedParts.first.style?.color, AppColors.vacationPlannedLine);
      expect(plannedParts[1].text, '予定');
      expect(plannedParts[1].style?.color, isNull);  // 親の文字の色のまま
      expect(plannedParts.last.style?.color, AppColors.vacationPlannedLine);
      final pending = spanOf(vacationUsagePendingDivider);
      expect(pending.style?.color, AppColors.vacationPendingText);
      expect(pending.children!.cast<TextSpan>().first.style?.color, AppColors.vacationPendingLine);
    });
  });

  group('そろえ方', () {
    for (final scale in [1.0, 2.0]) {
      testWidgets('16. $scale 倍：日付の左がそろい、「有休・半休・取消」と計の右端がそろう', (tester) async {
        await pumpSheet(tester, previous: fullPrevious(), current: fullCurrent(), scale: scale);
        for (final column in [currentColumn(), previousColumn()]) {
          final right = tester.getRect(column).right;
          final labels = find.descendant(
            of: column,
            matching: find.byWidgetPredicate(
              (w) => w is Text && ['有休', '半休', '取消'].contains(w.data),
            ),
          );
          expect(labels, findsWidgets);
          for (int i = 0; i < labels.evaluate().length; i++) {
            expect(tester.getRect(labels.at(i)).right, moreOrLessEquals(right));
            expect(tester.widget<Text>(labels.at(i)).textAlign, TextAlign.right);
          }
          final total = find.descendant(of: column, matching: find.textContaining('計 '));
          expect(tester.getRect(total).right, moreOrLessEquals(right));
        }
        final dateLefts = [
          for (final text in ['10/3', '11/10', '1/5', '12/24'])
            tester.getRect(inCurrent(find.text(text))).left,
        ];
        expect(dateLefts.toSet().length, 1);
        // 日付の欄は決まった幅（短い日付も長い日付も同じ）
        expect(
          tester.getRect(inCurrent(find.text('1/5'))).width,
          moreOrLessEquals(tester.getRect(inCurrent(find.text('11/10'))).width),
        );
      });
    }

    testWidgets('17. 日付と計の数字の幅をそろえる（tabular figures）', (tester) async {
      await pumpSheet(tester, previous: null, current: fullCurrent());
      bool tabular(Finder f) =>
          tester.widget<Text>(f).style?.fontFeatures?.contains(const FontFeature.tabularFigures()) ?? false;
      expect(tabular(inCurrent(find.text('10/3'))), isTrue);
      expect(tabular(inCurrent(find.text('計 3.0 日'))), isTrue);
    });

    testWidgets('18. 計は確定済みだけ（未確定は入れない）', (tester) async {
      await pumpSheet(tester, previous: fullPrevious(), current: fullCurrent());
      expect(inCurrent(find.text('計 3.0 日')), findsOneWidget);
      expect(inPrevious(find.text('計 1.5 日')), findsOneWidget);
    });
  });

  group('何もないとき', () {
    testWidgets('19. 前年度も今年度も何もない → 今年度の見出しと「まだ記録はありません」と計 0.0 日', (tester) async {
      await pumpSheet(tester, previous: columnOf(_previous, const []), current: columnOf(_current, const []));
      expect(tester.takeException(), isNull);
      expect(previousColumn(), findsNothing);
      expect(inCurrent(find.text('今年度')), findsOneWidget);
      expect(inCurrent(find.text(vacationUsageListEmptyText)), findsOneWidget);
      expect(inCurrent(find.text('計 0.0 日')), findsOneWidget);
    });

    testWidgets('20. 前年度だけある → 2 列で、今年度に「まだ記録はありません」', (tester) async {
      await pumpSheet(tester, previous: fullPrevious(), current: columnOf(_current, const []));
      expect(tester.takeException(), isNull);
      expect(isSideBySide(tester), isTrue);
      expect(inCurrent(find.text(vacationUsageListEmptyText)), findsOneWidget);
      expect(inPrevious(find.text(vacationUsageListEmptyText)), findsNothing);
    });

    testWidgets('21. 行があるときは「まだ記録はありません」を出さない', (tester) async {
      await pumpSheet(tester, previous: null, current: fullCurrent());
      expect(find.text(vacationUsageListEmptyText), findsNothing);
    });
  });

  group('スクロール', () {
    testWidgets('22. 行が多いとき：シートは画面の 8 割まで・スクロールで最後の計まで見られる', (tester) async {
      final many = columnOf(_current, [
        for (int i = 0; i < 80; i++) usage(DateTime(2026, 10, 1).add(Duration(days: i * 4))),
      ]);
      await openSheet(tester, previous: null, current: many, scale: 2.0);
      expect(tester.takeException(), isNull);
      final sheet = find.byType(VacationUsageListSheet);
      expect(tester.getRect(sheet).height, lessThanOrEqualTo(800 * 0.8));
      final total = find.text('計 80.0 日');
      expect(tester.getRect(total).top, greaterThan(800));  // はじめは見えていない
      await tester.dragUntilVisible(total, find.byType(SingleChildScrollView), const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(tester.getRect(total).bottom, lessThanOrEqualTo(800));
      // 見出しはスクロールしても残る
      expect(tester.getRect(find.text(vacationUsageListTitle)).top, greaterThanOrEqualTo(800 * 0.2 - 1));
    });

    testWidgets('23. 行が少ないとき：シートは中身の高さだけ', (tester) async {
      await openSheet(tester, previous: null, current: columnOf(_current, [usage(DateTime(2026, 10, 3))]));
      expect(tester.getRect(find.byType(VacationUsageListSheet)).height, lessThan(800 * 0.5));
    });
  });
}
