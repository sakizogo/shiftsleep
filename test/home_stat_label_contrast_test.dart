import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/constants/colors.dart';
import 'package:shiftsleep/screens/home_screen.dart';
import 'package:shiftsleep/services/body_clock_level.dart';

// N215：ホームの SJL・SRI の小さいカードの見出しと SRI の評価の文字の色

/// 明るさの差（WCAG のコントラスト比）
double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  // SJL のカードは段階ごとの背景、SRI のカードは cardBgGray
  final backgrounds = <String, Color>{
    for (final level in BodyClockLevel.values) 'SJL ${level.name}': bodyClockCardColors(level).background,
    'SRI cardBgGray': AppColors.cardBgGray,
  };

  group('見出しの色（N215）', () {
    for (final entry in backgrounds.entries) {
      test('${entry.key} の背景と 4.5:1 以上', () {
        expect(contrast(homeStatLabelColor, entry.value), greaterThanOrEqualTo(4.5));
      });
    }

    test('今までの textMuted は 4.5:1 に届かない（直した理由）', () {
      expect(contrast(AppColors.textMuted, AppColors.cardBgGray), lessThan(4.5));
    });
  });

  group('SRI の評価の文字の色（N215）', () {
    test('cardBgGray の背景と 4.5:1 以上', () {
      expect(contrast(sriEvaluationColor, AppColors.cardBgGray), greaterThanOrEqualTo(4.5));
    });

    test('SJL の「正常範囲」の文字と同じ色', () {
      expect(sriEvaluationColor, bodyClockCardColors(BodyClockLevel.normal).text);
    });
  });
}
