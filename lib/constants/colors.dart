import 'package:flutter/material.dart';

class AppColors {
  // Primary Gradient
  /// N251：白い文字と 4.5:1 以上になるよう一段濃く（#8B5CF6 → #7C3AED。白と 4.23 → 5.70:1）
  static const Color primaryGradientStart = Color(0xFF7C3AED);
  /// N251：同じく一段濃く（#3B82F6 → #2563EB。白と 3.68 → 5.17:1）
  static const Color primaryGradientEnd = Color(0xFF2563EB);

  // Warning & Alert
  /// N208：エラー・削除の赤（#E53935 → #C62828。白い文字と 4.23 → 5.62:1、SnackBar の文字と 3.74 → 4.97:1）
  static const Color warningRed = Color(0xFFC62828);
  /// N110：文字に使う濃い赤。N208 で warningRed と同じ値になったので、warningRed を参照する
  static const Color darkWarning = warningRed;
  /// N208：成功・利用中の緑（Colors.green #4CAF50 → #00695C。白い文字と 2.78 → 6.61:1、SnackBar の文字と 2.46 → 5.85:1）
  static const Color successGreen = Color(0xFF00695C);

  // Background & Surface
  static const Color backgroundLight = Color(0xFFFAFAFA);
  static const Color borderDefault = Color(0xFFE0E0E0);

  // Card Backgrounds
  static const Color cardBgWarning = Color(0xFFFFF9E6);
  static const Color borderWarning = Color(0xFFFFE082);

  static const Color cardBgAlert = Color(0xFFFFEBEE);
  static const Color cardBgGray = Color(0xFFF0F0F0);

  // Text Colors
  static const Color textPrimary = Color(0xFF212121);
  static const Color textSecondary = Color(0xFF666666);
  static const Color textMuted = Color(0xFF999999);
  /// N250：押せるアイコン・状態を表すアイコンの色（部品の見分けの目安 3:1）
  /// - 白 3.95・#F0F0F0 3.47・#FAFAFA 3.78・ダイアログ #ECE6F0 3.22。文字（textSecondary）より一段薄い
  static const Color iconSecondary = Color(0xFF808080);

  // Accent
  static const Color starYellow = Color(0xFFFDB022);

    // ========== Week 9-1 追加: 睡眠集計セクション用カラー（Wong 2011 対応）==========
  // テキスト + 色の組み合わせで色盲対応
  
  /// 当日の睡眠集計用：青系（Wong 2011: Blue）
  static const Color summaryTodayBg = Color(0xFFE3F2FD);    // 薄い青（背景）
  static const Color summaryTodayBorder = Color(0xFF0072B2); // 濃い青（枠線）
  static const Color summaryTodayText = Color(0xFF01579B);   // テキスト
  
  /// 今週の睡眠集計用：緑系（Wong 2011: Blueish-green）
  static const Color summaryWeekBg = Color(0xFFE8F5E9);     // 薄い緑（背景）
  static const Color summaryWeekBorder = Color(0xFF009E73);  // 濃い緑（枠線）
  static const Color summaryWeekText = successGreen;          // テキスト（N208：successGreen を参照する）
  
  /// 今月の睡眠集計用：紫系（既存 primary に調和）
  static const Color summaryMonthBg = Color(0xFFF3E5F5);    // 薄い紫（背景）
  static const Color summaryMonthBorder = Color(0xFF6A1B9A); // 濃い紫（枠線）
  static const Color summaryMonthText = Color(0xFF4A148C);   // テキスト

    // ========== Week 27 追加: 有給統計カード（Protanopia 対応：青系 + 黄色） ==========
  /// 使用日数：黄色系（Wong 2011: Yellow）
  static const Color vacationUsedBg = Color(0xFFFFF9E6);      // 薄い黄色（背景）
  static const Color vacationUsedBorder = Color(0xFFF57F17);  // 濃い黄色（枠線）
  static const Color vacationUsedText = Color(0xFFE65100);    // テキスト
  
  /// 残日数：青色系（既存 summaryToday と調和）
  static const Color vacationRemainingBg = Color(0xFFE3F2FD);     // 薄い青（背景）
  static const Color vacationRemainingBorder = Color(0xFF0072B2); // 濃い青（枠線）
  static const Color vacationRemainingText = Color(0xFF01579B);   // テキスト

  static const Color calendarSelectedBorder = Color(0xFF0072B2); // カレンダーで選んだ日の枠線（Wong 2011: Blue）
  static const Color alarmRingingBanner = Color(0xFF0072B2); // N129 2/2：鳴っているアラームのバナーの背景（Wong 2011: Blue）

  // N140 2/4：未確定のシフト（オレンジは失敗・警告に使っているので青にする。1 型色覚でも見分けやすい）
  static const Color draftBannerBg = Color(0xFFE3F2FD);     // バナーの背景（薄い青）
  static const Color draftAccent = Color(0xFF0072B2);       // バナーの枠・バッジの背景（Wong 2011: Blue）

  /// N251：案内の青（Wong 2011: Blue）。Colors.blue #2196F3（白い文字と 3.12:1）の代わり
  /// - 白い文字と 5.19:1・SnackBar の文字 #F5EFF7 と 4.59:1・Card の地の上の文字として 4.70:1
  static const Color infoBlue = Color(0xFF0072B2);

  // N118 2/4 2c：設定を読み込めなかったときのバナー（色だけに頼らず ⚠️ と文字も出す。文字は textPrimary）
  static const Color settingsLoadFailedBg = Color(0xFFFFF9E6);      // バナーの背景（薄い黄色）
  static const Color settingsLoadFailedAccent = Color(0xFFE69F00);  // バナーの左の線（Wong 2011: Orange）
  
  /// 有給消滝予定：黄色警告系（赤を避ける）
  static const Color expiryWarningBg = Color(0xFFFFF9E6);      // 薄い黄色（背景）
  static const Color expiryWarningBorder = Color(0xFFF57F17);  // 濃い黄色（枠線）
  static const Color expiryWarningText = Color(0xFFE65100);    // テキスト

  // N232 2/3：有休の取得日の一覧（区切りの文字「予定」「未確定」も出すので、色だけで見分けなくてよい）
  static const Color vacationPlannedLine = Color(0xFFE69F00);  // 予定の区切りの線（Wong 2011: Orange）
  static const Color vacationPlannedText = Color(0xFFB35900);  // 予定の区切りの文字・予定の行（白い背景で約 4.8:1）
  static const Color vacationPendingLine = Color(0xFF9E9E9E);  // 未確定の区切りの線（灰色）
  static const Color vacationPendingText = Color(0xFF666666);  // 未確定の区切りの文字・未確定の行（白い背景で約 5.7:1）
  // =============================================================================
}