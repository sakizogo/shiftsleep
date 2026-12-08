import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/services/carried_over_days_input.dart';

// N253：持ち越し有休数の欄の文字を日数にする（0.5 日単位・0 以上。全角・「。」は直す）

void main() {
  group('parseCarriedOverDays：受ける', () {
    const accepted = <String, double>{
      '2.5': 2.5,
      '５': 5.0,
      '２．５': 2.5,
      '2。5': 2.5,
      '': 0.0,
      '  3 ': 3.0,
      '　３　': 3.0,  // 全角の空白
      '2.': 2.0,
      '.5': 0.5,
      '2.50': 2.5,
      '0': 0.0,
      '0.5': 0.5,
      '10': 10.0,
    };
    accepted.forEach((input, expected) {
      test('「$input」→ $expected', () {
        expect(parseCarriedOverDays(input), expected);
      });
    });
  });

  group('parseCarriedOverDays：はじく（null）', () {
    const rejected = [
      '2,5',
      '２，５',
      '2.3',
      '2.25',
      '-1',
      '-0.5',
      'abc',
      '+3',
      '1e1',
      '2.5.1',
      '.',
    ];
    for (final input in rejected) {
      test('「$input」→ null', () {
        expect(parseCarriedOverDays(input), isNull);
      });
    }
  });

  test('読めなかったときの文言（D6）', () {
    expect(carriedOverDaysInvalidMessage, '⚠️ 持ち越し有休数は 0.5 日単位、0 以上で入力してください');
  });
}
