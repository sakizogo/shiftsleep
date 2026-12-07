import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiftsleep/screens/vacation_usage_screen.dart';

// N208：有給の画面の「保存」と「削除」の色（緑と赤をやめる）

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
}
