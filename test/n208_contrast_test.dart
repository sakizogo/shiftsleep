import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/constants/colors.dart';
import 'package:shiftsleep/screens/vacation_usage_screen.dart';

// N208：有給の画面の「保存」と「削除」の色（緑と赤をやめる）・エラーの赤・成功の緑

/// 明るさの差（WCAG のコントラスト比）
double contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  group('有給の「保存」と「削除」（N208 1/3）', () {
    test('［記録を保存］の地と白い文字が 4.5:1 以上', () {
      expect(contrast(Colors.white, vacationSaveColor), greaterThanOrEqualTo(4.5));
    });

    test('確認ダイアログの「削除」の文字とダイアログの地 #ECE6F0（M3 の既定）が 4.5:1 以上', () {
      expect(contrast(vacationDeleteColor, const Color(0xFFECE6F0)), greaterThanOrEqualTo(4.5));
    });

    test('ゴミ箱のアイコンと Card の地 #F7F2FA（M3 の既定）が 3:1 以上', () {
      expect(contrast(vacationDeleteColor, const Color(0xFFF7F2FA)), greaterThanOrEqualTo(3.0));
    });

    test('1 型で見分けにくい緑と赤の組に戻らない（保存は Colors.green ではなく、削除は Colors.red ではない）', () {
      // Colors.green などは MaterialColor（型が違う）なので、値（ARGB）で比べる
      expect(vacationSaveColor.toARGB32(), isNot(Colors.green.toARGB32()));
      expect(vacationDeleteColor.toARGB32(), isNot(Colors.red.toARGB32()));
    });
  });

  group('エラー・削除の赤 warningRed（N208 2/3）', () {
    const red = AppColors.warningRed;

    test('白い文字と 4.5:1 以上（［🔊 テストアラーム］）', () {
      expect(contrast(Colors.white, red), greaterThanOrEqualTo(4.5));
    });

    test('SnackBar の文字 #F5EFF7（M3 の既定の onInverseSurface）と 4.5:1 以上', () {
      expect(contrast(const Color(0xFFF5EFF7), red), greaterThanOrEqualTo(4.5));
    });

    test('ダイアログの地 #ECE6F0 の上の文字として 4.5:1 以上（「削除」）', () {
      expect(contrast(red, const Color(0xFFECE6F0)), greaterThanOrEqualTo(4.5));
    });

    test('cardBgAlert の地の上の文字として 4.5:1 以上（「休日」・［このシフトを削除］）', () {
      expect(contrast(red, AppColors.cardBgAlert), greaterThanOrEqualTo(4.5));
    });

    test('darkWarning は warningRed と同じ色', () {
      expect(AppColors.darkWarning, AppColors.warningRed);
    });
  });

  group('成功の緑 successGreen（N208 3/3）', () {
    const green = AppColors.successGreen;

    test('白い文字と 4.5:1 以上（プレミアムの札）', () {
      expect(contrast(Colors.white, green), greaterThanOrEqualTo(4.5));
    });

    test('SnackBar の文字 #F5EFF7（M3 の既定の onInverseSurface）と 4.5:1 以上', () {
      expect(contrast(const Color(0xFFF5EFF7), green), greaterThanOrEqualTo(4.5));
    });

    test('alpha 0.1 の薄い地（設定の地 backgroundLight の上）の文字として 4.5:1 以上（「ご利用中」）', () {
      final bg = Color.alphaBlend(green.withValues(alpha: 0.1), AppColors.backgroundLight);
      expect(contrast(green, bg), greaterThanOrEqualTo(4.5));
    });

    test('alpha 0.05 の薄い地の上の ✓ と枠線として 3:1 以上', () {
      final bg = Color.alphaBlend(green.withValues(alpha: 0.05), AppColors.backgroundLight);
      expect(contrast(green, bg), greaterThanOrEqualTo(3.0));
    });

    test('summaryWeekBg の地の上の文字として 4.5:1 以上（「今週」「月～日累計」）', () {
      expect(contrast(AppColors.summaryWeekText, AppColors.summaryWeekBg), greaterThanOrEqualTo(4.5));
    });

    test('summaryWeekText は successGreen と同じ色', () {
      expect(AppColors.summaryWeekText, AppColors.successGreen);
    });

    test('Colors.green（白い文字と 2.78:1）に戻らない', () {
      // Colors.green は MaterialColor（型が違う）なので、値（ARGB）で比べる
      expect(green.toARGB32(), isNot(Colors.green.toARGB32()));
    });
  });
}
