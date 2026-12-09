import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/services/wake_cancelled_pre.dart';

// N258 1/5：wake_cancelled_pre.dart（起きて取り消した pre を覚える形と判定）のテスト
void main() {
  final date = DateTime(2026, 12, 10);
  final preAt = DateTime(2026, 12, 10, 8, 30);
  final WakeCancelledPre memory = (date: date, preAt: preAt);
  final now = DateTime(2026, 12, 10, 6, 0);  // 起きた直後（pre の 2 時間 30 分前）

  group('isPreCancelledOnWake', () {
    test('同じ日・同じ時刻で、まだ先なら登録しない（true）', () {
      expect(isPreCancelledOnWake(memory, date, preAt, now), isTrue);
    });

    test('同じ日でも、鳴る時刻が違えば登録する（シフト・分数の変更）', () {
      expect(isPreCancelledOnWake(memory, date, DateTime(2026, 12, 10, 8, 0), now), isFalse);
      expect(isPreCancelledOnWake(memory, date, DateTime(2026, 12, 10, 17, 30), now), isFalse);
    });

    test('鳴る時刻が同じでも、日が違えば登録する', () {
      expect(isPreCancelledOnWake(memory, DateTime(2026, 12, 9), preAt, now), isFalse);
      expect(isPreCancelledOnWake(memory, DateTime(2026, 12, 11), preAt, now), isFalse);
    });

    test('鳴る時刻ちょうど・過ぎたら無視する（登録する側）', () {
      expect(isPreCancelledOnWake(memory, date, preAt, preAt), isFalse);
      expect(isPreCancelledOnWake(memory, date, preAt, DateTime(2026, 12, 10, 9, 0)), isFalse);
    });

    test('覚えたものがなければ登録する', () {
      expect(isPreCancelledOnWake(null, date, preAt, now), isFalse);
    });

    test('鳴る時刻は分まで比べる（秒・ミリ秒だけの違いは同じ。1 分違えば別）', () {
      expect(isPreCancelledOnWake(memory, date, DateTime(2026, 12, 10, 8, 30, 45, 123), now), isTrue);
      final WakeCancelledPre withSeconds = (date: date, preAt: DateTime(2026, 12, 10, 8, 30, 59));
      expect(isPreCancelledOnWake(withSeconds, date, preAt, now), isTrue);
      expect(isPreCancelledOnWake(memory, date, DateTime(2026, 12, 10, 8, 31), now), isFalse);
    });

    test('日付に時刻がついていても、日付だけで比べる', () {
      expect(isPreCancelledOnWake(memory, DateTime(2026, 12, 10, 23, 59), preAt, now), isTrue);
      final WakeCancelledPre withTime = (date: DateTime(2026, 12, 10, 7, 0), preAt: preAt);
      expect(isPreCancelledOnWake(withTime, date, preAt, now), isTrue);
    });

    test('欄の日付の翌日に鳴る pre（0:00〜4:59 開始）も、日付と時刻の組で比べる', () {
      final WakeCancelledPre nextDay = (date: date, preAt: DateTime(2026, 12, 11, 0, 30));
      final lateNow = DateTime(2026, 12, 10, 22, 0);
      expect(isPreCancelledOnWake(nextDay, date, DateTime(2026, 12, 11, 0, 30), lateNow), isTrue);
      expect(isPreCancelledOnWake(nextDay, DateTime(2026, 12, 11), DateTime(2026, 12, 11, 0, 30), lateNow), isFalse);
    });
  });

  group('isWakeCancelledPreExpired', () {
    test('鳴る時刻より前なら過ぎていない', () {
      expect(isWakeCancelledPreExpired(memory, now), isFalse);
    });

    test('ちょうど・過ぎたら過ぎた', () {
      expect(isWakeCancelledPreExpired(memory, preAt), isTrue);
      expect(isWakeCancelledPreExpired(memory, DateTime(2026, 12, 11)), isTrue);
    });
  });

  group('encodeWakeCancelledPre・decodeWakeCancelledPre', () {
    test('往復すると同じ値に戻る（date の時刻は捨てる）', () {
      final WakeCancelledPre withTime = (date: DateTime(2026, 12, 10, 7, 15), preAt: preAt);
      final decoded = decodeWakeCancelledPre(encodeWakeCancelledPre(withTime));
      expect(decoded, isNotNull);
      expect(decoded!.date, date);
      expect(decoded.preAt, preAt);
    });

    test('JSON の形', () {
      expect(
        encodeWakeCancelledPre(memory),
        '{"date":"2026-12-10","preAtMs":${preAt.millisecondsSinceEpoch}}',
      );
    });

    test('null・空・壊れた JSON・オブジェクトでないものは null', () {
      expect(decodeWakeCancelledPre(null), isNull);
      expect(decodeWakeCancelledPre(''), isNull);
      expect(decodeWakeCancelledPre('{"date":'), isNull);
      expect(decodeWakeCancelledPre('[1, 2]'), isNull);
      expect(decodeWakeCancelledPre('"2026-12-10"'), isNull);
    });

    test('項目がない・型が違うものは null', () {
      expect(decodeWakeCancelledPre('{"date":"2026-12-10"}'), isNull);
      expect(decodeWakeCancelledPre('{"preAtMs":1}'), isNull);
      expect(decodeWakeCancelledPre('{"date":"2026-12-10","preAtMs":"1"}'), isNull);
      expect(decodeWakeCancelledPre('{"date":20261210,"preAtMs":1}'), isNull);
      expect(decodeWakeCancelledPre('{"date":"2026-12-10","preAtMs":1.5}'), isNull);
    });

    test('正しくない日付・形の違う日付は null', () {
      expect(decodeWakeCancelledPre('{"date":"2026-02-30","preAtMs":1}'), isNull);
      expect(decodeWakeCancelledPre('{"date":"2026-13-01","preAtMs":1}'), isNull);
      expect(decodeWakeCancelledPre('{"date":"2026/12/10","preAtMs":1}'), isNull);
      expect(decodeWakeCancelledPre('{"date":"2026-12-10T08:00","preAtMs":1}'), isNull);
    });

    test('うるう日は、うるう年だけ戻せる', () {
      expect(decodeWakeCancelledPre('{"date":"2028-02-29","preAtMs":1}')?.date, DateTime(2028, 2, 29));
      expect(decodeWakeCancelledPre('{"date":"2027-02-29","preAtMs":1}'), isNull);
    });
  });
}
