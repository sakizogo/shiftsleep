import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/constants/shift_enums.dart';
import 'package:shiftsleep/models/shift_pattern_model.dart';
import 'package:shiftsleep/services/vacation_usage_shift.dart';

// N226 1/3：有給使用記録の画面で、出勤のシフトがある日に有休を記録するときの判定と文言のテスト

ShiftPatternModel pattern(ShiftType type, {String id = 'p1', String name = '日勤', TimeOfDay? start}) {
  return ShiftPatternModel(id: id, patternName: name, patternType: type, startTime: start);
}

void main() {
  final work = pattern(ShiftType.work, start: const TimeOfDay(hour: 9, minute: 0));

  group('shouldAskReplaceWithVacation', () {
    test('1. 1.0 日・出勤のパターン → 出す', () {
      expect(shouldAskReplaceWithVacation(daysUsed: 1.0, pattern: work), isTrue);
    });

    test('2. 0.5 日（半休）・出勤のパターン → 出さない（共存させる）', () {
      expect(shouldAskReplaceWithVacation(daysUsed: 0.5, pattern: work), isFalse);
    });

    test('3. 1.0 日・シフトなし → 出さない', () {
      expect(shouldAskReplaceWithVacation(daysUsed: 1.0, pattern: null), isFalse);
    });

    test('4. 1.0 日・休日・有休・半休のパターン → 出さない', () {
      for (final type in [ShiftType.dayOff, ShiftType.vacation, ShiftType.halfVacation]) {
        expect(shouldAskReplaceWithVacation(daysUsed: 1.0, pattern: pattern(type)), isFalse, reason: '$type');
      }
    });

    test('5. 1.0 日・削除済みのパターン → 出さない', () {
      expect(shouldAskReplaceWithVacation(daysUsed: 1.0, pattern: ShiftPatternModel.deleted('gone')), isFalse);
    });

    test('6. 1.0 日・開始時刻のない出勤のパターン → 出す（見た目をカレンダーとそろえる）', () {
      expect(shouldAskReplaceWithVacation(daysUsed: 1.0, pattern: pattern(ShiftType.work)), isTrue);
    });

    test('7. 1.0 日・有休のパターンそのもの（vacationFullPatternId）→ 出さない', () {
      final vacation = pattern(ShiftType.vacation, id: vacationFullPatternId, name: '有休');
      expect(shouldAskReplaceWithVacation(daysUsed: 1.0, pattern: vacation), isFalse);
    });
  });

  group('isVacationUsageToday', () {
    final now = DateTime(2026, 12, 5, 23, 59);

    test('8. 同じ日（時刻は見ない）→ true', () {
      expect(isVacationUsageToday(DateTime(2026, 12, 5), now), isTrue);
      expect(isVacationUsageToday(DateTime(2026, 12, 5, 0, 1), now), isTrue);
    });

    test('9. 昨日・前の年の同じ月日 → false', () {
      expect(isVacationUsageToday(DateTime(2026, 12, 4), now), isFalse);
      expect(isVacationUsageToday(DateTime(2025, 12, 5), now), isFalse);
    });
  });

  group('文言', () {
    test('10. ダイアログの本文（今日）：月日・パターン名・出勤前アラームの取り消し', () {
      expect(
        replaceWithVacationDialogBody(DateTime(2026, 12, 5), '日勤', isToday: true),
        '12/5 は『日勤』のシフトが入っています。シフトを有休に置き換えて、この日の出勤前アラームを取り消しますか？',
      );
    });

    test('11. ダイアログの本文（過去の日）：出勤前アラームにはふれない', () {
      final body = replaceWithVacationDialogBody(DateTime(2026, 1, 9), '夜勤', isToday: false);
      expect(body, '1/9 は『夜勤』のシフトが入っています。シフトを有休に置き換えますか？（カレンダーにも有休と表示されます）');
      expect(body, isNot(contains('出勤前アラーム')));
    });

    test('12. 置き換えたときの知らせ：今日だけ取り消しの括弧をつける', () {
      expect(
        vacationReplacedMessage(DateTime(2026, 12, 5), isToday: true),
        '✅ 有給使用を記録し、12/5 のシフトを有休に置き換えました（出勤前アラームを取り消しました）',
      );
      expect(
        vacationReplacedMessage(DateTime(2026, 12, 3), isToday: false),
        '✅ 有給使用を記録し、12/3 のシフトを有休に置き換えました',
      );
    });

    test('13. タイトルとボタンの文言', () {
      expect(replaceWithVacationDialogTitle, '出勤のシフトがある日です');
      expect(replaceWithVacationCancelLabel, 'やめる');
      expect(replaceWithVacationRecordOnlyLabel, '有休だけ記録する');
      expect(replaceWithVacationReplaceLabel, '置き換える');
    });

    test('14. 失敗の文言：❌・⚠️ で始まり、例外の中身（Exception・Error・:）を入れない', () {
      for (final text in [vacationRecordFailedText, vacationReplaceShiftChangedText]) {
        expect(text, startsWith('❌'));
        expect(text, isNot(contains('Exception')));
        expect(text, isNot(contains('Error')));
        expect(text, isNot(contains(':')));
      }
      expect(vacationReplacePreCancelFailedText, startsWith('⚠️'));
      expect(vacationReplacePreCancelFailedText, contains('OFF にしてから ON に戻して'));
    });

    test('15. 有休のパターンの id は DB の初期データと同じ', () {
      expect(vacationFullPatternId, 'default_vacation_1day');
    });
  });
}
