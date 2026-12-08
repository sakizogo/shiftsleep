// N253：持ち越し有休数の欄の文字を日数にする（DB にも Flutter にも依存しない）
//
// - 前後の空白（全角の空白も）を除く。空欄は 0
// - 全角の数字「０〜９」と「．」「。」は半角に直す。「,」「，」は直さない（はじく）
// - 0.5 日単位・0 以上だけ受ける。「2.」「.5」「2.50」は受けて 2・0.5・2.5 にする

/// N253：持ち越し有休数の欄が読めなかったときの SnackBar（D6）
const carriedOverDaysInvalidMessage = '⚠️ 持ち越し有休数は 0.5 日単位、0 以上で入力してください';

final _carriedOverDaysPattern = RegExp(r'^(\d+\.?\d*|\.\d+)$');

/// N253：持ち越し有休数の欄の文字を日数にする。受けられなければ null
double? parseCarriedOverDays(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return 0.0;

  final buffer = StringBuffer();
  for (final rune in trimmed.runes) {
    if (rune >= 0xFF10 && rune <= 0xFF19) {
      buffer.writeCharCode(rune - 0xFF10 + 0x30);  // ０〜９ → 0〜9
    } else if (rune == 0xFF0E || rune == 0x3002) {
      buffer.write('.');  // ． 。 → .
    } else {
      buffer.writeCharCode(rune);
    }
  }
  var normalized = buffer.toString();
  if (!_carriedOverDaysPattern.hasMatch(normalized)) return null;

  // double.parse が端の点をどう扱うかに頼らない
  if (normalized.endsWith('.')) normalized = '${normalized}0';
  if (normalized.startsWith('.')) normalized = '0$normalized';

  final value = double.tryParse(normalized);
  if (value == null || !value.isFinite || value < 0) return null;
  if (value * 2 != (value * 2).roundToDouble()) return null;
  return value;
}
