import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/constants/colors.dart';
import 'package:shiftsleep/screens/home_screen.dart';
import 'package:shiftsleep/screens/settings_screen_latest.dart';
import 'package:shiftsleep/widgets/premium_status_panel.dart';

// N241 2/4：色そのものに意味がある灰色（下のタブ・未設定の起床時刻・「無料版」バッジ）

/// 明るさの差（WCAG のコントラスト比）
double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  group('下のタブの選ばれていないラベル（N241）', () {
    test('白の背景と 4.5:1 以上', () {
      expect(contrast(homeNavUnselectedColor, Colors.white), greaterThanOrEqualTo(4.5));
    });

    test('選ばれているラベルの色とは違う', () {
      expect(homeNavUnselectedColor, isNot(AppColors.primaryGradientStart));
    });
  });

  group('今夜が未設定のときの起床時刻（N241）', () {
    test('白の背景と 4.5:1 以上', () {
      expect(contrast(wakeTimeUnsetColor, Colors.white), greaterThanOrEqualTo(4.5));
    });

    test('設定済みの textPrimary と違い、明るさの差が 2:1 以上', () {
      expect(wakeTimeUnsetColor, isNot(AppColors.textPrimary));
      expect(contrast(wakeTimeUnsetColor, AppColors.textPrimary), greaterThanOrEqualTo(2.0));
    });
  });

  group('「無料版」バッジの地（N241）', () {
    test('白い文字と 4.5:1 以上', () {
      expect(contrast(Colors.white, premiumFreeBadgeColor), greaterThanOrEqualTo(4.5));
    });
  });

  test('3 つとも textMuted ではない（N241）', () {
    for (final color in [homeNavUnselectedColor, wakeTimeUnsetColor, premiumFreeBadgeColor]) {
      expect(color, isNot(AppColors.textMuted));
    }
  });
}
