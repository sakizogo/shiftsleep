import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/repositories/shift_repository.dart';
import 'package:shiftsleep/repositories/vacation_repository.dart';

// N226 2/3：リポジトリのうち、DB を使わずに確かめられる部分のテスト
// （トランザクションの中身は DB が要るので、エミュレーターで確かめる）

void main() {
  group('VacationRepository.usageDayKeys（N68 の消す範囲。切り出す前と同じ文字列）', () {
    test('1. ふつうの日：その日以上・翌日未満', () {
      final keys = VacationRepository.usageDayKeys(DateTime(2026, 12, 5));
      expect(keys.start, '2026-12-05');
      expect(keys.endExclusive, '2026-12-06');
    });

    test('2. 時刻つきでも日付だけで決まる', () {
      final keys = VacationRepository.usageDayKeys(DateTime(2026, 12, 5, 23, 59));
      expect(keys.start, '2026-12-05');
      expect(keys.endExclusive, '2026-12-06');
    });

    test('3. 月末・年末は翌月・翌年の 1 日まで', () {
      expect(VacationRepository.usageDayKeys(DateTime(2026, 2, 28)).endExclusive, '2026-03-01');
      final yearEnd = VacationRepository.usageDayKeys(DateTime(2026, 12, 31));
      expect(yearEnd.start, '2026-12-31');
      expect(yearEnd.endExclusive, '2027-01-01');
    });

    test('4. UTC の日付も年・月・日の数字をそのまま使う（toLocal() は通さない）', () {
      final keys = VacationRepository.usageDayKeys(DateTime.utc(2026, 12, 5));
      expect(keys.start, '2026-12-05');
      expect(keys.endExclusive, '2026-12-06');
    });
  });

  group('ShiftRepository.shiftRowsMatch（確認を出したときのパターンのままか）', () {
    test('5. 1 行で同じ pattern_id → true', () {
      expect(ShiftRepository.shiftRowsMatch([{'pattern_id': 'p1'}], 'p1'), isTrue);
    });

    test('6. 行がない → false（シフトが消された）', () {
      expect(ShiftRepository.shiftRowsMatch(const [], 'p1'), isFalse);
    });

    test('7. pattern_id が違う → false（別のパターン・もう有休）', () {
      expect(ShiftRepository.shiftRowsMatch([{'pattern_id': 'p2'}], 'p1'), isFalse);
      expect(ShiftRepository.shiftRowsMatch([{'pattern_id': 'default_vacation_1day'}], 'p1'), isFalse);
    });

    test('8. pattern_id が null → false', () {
      expect(ShiftRepository.shiftRowsMatch([{'pattern_id': null}], 'p1'), isFalse);
    });

    test('9. 同じ日の行が 2 つあり、どちらかが違う → false／どちらも同じ → true', () {
      expect(ShiftRepository.shiftRowsMatch([{'pattern_id': 'p1'}, {'pattern_id': 'p2'}], 'p1'), isFalse);
      expect(ShiftRepository.shiftRowsMatch([{'pattern_id': 'p1'}, {'pattern_id': 'p1'}], 'p1'), isTrue);
    });
  });

  group('ShiftChangedException', () {
    test('10. 日付を持ち、Exception として捕まえられる', () {
      const e = ShiftChangedException('2026-12-05');
      expect(e, isA<Exception>());
      expect(e.shiftDate, '2026-12-05');
      expect(e.toString(), 'ShiftChangedException(2026-12-05)');
    });
  });
}
