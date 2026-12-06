import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/services/vacation_days_text.dart';

// N246：有休・半休の日数の表示（どの画面でも小数 1 桁。0 も「0.0日」）

void main() {
  group('vacationDaysText', () {
    test('0 は「0.0日」', () {
      expect(vacationDaysText(0.0), '0.0日');
    });
    test('半休は「0.5日」', () {
      expect(vacationDaysText(0.5), '0.5日');
    });
    test('有休 1 日は「1.0日」', () {
      expect(vacationDaysText(1.0), '1.0日');
    });
    test('10 日は「10.0日」', () {
      expect(vacationDaysText(10.0), '10.0日');
    });
    test('int の 0 も「0.0日」', () {
      expect(vacationDaysText(0), '0.0日');
    });
    test('int の 10 も「10.0日」', () {
      expect(vacationDaysText(10), '10.0日');
    });
  });
}
