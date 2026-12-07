import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/constants/colors.dart';
import 'package:shiftsleep/screens/home_screen.dart';

// N251：ブランドの紫・青（primaryGradientStart・primaryGradientEnd）を一段濃くした

/// 明るさの差（WCAG のコントラスト比）
double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

/// 左上から右下へのグラデーションの t の位置の色（0：紫、1：青）
Color gradientAt(double t) => Color.lerp(AppColors.primaryGradientStart, AppColors.primaryGradientEnd, t)!;

/// 色を不透明度 alpha で下の色に重ねる
Color overlay(Color color, double alpha, Color below) => Color.alphaBlend(color.withValues(alpha: alpha), below);

void main() {
  const purple = AppColors.primaryGradientStart;

  group('白い文字の地（N251 1/2）', () {
    test('白と primaryGradientStart が 4.5:1 以上', () {
      expect(contrast(Colors.white, purple), greaterThanOrEqualTo(4.5));
    });

    test('白と primaryGradientEnd が 4.5:1 以上', () {
      expect(contrast(Colors.white, AppColors.primaryGradientEnd), greaterThanOrEqualTo(4.5));
    });

    test('白とグラデーションの真ん中が 4.5:1 以上', () {
      expect(contrast(Colors.white, gradientAt(0.5)), greaterThanOrEqualTo(4.5));
    });

    test('睡眠中のボタン（60% のグラデーションを上の地の真ん中に重ねた色）と白が 4.5:1 以上', () {
      for (final t in [0.0, 0.5, 1.0]) {
        expect(contrast(Colors.white, overlay(gradientAt(t), 0.6, gradientAt(0.5))), greaterThanOrEqualTo(4.5), reason: 't=$t');
      }
    });
  });

  group('白の地・薄い地の上の紫の文字（N251 1/2）', () {
    test('白の地と 4.5:1 以上', () {
      expect(contrast(purple, Colors.white), greaterThanOrEqualTo(4.5));
    });

    test('backgroundLight（#FAFAFA）と 4.5:1 以上', () {
      expect(contrast(purple, AppColors.backgroundLight), greaterThanOrEqualTo(4.5));
    });

    test('Card の地 #F7F2FA（M3 の既定）と 4.5:1 以上', () {
      expect(contrast(purple, const Color(0xFFF7F2FA)), greaterThanOrEqualTo(4.5));
    });

    test('紫 10% を白に重ねた地（ホームの［修正］の札など）と 4.5:1 以上', () {
      expect(contrast(purple, overlay(purple, 0.1, Colors.white)), greaterThanOrEqualTo(4.5));
    });

    test('15% のグラデーションを白に重ねた地（ホームの改善アドバイス）と 4.5:1 以上', () {
      for (final t in [0.0, 0.5, 1.0]) {
        expect(contrast(purple, overlay(gradientAt(t), 0.15, Colors.white)), greaterThanOrEqualTo(4.5), reason: 't=$t');
      }
    });
  });

  group('選ばれているタブとの並び（N251 1/2）', () {
    test('homeNavSelectedColor は primaryGradientStart より暗い（タブの方が一段濃い）', () {
      expect(homeNavSelectedColor.computeLuminance(), lessThan(purple.computeLuminance()));
    });
  });

  group('案内の青 infoBlue（N251 2/2）', () {
    const blue = AppColors.infoBlue;

    test('白い文字と 4.5:1 以上（ボタン・選んだ側の地）', () {
      expect(contrast(Colors.white, blue), greaterThanOrEqualTo(4.5));
    });

    test('SnackBar の文字 #F5EFF7（M3 の既定の onInverseSurface）と 4.5:1 以上', () {
      expect(contrast(const Color(0xFFF5EFF7), blue), greaterThanOrEqualTo(4.5));
    });

    test('Card の地 #F7F2FA の上の文字として 4.5:1 以上', () {
      expect(contrast(blue, const Color(0xFFF7F2FA)), greaterThanOrEqualTo(4.5));
    });
  });
}
