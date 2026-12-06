import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/constants/colors.dart';
import 'package:shiftsleep/screens/home_screen.dart';

// N250：N241 の範囲の外だった色（選ばれているタブ）

/// 明るさの差（WCAG のコントラスト比）
double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  group('下のタブの選ばれているラベル（N250 1/3）', () {
    test('白の背景と 4.5:1 以上', () {
      expect(contrast(homeNavSelectedColor, Colors.white), greaterThanOrEqualTo(4.5));
    });

    test('primaryGradientStart とは別の、濃い紫を使う', () {
      expect(homeNavSelectedColor, isNot(AppColors.primaryGradientStart));
    });

    test('太字（w700）で、大きさは持たない（selectedFontSize 14 のまま）', () {
      expect(homeNavSelectedLabelStyle.fontWeight, FontWeight.w700);
      expect(homeNavSelectedLabelStyle.fontSize, isNull);
    });
  });
}
