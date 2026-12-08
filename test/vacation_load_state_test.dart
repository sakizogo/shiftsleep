import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/models/vacation_model.dart';
import 'package:shiftsleep/repositories/vacation_repository.dart';  // N246
import 'package:shiftsleep/services/vacation_allocation.dart';
import 'package:shiftsleep/services/vacation_load_state.dart';

// N118 3/4 3b：有給設定を読み込めなかったときに押せるかどうかの判定・知らせの文言・入力欄の値（P8）のテスト

VacationSettings _settings() => VacationSettings(
      userId: 'test_user',
      hiredDate: DateTime(2024, 4, 1),
      annualDays: 11,
      createdAt: DateTime(2024, 4, 1),
      updatedAt: DateTime(2024, 4, 1),
    );

final _carryOver = CarryOver(baseDate: DateTime(2025, 10, 1), days: 5);

void main() {
  group('canEditVacationSettings', () {
    test('読み込み中は押せない', () {
      expect(canEditVacationSettings(VacationLoadState.loading), isFalse);
    });
    test('失敗中は押せない', () {
      expect(canEditVacationSettings(VacationLoadState.failed), isFalse);
    });
    test('読み込めていれば押せる', () {
      expect(canEditVacationSettings(VacationLoadState.loaded), isTrue);
    });
  });

  group('canReloadVacationSettings', () {
    test('再読み込み中でなければ押せる', () {
      expect(canReloadVacationSettings(reloading: false), isTrue);
    });
    test('再読み込み中は押せない（二度押し防止）', () {
      expect(canReloadVacationSettings(reloading: true), isFalse);
    });
  });

  group('vacationSettingsReloadMessage', () {
    test('成功は ✅ で既定の色', () {
      final message = vacationSettingsReloadMessage(succeeded: true);
      expect(message.text, startsWith('✅'));
      expect(message.color, isNull);
    });
    test('失敗は ⚠️ でオレンジ', () {
      final message = vacationSettingsReloadMessage(succeeded: false);
      expect(message.text, startsWith('⚠️'));
      expect(message.color, Colors.orange);
    });
  });

  test('失敗の画面の文言は ❌ で始まり、保存できないことと［再読み込み］を伝える', () {
    expect(vacationSettingsLoadFailedTitle, startsWith('❌'));
    expect(vacationSettingsLoadFailedBody, contains('保存'));
    expect(vacationSettingsLoadFailedBody, contains('再読み込み'));
  });

  group('vacationFormValues', () {
    test('P8：vacation_settings の行がなくても、持ち越しと初回付与日は入る', () {
      final form = vacationFormValues(
        settings: null,
        carriedOverDays: 5,
        carryOver: _carryOver,
        hasCarryOverTarget: true,
        carryOverExpired: false,
        firstAccrualDate: DateTime(2024, 10, 1),
      );
      expect(form.carriedOverText, '5');
      expect(form.carriedOverBaseDate, DateTime(2025, 10, 1));
      expect(form.firstAccrualDateText, '2024年10月1日');
    });

    test('行がなければ入社日と付与日数は null（欄はそのまま）', () {
      final form = vacationFormValues(
        settings: null,
        carriedOverDays: 0,
        carryOver: null,
        hasCarryOverTarget: false,
        carryOverExpired: false,
        firstAccrualDate: null,
      );
      expect(form.hiredDate, isNull);
      expect(form.annualDaysText, isNull);
    });

    test('行があれば入社日と付与日数が入る', () {
      final form = vacationFormValues(
        settings: _settings(),
        carriedOverDays: 0,
        carryOver: null,
        hasCarryOverTarget: false,
        carryOverExpired: false,
        firstAccrualDate: null,
      );
      expect(form.hiredDate, DateTime(2024, 4, 1));
      expect(form.annualDaysText, '11');
    });

    test('持ち越しが 0 なら空', () {
      final form = vacationFormValues(
        settings: _settings(),
        carriedOverDays: 0,
        carryOver: null,
        hasCarryOverTarget: false,
        carryOverExpired: false,
        firstAccrualDate: null,
      );
      expect(form.carriedOverText, '');
      expect(form.carriedOverBaseDate, isNull);
    });

    test('対象の付与が失効していれば、持ち越しは空で基準日も出さない（N80）', () {
      final form = vacationFormValues(
        settings: _settings(),
        carriedOverDays: 5,
        carryOver: _carryOver,
        hasCarryOverTarget: true,
        carryOverExpired: true,
        firstAccrualDate: null,
      );
      expect(form.carriedOverText, '');
      expect(form.carriedOverBaseDate, isNull);
    });

    test('対象の付与がなければ、持ち越しは入るが基準日は出さない', () {
      final form = vacationFormValues(
        settings: _settings(),
        carriedOverDays: 5,
        carryOver: _carryOver,
        hasCarryOverTarget: false,
        carryOverExpired: false,
        firstAccrualDate: null,
      );
      expect(form.carriedOverText, '5');
      expect(form.carriedOverBaseDate, isNull);
    });

    test('初回付与日が未登録なら null（欄はそのまま）', () {
      final form = vacationFormValues(
        settings: _settings(),
        carriedOverDays: 0,
        carryOver: null,
        hasCarryOverTarget: false,
        carryOverExpired: false,
        firstAccrualDate: null,
      );
      expect(form.firstAccrualDateText, isNull);
    });

    // N253：持ち越しの欄の文字（整数なら「5」、小数なら「2.5」。D3・B2）
    group('N253：持ち越しの欄の文字', () {
      String textFor(double days) => vacationFormValues(
            settings: _settings(),
            carriedOverDays: days,
            carryOver: CarryOver(baseDate: DateTime(2025, 10, 1), days: days),
            hasCarryOverTarget: true,
            carryOverExpired: false,
            firstAccrualDate: null,
          ).carriedOverText;

      test('2.5 →「2.5」（丸めて「3」にしない）', () {
        expect(textFor(2.5), '2.5');
      });
      test('0.5 →「0.5」', () {
        expect(textFor(0.5), '0.5');
      });
      test('5.0 →「5」', () {
        expect(textFor(5.0), '5');
      });
      test('2.0 →「2」', () {
        expect(textFor(2.0), '2');
      });
      test('0 →「」（今と同じ）', () {
        expect(textFor(0.0), '');
      });
      test('0.5 刻みでない昔の値 2.3 →「2.3」（丸めない。保存は入口ではじく）', () {
        expect(textFor(2.3), '2.3');
      });
      test('2.5 で読み込み、欄が「2.5」のままなら未保存の変更なし', () {
        final loaded = vacationFormValues(
          settings: _settings(),
          carriedOverDays: 2.5,
          carryOver: CarryOver(baseDate: DateTime(2025, 10, 1), days: 2.5),
          hasCarryOverTarget: true,
          carryOverExpired: false,
          firstAccrualDate: null,
        );
        expect(
          hasUnsavedVacationChanges(
            loaded: loaded,
            current: (
              hiredDate: DateTime(2024, 4, 1),
              annualDaysText: '11',
              carriedOverText: '2.5',
              firstAccrualDateText: '',
            ),
          ),
          isFalse,
        );
      });
    });
  });

  // N254：有給消滅予定のカードは、消える日数が 0 より大きいときだけ出す
  // N255：today を渡す。ここでは失効の 90 日前（2027/7/2・失効日 2027-09-30）で確かめる
  group('showExpiringCard', () {
    final today = DateTime(2027, 7, 2);
    Map<String, dynamic> withDays(Object? days) => {'expiryDate': '2027-09-30', 'daysRemaining': days};

    test('null（消滅予定なし）→ 出さない', () {
      expect(showExpiringCard(null, today), isFalse);
    });
    test('0.0（使い切った）→ 出さない', () {
      expect(showExpiringCard(withDays(0.0), today), isFalse);
    });
    test('0.5 → 出す（N89 とそろえる）', () {
      expect(showExpiringCard(withDays(0.5), today), isTrue);
    });
    test('6.0 → 出す', () {
      expect(showExpiringCard(withDays(6.0), today), isTrue);
    });
    test('int の 6 → 出す・int の 0 → 出さない', () {
      expect(showExpiringCard(withDays(6), today), isTrue);
      expect(showExpiringCard(withDays(0), today), isFalse);
    });
    test('マイナス → 出さない', () {
      expect(showExpiringCard(withDays(-0.5), today), isFalse);
    });
    test('キーがない・数でない → 出さない', () {
      expect(showExpiringCard({}, today), isFalse);
      expect(showExpiringCard(withDays('6.0'), today), isFalse);
      expect(showExpiringCard({'daysRemaining': 6.0}, today), isFalse);  // N255：expiryDate がない
    });
  });

  // N255：カード（失効まで 0〜90 日）と控えめな 1 行（91 日以上）の境目
  group('N255：カードと控えめな 1 行の境目', () {
    Map<String, dynamic> next(Object? expiryDate, Object? days) => {'expiryDate': expiryDate, 'daysRemaining': days};
    final sep30 = next('2027-09-30', 6.0);

    test('区切りは 90 日', () {
      expect(expiringCardDaysThreshold, 90);
    });
    test('90 日ちょうど（朝・夜とも）→ カード・1 行なし', () {
      for (final today in [DateTime(2027, 7, 2, 0, 0), DateTime(2027, 7, 2, 23, 59)]) {
        expect(showExpiringCard(sep30, today), isTrue, reason: '$today');
        expect(nextExpiryNoteText(sep30, today), isNull, reason: '$today');
      }
    });
    test('91 日 → カードなし・1 行', () {
      final today = DateTime(2027, 7, 1);
      expect(showExpiringCard(sep30, today), isFalse);
      expect(nextExpiryNoteText(sep30, today), '次の失効：2027年9月30日に 6.0日（あと 91 日）');
    });
    test('当日 → カード・1 行なし', () {
      final today = DateTime(2027, 9, 30, 23, 59);
      expect(showExpiringCard(sep30, today), isTrue);
      expect(nextExpiryNoteText(sep30, today), isNull);
    });
    test('過ぎている → どちらも出さない', () {
      final today = DateTime(2027, 10, 1);
      expect(showExpiringCard(sep30, today), isFalse);
      expect(nextExpiryNoteText(sep30, today), isNull);
    });
    test('2 年先（初めての付与の年）→ 1 行「（あと 729 日）」', () {
      final today = DateTime(2026, 10, 2);
      final far = next('2028-09-30', 10.0);
      expect(showExpiringCard(far, today), isFalse);
      expect(nextExpiryNoteText(far, today), '次の失効：2028年9月30日に 10.0日（あと 729 日）');
    });
    test('残り 0.0 → 91 日でも 90 日でも、どちらも出さない', () {
      final zero = next('2027-09-30', 0.0);
      expect(showExpiringCard(zero, DateTime(2027, 7, 1)), isFalse);
      expect(nextExpiryNoteText(zero, DateTime(2027, 7, 1)), isNull);
      expect(showExpiringCard(zero, DateTime(2027, 7, 2)), isFalse);
      expect(nextExpiryNoteText(zero, DateTime(2027, 7, 2)), isNull);
    });
    test('残り 0.5・int の 6 → 1 行「0.5日」「6.0日」', () {
      final today = DateTime(2027, 7, 1);
      expect(nextExpiryNoteText(next('2027-09-30', 0.5), today), '次の失効：2027年9月30日に 0.5日（あと 91 日）');
      expect(nextExpiryNoteText(next('2027-09-30', 6), today), '次の失効：2027年9月30日に 6.0日（あと 91 日）');
    });
    test('ない・読めない → どちらも出さない', () {
      final today = DateTime(2026, 12, 2);
      for (final value in <Map<String, dynamic>?>[
        null,
        {},
        {'daysRemaining': 6.0},
        next('2027/09/30', 6.0),
      ]) {
        expect(showExpiringCard(value, today), isFalse, reason: '$value');
        expect(nextExpiryNoteText(value, today), isNull, reason: '$value');
      }
    });
  });

  // N255：有給消滅予定のカードの文言（年と「あと ○ 日」。日数は年・月・日だけで数える）
  group('expiringCardText', () {
    Map<String, dynamic> next(Object? expiryDate, Object? days) => {'expiryDate': expiryDate, 'daysRemaining': days};

    test('年をまたぐ → 「2027年9月30日までに…（あと 302 日）」', () {
      expect(
        expiringCardText(next('2027-09-30', 6.0), DateTime(2026, 12, 2, 9, 0)),
        '2027年9月30日までに有休6.0日が消滅します（あと 302 日）',
      );
    });
    test('同じ年 → 「（あと 90 日）」', () {
      expect(
        expiringCardText(next('2027-09-30', 6.0), DateTime(2027, 7, 2)),
        '2027年9月30日までに有休6.0日が消滅します（あと 90 日）',
      );
    });
    test('前日の夜 → 「（あと 1 日）」（時刻は見ない）', () {
      expect(
        expiringCardText(next('2027-09-30', 6.0), DateTime(2027, 9, 29, 23, 59)),
        '2027年9月30日までに有休6.0日が消滅します（あと 1 日）',
      );
    });
    test('当日（朝・夜とも）→ 「（本日まで）」', () {
      for (final today in [DateTime(2027, 9, 30, 0, 0), DateTime(2027, 9, 30, 23, 59)]) {
        expect(
          expiringCardText(next('2027-09-30', 6.0), today),
          '2027年9月30日までに有休6.0日が消滅します（本日まで）',
          reason: '$today',
        );
      }
    });
    test('2 年先（初めての付与の年。2028 年のうるう日を含む）→ 「（あと 729 日）」', () {
      expect(
        expiringCardText(next('2028-09-30', 10.0), DateTime(2026, 10, 2)),
        '2028年9月30日までに有休10.0日が消滅します（あと 729 日）',
      );
    });
    test('0.5 日・int の 6 → 「有休0.5日」「有休6.0日」', () {
      final today = DateTime(2026, 12, 2);
      expect(expiringCardText(next('2027-09-30', 0.5), today), '2027年9月30日までに有休0.5日が消滅します（あと 302 日）');
      expect(expiringCardText(next('2027-09-30', 6), today), '2027年9月30日までに有休6.0日が消滅します（あと 302 日）');
    });
    test('時刻つきの文字 → 年・月・日だけ使う', () {
      expect(
        expiringCardText(next('2027-09-30T23:59:59.999', 6.0), DateTime(2026, 12, 2)),
        '2027年9月30日までに有休6.0日が消滅します（あと 302 日）',
      );
    });
    test('失効日を過ぎている → null', () {
      expect(expiringCardText(next('2027-09-30', 6.0), DateTime(2027, 10, 1)), isNull);
    });
    test('ない・読めない → null（カードを出さない）', () {
      final today = DateTime(2026, 12, 2);
      expect(expiringCardText(null, today), isNull);
      expect(expiringCardText({}, today), isNull);
      expect(expiringCardText({'daysRemaining': 6.0}, today), isNull);
      expect(expiringCardText(next('2027/09/30', 6.0), today), isNull);
      expect(expiringCardText(next(20270930, 6.0), today), isNull);
      expect(expiringCardText({'expiryDate': '2027-09-30'}, today), isNull);
    });
  });

  // ========== N118 3/4 3c：有給使用画面 ==========

  group('canAddVacationUsage', () {
    test('読み込み中は追加・削除できない', () {
      expect(canAddVacationUsage(VacationLoadState.loading), isFalse);
    });
    test('失敗中は追加・削除できない', () {
      expect(canAddVacationUsage(VacationLoadState.failed), isFalse);
    });
    test('読み込めていれば追加・削除できる', () {
      expect(canAddVacationUsage(VacationLoadState.loaded), isTrue);
    });
  });

  group('vacationUsageReloadMessage', () {
    test('成功は ✅ で既定の色', () {
      final message = vacationUsageReloadMessage(succeeded: true);
      expect(message.text, startsWith('✅'));
      expect(message.color, isNull);
    });
    test('失敗は ⚠️ でオレンジ', () {
      final message = vacationUsageReloadMessage(succeeded: false);
      expect(message.text, startsWith('⚠️'));
      expect(message.color, Colors.orange);
    });
  });

  test('有給使用画面の失敗の文言は ❌ で始まり、追加できないことと［再読み込み］を伝える', () {
    expect(vacationUsageLoadFailedTitle, startsWith('❌'));
    expect(vacationUsageLoadFailedBody, contains('追加'));
    expect(vacationUsageLoadFailedBody, contains('再読み込み'));
  });

  // N246：有給使用画面の統計カードの 3 つの文字
  group('vacationUsageStatsTexts', () {
    test('付与が 1 件もない（summary が null）ときは 3 つとも「0.0日」', () {
      final texts = vacationUsageStatsTexts(summary: null, remainingDays: 0.0);
      expect(texts.granted, '0.0日');
      expect(texts.used, '0.0日');
      expect(texts.remaining, '0.0日');
    });
    test('付与あり・使用 0 のときは使用も「0.0日」', () {
      final texts = vacationUsageStatsTexts(
        summary: VacationSummary(totalGranted: 10, totalUsed: 0, totalRemaining: 10),
        remainingDays: 10.0,
      );
      expect(texts.granted, '10.0日');
      expect(texts.used, '0.0日');
      expect(texts.remaining, '10.0日');
    });
  });

  // ========== N118 3/4 3d：有給の統計カード ==========

  group('vacationStatsDaysText', () {
    test('読めなかった（null）は「—」', () {
      expect(vacationStatsDaysText(null), '—');
    });
    test('0 日は「0.0日」（失敗と分ける）', () {
      expect(vacationStatsDaysText(0), '0.0日');
    });
    test('半日は小数 1 桁', () {
      expect(vacationStatsDaysText(1.5), '1.5日');
    });
  });

  group('showVacationStatsDetails', () {
    test('読み込み中は内訳・消滅予定を出さない', () {
      expect(showVacationStatsDetails(VacationLoadState.loading), isFalse);
    });
    test('失敗中は内訳・消滅予定を出さない（D4）', () {
      expect(showVacationStatsDetails(VacationLoadState.failed), isFalse);
    });
    test('読み込めていれば出す', () {
      expect(showVacationStatsDetails(VacationLoadState.loaded), isTrue);
    });
  });

  test('統計カードの失敗の文言は ❌ で始まる', () {
    expect(vacationStatsLoadFailedText, startsWith('❌'));
  });

  // N165 3b：未保存の変更があるか（D2-A）
  group('hasUnsavedVacationChanges', () {
    final loaded = vacationFormValues(
      settings: _settings(),
      carriedOverDays: 5,
      carryOver: _carryOver,
      hasCarryOverTarget: true,
      carryOverExpired: false,
      firstAccrualDate: DateTime(2024, 10, 1),
    );
    ({DateTime? hiredDate, String annualDaysText, String carriedOverText, String firstAccrualDateText}) current({
      DateTime? hiredDate,
      String annualDaysText = '11',
      String carriedOverText = '5',
      String firstAccrualDateText = '2024年10月1日',
    }) =>
        (
          hiredDate: hiredDate ?? DateTime(2024, 4, 1),
          annualDaysText: annualDaysText,
          carriedOverText: carriedOverText,
          firstAccrualDateText: firstAccrualDateText,
        );

    test('U1. 変更なし → false', () {
      expect(hasUnsavedVacationChanges(loaded: loaded, current: current()), isFalse);
    });

    test('U2. 4 つの欄のどれかが変わった → true', () {
      expect(hasUnsavedVacationChanges(loaded: loaded, current: current(hiredDate: DateTime(2024, 4, 2))), isTrue);
      expect(hasUnsavedVacationChanges(loaded: loaded, current: current(annualDaysText: '12')), isTrue);
      expect(hasUnsavedVacationChanges(loaded: loaded, current: current(carriedOverText: '')), isTrue);
      expect(hasUnsavedVacationChanges(loaded: loaded, current: current(firstAccrualDateText: '2024年10月2日')), isTrue);
    });

    test('U3. 入社日の時刻の違い・入力の前後の空白は無視する', () {
      expect(hasUnsavedVacationChanges(loaded: loaded, current: current(hiredDate: DateTime(2024, 4, 1, 15, 30))), isFalse);
      expect(hasUnsavedVacationChanges(loaded: loaded, current: current(annualDaysText: ' 11 ')), isFalse);
    });

    test('U4. 行がなかった（入社日・付与日数・初回付与日が null）→ 空のままなら false、入れたら true', () {
      final empty = vacationFormValues(
        settings: null,
        carriedOverDays: 0,
        carryOver: null,
        hasCarryOverTarget: false,
        carryOverExpired: false,
        firstAccrualDate: null,
      );
      const untouched = (hiredDate: null, annualDaysText: '', carriedOverText: '', firstAccrualDateText: '');
      expect(hasUnsavedVacationChanges(loaded: empty, current: untouched), isFalse);
      expect(
        hasUnsavedVacationChanges(
          loaded: empty,
          current: (hiredDate: DateTime(2024, 4, 1), annualDaysText: '', carriedOverText: '', firstAccrualDateText: ''),
        ),
        isTrue,
      );
      expect(
        hasUnsavedVacationChanges(
          loaded: empty,
          current: (hiredDate: null, annualDaysText: '', carriedOverText: '', firstAccrualDateText: '2024年10月1日'),
        ),
        isTrue,
      );
    });
  });
}
