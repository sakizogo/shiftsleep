import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/services/pre_cancel_warning.dart';
import 'package:shiftsleep/services/vacation_usage_shift.dart';

// N257 5/5（N237）：cancelPreAlarmsCountingFailures・preCancelFailedText のテスト
void main() {
  final d1 = DateTime(2026, 12, 10);
  final d2 = DateTime(2026, 12, 11);
  final d3 = DateTime(2026, 12, 12);

  group('cancelPreAlarmsCountingFailures', () {
    test('すべて取り消せたら 0', () async {
      final called = <DateTime>[];
      final failed = await cancelPreAlarmsCountingFailures([d1, d2], (date) async {
        called.add(date);
        return true;
      });
      expect(failed, 0);
      expect(called, [d1, d2]);
    });

    test('false を返した日を 1 日と数える', () async {
      final failed = await cancelPreAlarmsCountingFailures([d1, d2, d3], (date) async => date != d2);
      expect(failed, 1);
    });

    test('例外になった日も 1 日と数える', () async {
      final failed = await cancelPreAlarmsCountingFailures([d1, d2], (date) async {
        if (date == d1) throw Exception('cancel failed');
        return true;
      });
      expect(failed, 1);
    });

    test('途中で失敗しても最後の日まで呼ぶ（false と例外を合わせて数える）', () async {
      final called = <DateTime>[];
      final failed = await cancelPreAlarmsCountingFailures([d1, d2, d3], (date) async {
        called.add(date);
        if (date == d1) return false;
        if (date == d2) throw Exception('cancel failed');
        return true;
      });
      expect(failed, 2);
      expect(called, [d1, d2, d3]);
    });

    test('日がなければ 0（呼ばない）', () async {
      var calls = 0;
      final failed = await cancelPreAlarmsCountingFailures(const [], (date) async {
        calls++;
        return false;
      });
      expect(failed, 0);
      expect(calls, 0);
    });
  });

  group('preCancelFailedText', () {
    test('1 日なら日数を出さず、有給使用記録の文言と同じ', () {
      expect(preCancelFailedText(1), vacationReplacePreCancelFailedText);
    });

    test('2 日以上なら日数を出す', () {
      expect(
        preCancelFailedText(3),
        '⚠️ 3日分の出勤前アラームを取り消せませんでした。設定画面でアラームを OFF にしてから ON に戻してください',
      );
    });
  });
}
