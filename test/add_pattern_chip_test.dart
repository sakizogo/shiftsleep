// N218：パターン選択のいちばん最後の「＋」（押すとシフト体系登録を開く）
// - 読み上げは「シフト体系を追加」のボタン（記号の「＋」は読ませない）
// - 押すと onPressed が呼ばれる
// - 大きい文字（1.3・2.0 倍）でもはみ出さず、高さはパターンのチップと同じ式（文字の高さ＋上下 6＋枠 1）
// - 「＋」と詳細確認に渡す一覧（registeredPatternsOf）は、ホームと同じくユーザーが作ったパターンだけ
//   （時刻のない有休・半休を渡すと、シフト体系登録の登録済みチップの ! で落ちていた）
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/constants/shift_enums.dart';
import 'package:shiftsleep/models/shift_pattern_model.dart';
import 'package:shiftsleep/screens/shift_management_screen.dart';
import 'package:shiftsleep/screens/shift_pattern_screen.dart';

/// シフト管理の中の幅（幅 360dp の端末：360 − 16×2）
const double _screenWidth = 328;

/// シフト管理の _patterns と同じ形：コードで作る休日・有休・半休（時刻なし）＋ DB のユーザーのパターン
List<ShiftPatternModel> _screenPatterns() => [
      ShiftPatternModel(id: 'default_dayoff', patternName: '休日', patternType: ShiftType.dayOff, colorIndex: 0),
      ShiftPatternModel(id: 'default_vacation_1day', patternName: '有休', patternType: ShiftType.vacation, colorIndex: 3),
      ShiftPatternModel(id: 'default_vacation_half', patternName: '半休', patternType: ShiftType.halfVacation, colorIndex: 4),
      ShiftPatternModel(
        id: 'p_day',
        patternName: '日勤',
        patternType: ShiftType.work,
        startTime: const TimeOfDay(hour: 8, minute: 30),
        endTime: const TimeOfDay(hour: 17, minute: 0),
        colorIndex: 1,
      ),
      ShiftPatternModel(
        id: 'p_night',
        patternName: '夜勤',
        patternType: ShiftType.work,
        startTime: const TimeOfDay(hour: 1, minute: 0),
        endTime: const TimeOfDay(hour: 9, minute: 0),
        colorIndex: 2,
      ),
    ];

void main() {
  Future<void> pumpChip(
    WidgetTester tester, {
    required VoidCallback onPressed,
    double scale = 1.0,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(scale)),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(
                width: _screenWidth,
                // 画面と同じく、長い名前のチップのあとに横スクロールで並べる
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final name in ['休日', '有休', '半休', '日勤（早番）', '夜勤（遅番）'])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Text(name, style: const TextStyle(fontSize: 12)),
                        ),
                      AddPatternChip(onPressed: onPressed),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('読み上げは「シフト体系を追加」のボタンで、押せる', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpChip(tester, onPressed: () {});
    expect(
      tester.getSemantics(find.byType(AddPatternChip)),
      // InkWell なので focus もできる（ほかのチップと同じ）
      matchesSemantics(
        label: 'シフト体系を追加',
        isButton: true,
        hasTapAction: true,
        hasFocusAction: true,
        isFocusable: true,
      ),
    );
    expect(find.bySemanticsLabel('＋'), findsNothing);
    handle.dispose();
  });

  testWidgets('押すと onPressed が 1 回呼ばれる', (tester) async {
    var count = 0;
    await pumpChip(tester, onPressed: () => count++);
    await tester.tap(find.text('＋'));
    expect(count, 1);
  });

  for (final scale in [1.0, 1.3, 2.0]) {
    testWidgets('倍率 $scale：はみ出さず、高さはパターンのチップと同じ式', (tester) async {
      await pumpChip(tester, onPressed: () {}, scale: scale);
      expect(tester.takeException(), isNull);
      final chip = tester.getSize(find.byType(AddPatternChip));
      final text = tester.getSize(find.text('＋'));
      // パターンのチップ：padding 上下 6.0・枠 1.0（_buildPatternButton の選んでいないとき）
      expect(chip.height, closeTo(text.height + 6.0 * 2 + 1.0 * 2, 0.01));
    });
  }

  group('registeredPatternsOf（「＋」と詳細確認に渡す一覧）', () {
    test('コードで作る休日・有休・半休を除き、ユーザーのパターンを同じ順で残す', () {
      final result = registeredPatternsOf(_screenPatterns());
      expect(result.map((p) => p.id), ['p_day', 'p_night']);
    });

    test('残ったパターンはどれも時刻がある（ホームの getAllPatterns と同じ形）', () {
      for (final p in registeredPatternsOf(_screenPatterns())) {
        expect(p.startTime, isNotNull, reason: p.patternName);
        expect(p.endTime, isNotNull, reason: p.patternName);
      }
    });

    test('builtInPatternIds は画面で作る 3 つの id', () {
      expect(builtInPatternIds, {'default_dayoff', 'default_vacation_1day', 'default_vacation_half'});
    });
  });

  testWidgets('再現：registeredPatternsOf の一覧を渡すと、シフト体系登録は落ちずに登録済みを出す', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ShiftPatternScreen(
          mode: ShiftPatternMode.register,
          existingPatterns: registeredPatternsOf(_screenPatterns()),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.text('日勤'), findsOneWidget);
    expect(find.text('夜勤'), findsOneWidget);
    expect(find.text('有休'), findsNothing);
    expect(find.text('半休'), findsNothing);
  });

  testWidgets('倍率 2.0：横にスクロールすると「＋」まで届いて押せる', (tester) async {
    var count = 0;
    await pumpChip(tester, onPressed: () => count++, scale: 2.0);
    await tester.dragUntilVisible(
      find.byType(AddPatternChip),
      find.byType(SingleChildScrollView),
      const Offset(-100, 0),
    );
    await tester.tap(find.byType(AddPatternChip));
    expect(count, 1);
  });
}
