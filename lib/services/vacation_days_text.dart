// N246：有休・半休の日数の表示をそろえる（どの画面でも小数 1 桁。0 も「0.0日」）

/// 有休・半休の日数の表示（小数 1 桁。例：0.0日・0.5日・10.0日）
String vacationDaysText(num days) => '${days.toDouble().toStringAsFixed(1)}日';
