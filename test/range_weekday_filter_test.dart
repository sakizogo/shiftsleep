// N219：範囲指定の曜日の絞り込み
// - datesInRangeOnWeekdays：開始日〜終了日のうち、選んだ曜日の日だけ（月またぎ・うるう年・開始＝終了・逆順・空）
// - RangeWeekdaySelector：チップの切り替え・［毎日］［平日］［土日］・空のときの説明・大きい文字でもはみ出さない
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/screens/shift_management_screen.dart';
import 'package:shiftsleep/services/range_weekday_filter.dart';

/// 幅 360dp の端末のシフト管理の中の幅（360 − 16×2）と、狭い端末（幅 320dp）の中の幅
const List<double> _widths = [328, 288];

void main() {
  group('datesInRangeOnWeekdays', () {
    test('毎日なら、期間の日をすべて古い順に返す（今までの範囲適用と同じ）', () {
      final dates = datesInRangeOnWeekdays(DateTime(2026, 12, 1), DateTime(2026, 12, 5), everyWeekday);
      expect(dates, [
        DateTime(2026, 12, 1),
        DateTime(2026, 12, 2),
        DateTime(2026, 12, 3),
        DateTime(2026, 12, 4),
        DateTime(2026, 12, 5),
      ]);
    });

    test('土日だけ：2026 年 12 月は 8 日（5・6・12・13・19・20・26・27 日）', () {
      final dates = datesInRangeOnWeekdays(DateTime(2026, 12, 1), DateTime(2026, 12, 31), weekendDays);
      expect(dates.map((d) => d.day), [5, 6, 12, 13, 19, 20, 26, 27]);
      expect(dates.every((d) => d.weekday == DateTime.saturday || d.weekday == DateTime.sunday), isTrue);
    });

    test('平日だけ：2026 年 12 月は 23 日', () {
      final dates = datesInRangeOnWeekdays(DateTime(2026, 12, 1), DateTime(2026, 12, 31), weekdaysMonToFri);
      expect(dates.length, 23);
      expect(dates.any((d) => d.weekday >= DateTime.saturday), isFalse);
    });

    test('月またぎ・年またぎ：2026/12/28〜2027/1/3 の月曜と金曜', () {
      final dates = datesInRangeOnWeekdays(
        DateTime(2026, 12, 28),
        DateTime(2027, 1, 3),
        {DateTime.monday, DateTime.friday},
      );
      expect(dates, [DateTime(2026, 12, 28), DateTime(2027, 1, 1)]);
    });

    test('うるう年：2028/2/28〜3/1 は 2/29（火）を含む 3 日', () {
      final dates = datesInRangeOnWeekdays(DateTime(2028, 2, 28), DateTime(2028, 3, 1), everyWeekday);
      expect(dates, [DateTime(2028, 2, 28), DateTime(2028, 2, 29), DateTime(2028, 3, 1)]);
      expect(DateTime(2028, 2, 29).weekday, DateTime.tuesday);
    });

    test('うるう年でない年：2027/2/28〜3/1 は 2 日', () {
      final dates = datesInRangeOnWeekdays(DateTime(2027, 2, 28), DateTime(2027, 3, 1), everyWeekday);
      expect(dates, [DateTime(2027, 2, 28), DateTime(2027, 3, 1)]);
    });

    test('開始＝終了：曜日が合えばその 1 日、合わなければ空', () {
      final saturday = DateTime(2026, 12, 5);
      expect(datesInRangeOnWeekdays(saturday, saturday, weekendDays), [saturday]);
      expect(datesInRangeOnWeekdays(saturday, saturday, weekdaysMonToFri), isEmpty);
    });

    test('逆順（開始が終了より後）は空', () {
      expect(datesInRangeOnWeekdays(DateTime(2026, 12, 10), DateTime(2026, 12, 1), everyWeekday), isEmpty);
    });

    test('曜日が空なら空', () {
      expect(datesInRangeOnWeekdays(DateTime(2026, 12, 1), DateTime(2026, 12, 31), {}), isEmpty);
    });

    test('時刻は捨てて日付だけにする（終了日の時刻が開始より早くても終了日を含む）', () {
      final dates = datesInRangeOnWeekdays(
        DateTime(2026, 12, 1, 23, 59),
        DateTime(2026, 12, 2, 0, 1),
        everyWeekday,
      );
      expect(dates, [DateTime(2026, 12, 1), DateTime(2026, 12, 2)]);
    });

    test('曜日の文字と読み上げ', () {
      expect(weekdayShortLabels, ['月', '火', '水', '木', '金', '土', '日']);
      expect(weekdayFullLabel(DateTime.monday), '月曜日');
      expect(weekdayFullLabel(DateTime.sunday), '日曜日');
    });
  });

  group('RangeWeekdaySelector', () {
    Future<void> pumpSelector(
      WidgetTester tester, {
      double scale = 1.0,
      double width = 328,
      Set<int> initial = everyWeekday,
      void Function(Set<int>)? onChanged,
    }) async {
      var selected = initial;
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(scale)),
            // 画面と同じく、縦にスクロールする中に置く（シフト管理は SingleChildScrollView）
            child: Scaffold(
              body: SingleChildScrollView(
                child: SizedBox(
                  width: width,
                  child: StatefulBuilder(
                    builder: (context, setState) => RangeWeekdaySelector(
                      selected: selected,
                      onChanged: (next) {
                        setState(() => selected = next);
                        onChanged?.call(next);
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    testWidgets('曜日のチップを押すと外れ、もう一度押すと戻る', (tester) async {
      Set<int>? last;
      await pumpSelector(tester, onChanged: (s) => last = s);
      await tester.tap(find.text('水'));
      await tester.pump();
      expect(last, everyWeekday.difference({DateTime.wednesday}));
      await tester.tap(find.text('水'));
      await tester.pump();
      expect(last, everyWeekday);
    });

    testWidgets('［平日］［土日］［毎日］でまとめて選べる', (tester) async {
      Set<int>? last;
      await pumpSelector(tester, onChanged: (s) => last = s);
      await tester.tap(find.text('土日'));
      await tester.pump();
      expect(last, weekendDays);
      await tester.tap(find.text('平日'));
      await tester.pump();
      expect(last, weekdaysMonToFri);
      await tester.tap(find.text('毎日'));
      await tester.pump();
      expect(last, everyWeekday);
    });

    testWidgets('1 つも選んでいないときだけ説明を出す', (tester) async {
      await pumpSelector(tester, initial: {DateTime.monday});
      expect(find.text('⚠️ $noWeekdaySelectedHint'), findsNothing);
      await tester.tap(find.text('月'));
      await tester.pump();
      expect(find.text('⚠️ $noWeekdaySelectedHint'), findsOneWidget);
    });

    testWidgets('読み上げは「土曜日」などで、選んだかどうかも伝える', (tester) async {
      final handle = tester.ensureSemantics();
      await pumpSelector(tester, initial: weekendDays);
      expect(find.bySemanticsLabel('土曜日'), findsOneWidget);
      expect(tester.getSemantics(find.bySemanticsLabel('土曜日')),
          isSemantics(label: '土曜日', isButton: true, isSelected: true, hasTapAction: true));
      expect(tester.getSemantics(find.bySemanticsLabel('月曜日')),
          isSemantics(label: '月曜日', isButton: true, isSelected: false, hasTapAction: true));
      expect(tester.getSemantics(find.bySemanticsLabel('土日を選ぶ')),
          isSemantics(isButton: true, isSelected: true));
      expect(tester.getSemantics(find.bySemanticsLabel('平日を選ぶ')),
          isSemantics(isButton: true, isSelected: false));
      handle.dispose();
    });

    for (final width in _widths) {
      for (final scale in [1.0, 1.3, 2.0]) {
        testWidgets('幅 $width・倍率 $scale：はみ出さず、すべてのチップが幅の中にある', (tester) async {
          await pumpSelector(tester, scale: scale, width: width, initial: {});
          expect(tester.takeException(), isNull);
          for (final label in [...weekdayShortLabels, '毎日', '平日', '土日']) {
            final rect = tester.getRect(find.text(label));
            expect(rect.right, lessThanOrEqualTo(width + 0.01), reason: '「$label」がはみ出している');
          }
          // 説明の文も幅の中で折り返す
          expect(tester.getRect(find.text('⚠️ $noWeekdaySelectedHint')).right, lessThanOrEqualTo(width + 0.01));
          // チップは文字に合わせた幅で、押せる大きさは 40 以上
          final chip = tester.getSize(find.bySemanticsLabel('月曜日'));
          expect(chip.width, lessThan(width / 2), reason: 'チップが横いっぱいに広がっている');
          expect(chip.width, greaterThanOrEqualTo(40));
          expect(chip.height, greaterThanOrEqualTo(40));
        });
      }
    }

    testWidgets('幅 328・倍率 1.0：7 つの曜日が 1 行に並ぶ', (tester) async {
      await pumpSelector(tester);
      final top = tester.getRect(find.text('月')).top;
      for (final label in weekdayShortLabels) {
        expect(tester.getRect(find.text(label)).top, top, reason: '「$label」が折り返している');
      }
    });

    testWidgets('幅 328・倍率 1.0：［毎日］［平日］［土日］も 1 行に並ぶ', (tester) async {
      await pumpSelector(tester);
      final top = tester.getRect(find.text('毎日')).top;
      expect(tester.getRect(find.text('平日')).top, top);
      expect(tester.getRect(find.text('土日')).top, top);
    });
  });
}
