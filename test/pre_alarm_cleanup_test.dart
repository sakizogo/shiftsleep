import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/services/pre_alarm_cleanup.dart';

// N257 3/5：preAlarmDateFromId・stalePreAlarmIds のテスト
// ID は AlarmService._generateNotificationId と同じ YYYYMMDD＋種類（main=0・pre=1）の 9 桁
void main() {
  group('preAlarmDateFromId', () {
    test('pre の形なら、その欄の日付を返す', () {
      expect(preAlarmDateFromId(202612101), DateTime(2026, 12, 10));
      expect(preAlarmDateFromId(202701011), DateTime(2027, 1, 1));
    });

    test('main（0 で終わる）とデバッグ用（999999990）は null', () {
      expect(preAlarmDateFromId(202612100), isNull);
      expect(preAlarmDateFromId(999999990), isNull);
    });

    test('9 桁でない ID は null（8 桁・10 桁・0・負の数）', () {
      expect(preAlarmDateFromId(20261211), isNull);
      expect(preAlarmDateFromId(2026121011), isNull);
      expect(preAlarmDateFromId(0), isNull);
      expect(preAlarmDateFromId(-202612101), isNull);
    });

    test('正しくない日付は null（2 月 30 日・13 月・0 月・0 日・99 月）', () {
      expect(preAlarmDateFromId(202602301), isNull);
      expect(preAlarmDateFromId(202613011), isNull);
      expect(preAlarmDateFromId(202600101), isNull);
      expect(preAlarmDateFromId(202612001), isNull);
      expect(preAlarmDateFromId(999999991), isNull);
    });

    test('うるう日は、うるう年だけ日付になる', () {
      expect(preAlarmDateFromId(202802291), DateTime(2028, 2, 29));
      expect(preAlarmDateFromId(202702291), isNull);
    });
  });

  group('stalePreAlarmIds', () {
    test('登録する日の pre は残し、登録しない日の pre は取り消す', () {
      final ids = stalePreAlarmIds(
        [202612101, 202612111, 202612121],
        [DateTime(2026, 12, 10), DateTime(2026, 12, 12)],
      );
      expect(ids, [202612111]);
    });

    test('main とデバッグ用は、登録しない日でも触らない', () {
      final ids = stalePreAlarmIds(
        [202612100, 202612110, 999999990, 202612111],
        [DateTime(2026, 12, 10)],
      );
      expect(ids, [202612111]);
    });

    test('形の合わない ID（8 桁・10 桁・0・負の数・999999991）は対象にしない', () {
      final ids = stalePreAlarmIds(
        [20261211, 2026121011, 0, -202612111, 999999991, 202612111],
        const [],
      );
      expect(ids, [202612111]);
    });

    test('正しくない日付の ID（2 月 30 日・13 月・0 日）は対象にしない', () {
      final ids = stalePreAlarmIds(
        [202602301, 202613011, 202612001, 202612111],
        const [],
      );
      expect(ids, [202612111]);
    });

    test('控えが空なら空', () {
      expect(stalePreAlarmIds(const [], [DateTime(2026, 12, 10)]), isEmpty);
    });

    test('登録する日が空なら、pre の形の ID をすべて返す（main は除く）', () {
      final ids = stalePreAlarmIds([202612101, 202612100, 202612111], const []);
      expect(ids, [202612101, 202612111]);
    });

    test('登録する日に時刻があっても、日付だけで比べる', () {
      final ids = stalePreAlarmIds(
        [202612101, 202612111],
        [DateTime(2026, 12, 10, 15, 30)],
      );
      expect(ids, [202612111]);
    });

    test('昨日より前の pre（鳴り終わったもの）も返す', () {
      final ids = stalePreAlarmIds(
        [202611011, 202612091, 202612101],
        [DateTime(2026, 12, 10)],
      );
      expect(ids, [202611011, 202612091]);
    });

    test('入力の順がばらばらで重複があっても、小さい順・重複なしで返す', () {
      final ids = stalePreAlarmIds(
        [202612121, 202612111, 202612121, 202612091],
        const [],
      );
      expect(ids, [202612091, 202612111, 202612121]);
    });

    test('年・月をまたぐ日とうるう日', () {
      final ids = stalePreAlarmIds(
        [202612311, 202701011, 202802291, 202702291],
        [DateTime(2027, 1, 1)],
      );
      expect(ids, [202612311, 202802291]);
    });
  });
}
