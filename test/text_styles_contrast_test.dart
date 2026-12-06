import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/constants/colors.dart';
import 'package:shiftsleep/constants/text_styles.dart';

// N241：薄い文字のスタイル（caption・description・label・subtitleLabel）の色

/// 明るさの差（WCAG のコントラスト比）
double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  final styles = <String, TextStyle>{
    'captionStyle': AppTextStyles.captionStyle,
    'descriptionStyle': AppTextStyles.descriptionStyle,
    'labelStyle': AppTextStyles.labelStyle,
    'subtitleLabelStyle': AppTextStyles.subtitleLabelStyle,
  };

  // よく使う背景：カードの白・画面の地・灰色のカード
  final backgrounds = <String, Color>{
    'white': Colors.white,
    'backgroundLight': AppColors.backgroundLight,
    'cardBgGray': AppColors.cardBgGray,
  };

  group('N241：薄い文字のスタイルのコントラスト', () {
    for (final style in styles.entries) {
      for (final bg in backgrounds.entries) {
        test('${style.key} は ${bg.key} の背景と 4.5:1 以上', () {
          expect(contrast(style.value.color!, bg.value), greaterThanOrEqualTo(4.5));
        });
      }
    }

    test('4 つのスタイルの色は textSecondary（textMuted は文字以外に残す）', () {
      for (final style in styles.entries) {
        expect(style.value.color, AppColors.textSecondary, reason: style.key);
      }
    });
  });
}
