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

  group('押せるアイコンの色（N250 2/3）', () {
    const icon = AppColors.iconSecondary;

    test('白の背景と 3:1 以上', () {
      expect(contrast(icon, Colors.white), greaterThanOrEqualTo(3.0));
    });

    test('#F0F0F0（cardBgGray）と 3:1 以上', () {
      expect(contrast(icon, AppColors.cardBgGray), greaterThanOrEqualTo(3.0));
    });

    test('#FAFAFA（backgroundLight）と 3:1 以上', () {
      expect(contrast(icon, AppColors.backgroundLight), greaterThanOrEqualTo(3.0));
    });

    test('ダイアログの地 #ECE6F0（M3 の既定）と 3:1 以上', () {
      expect(contrast(icon, const Color(0xFFECE6F0)), greaterThanOrEqualTo(3.0));
    });

    test('文字の textSecondary より薄い', () {
      expect(icon.computeLuminance(), greaterThan(AppColors.textSecondary.computeLuminance()));
    });

    test('textMuted ではない', () {
      expect(icon, isNot(AppColors.textMuted));
    });
  });

  group('ホームの「現在時刻」（N250 3/3）', () {
    // 実際の画面と同じく、グラデーションの上に帯の色を重ねる
    Color onGradient(Color gradient) => Color.alphaBlend(homeCurrentTimeLabelBgColor, gradient);

    test('左上の端（primaryGradientStart）で白と 4.5:1 以上', () {
      expect(contrast(Colors.white, onGradient(AppColors.primaryGradientStart)), greaterThanOrEqualTo(4.5));
    });

    test('真ん中で白と 4.5:1 以上', () {
      final middle = Color.lerp(AppColors.primaryGradientStart, AppColors.primaryGradientEnd, 0.5)!;
      expect(contrast(Colors.white, onGradient(middle)), greaterThanOrEqualTo(4.5));
    });

    test('右下の端（primaryGradientEnd）で白と 4.5:1 以上', () {
      expect(contrast(Colors.white, onGradient(AppColors.primaryGradientEnd)), greaterThanOrEqualTo(4.5));
    });
  });
}
