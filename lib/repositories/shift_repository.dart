import 'package:flutter/material.dart';
import 'package:shiftsleep/constants/shift_enums.dart';
import 'package:shiftsleep/database/database_helper.dart';
import 'package:shiftsleep/models/app_settings.dart';  // ← app_settings（アンダースコア）
import 'package:shiftsleep/models/shift_pattern_model.dart';
import 'package:shiftsleep/models/calendar_event.dart';
import 'package:shiftsleep/models/vacation_model.dart';  // N226 2/3
import 'package:shiftsleep/repositories/vacation_repository.dart';  // N140 3/4
import 'package:shiftsleep/services/vacation_usage_shift.dart';  // N226 2/3
import 'package:sqflite/sqflite.dart';
import 'package:uuid/uuid.dart';

/// N226 2/3：replaceShiftWithVacation で、その日のシフトが確認を出したときから変わっていた（行がないときも）
/// 何も変えていない。画面は vacationReplaceShiftChangedText で知らせる
class ShiftChangedException implements Exception {
  final String shiftDate;  // 'YYYY-MM-DD'

  const ShiftChangedException(this.shiftDate);

  @override
  String toString() => 'ShiftChangedException($shiftDate)';
}

/// シフトパターンのRepository
/// sqlfite を使用したパターン管理（CRUD操作）
class ShiftRepository {
  final DatabaseHelper _databaseHelper = DatabaseHelper();
  static const String _tableName = 'shift_patterns';
  static const String _userId = 'test_user'; // 暫定：固定ユーザーID
  static const uuid = Uuid();

  /// 全パターンを取得
  Future<List<ShiftPatternModel>> getAllPatterns() async {
    try {
      final db = await _databaseHelper.database;
      final List<Map<String, dynamic>> maps = await db.query(
        _tableName,
        where: 'user_id = ?',
        whereArgs: [_userId],
        orderBy: 'created_at ASC',
      );

      return List.generate(maps.length, (i) {
        return ShiftPatternModel(
          id: maps[i]['id'] as String,
          patternName: maps[i]['pattern_name'] as String,
          patternType: _stringToShiftType(maps[i]['pattern_type'] as String),
          startTime: maps[i]['start_time'] != null
              ? _parseTimeOfDay(maps[i]['start_time'] as String)
              : null,
          endTime: maps[i]['end_time'] != null
              ? _parseTimeOfDay(maps[i]['end_time'] as String)
              : null,
          colorIndex: maps[i]['color_index'] as int,
        );
      });
    } catch (e) {
      debugPrint('Error getting patterns: $e');
      rethrow;  // N118：「読めなかった」を「パターンがない」と分ける
    }
  }

  /// ========== Week 8 Phase 7 追加: pattern_id から ShiftPatternModel を取得 ==========
  /// パターンID で単一のシフトパターンを取得（settings_screen の起床時刻計算用）
  Future<ShiftPatternModel?> getPatternById(String patternId) async {
    try {
      final db = await _databaseHelper.database;
      final List<Map<String, dynamic>> maps = await db.query(
        _tableName,
        where: 'id = ?',
        whereArgs: [patternId],
      );

      if (maps.isEmpty) {
        print('⚠️ Pattern not found: $patternId');
        return null;
      }

      final map = maps.first;
      return ShiftPatternModel(
        id: map['id'] as String,
        patternName: map['pattern_name'] as String,
        patternType: _stringToShiftType(map['pattern_type'] as String),
        startTime: map['start_time'] != null
            ? _parseTimeOfDay(map['start_time'] as String)
            : null,
        endTime: map['end_time'] != null
            ? _parseTimeOfDay(map['end_time'] as String)
            : null,
        colorIndex: map['color_index'] as int,
      );
    } catch (e) {
      print('❌ Error getting pattern by ID: $e');
      rethrow;  // N118：「読めなかった」を「パターンがない」と分ける
    }
  }
  // ===============================================================================

  /// パターンを作成（複数）
  Future<void> createPatterns(List<ShiftPatternModel> patterns) async {
    try {
      for (final pattern in patterns) {
        await createPattern(pattern);
      }
    } catch (e) {
      print('Error creating patterns: $e');
    }
  }

  /// パターンを作成（単数）
  /// N115：失敗を呼び出し元に知らせる
  Future<void> createPattern(ShiftPatternModel pattern) async {
    try {
      final db = await _databaseHelper.database;
      final now = DateTime.now().toIso8601String();

      await db.insert(
        _tableName,
        {
          'id': pattern.id,
          'user_id': _userId,
          'pattern_name': pattern.patternName,
          'pattern_type': _shiftTypeToString(pattern.patternType),
          'start_time': pattern.startTime != null
              ? '${pattern.startTime!.hour.toString().padLeft(2, '0')}:${pattern.startTime!.minute.toString().padLeft(2, '0')}'
              : null,
          'end_time': pattern.endTime != null
              ? '${pattern.endTime!.hour.toString().padLeft(2, '0')}:${pattern.endTime!.minute.toString().padLeft(2, '0')}'
              : null,
          'color_index': pattern.colorIndex,
          'created_at': now,
          'updated_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      print('Pattern created: ${pattern.patternName}');
    } catch (e) {
      debugPrint('Error creating pattern: $e');
      rethrow;  // N115：画面で失敗を知らせ、一覧に加えない
    }
  }

  /// パターンを削除
  /// N104：失敗を呼び出し元に知らせる（消した行が 0 件でも例外）
  Future<void> deletePattern(String patternId) async {
    try {
      final db = await _databaseHelper.database;
      final count = await db.delete(
        _tableName,
        where: 'id = ?',
        whereArgs: [patternId],
      );
      if (count == 0) {
        throw StateError('パターンが見つかりません（id=$patternId）');
      }

      print('Pattern deleted: $patternId');
    } catch (e) {
      print('Error deleting pattern: $e');
      rethrow;
    }
  }

  /// N104：そのパターンを使っているシフトの日付（YYYY-MM-DD・昇順）
  Future<List<String>> getShiftDatesByPatternId(String patternId) async {
    final db = await _databaseHelper.database;
    final results = await db.query(
      'shifts',
      columns: ['shift_date'],
      where: 'user_id = ? AND pattern_id = ?',
      whereArgs: [_userId, patternId],
      orderBy: 'shift_date ASC',
    );
    return results.map((row) => row['shift_date'] as String).toList();
  }

  // ========== Week 3 Day 5 追加: Shifts テーブル操作メソッド ==========

  /// 確定で shifts に入れる行の一覧（N117。DB には触らない）
  /// - pattern が null の日は飛ばす
  /// - shift_date は時刻を捨てた 'YYYY-MM-DD'
  /// - N104 の「削除済み」も元の pattern_id のまま入れる
  /// - id は入れない（N113 で扱う）
  static List<Map<String, Object?>> shiftRowsForSave(
    Map<DateTime, ShiftPatternModel?> shiftMap,
    String now,
  ) {
    final rows = <Map<String, Object?>>[];
    for (final entry in shiftMap.entries) {
      final pattern = entry.value;
      if (pattern == null) continue;
      final date = entry.key;
      final normalized = DateTime(date.year, date.month, date.day);
      rows.add({
        'shift_date': normalized.toIso8601String().split('T').first,  // 2026-08-06 形式
        'pattern_id': pattern.id,
        'user_id': _userId,
        'created_at': now,
        'updated_at': now,
      });
    }
    return rows;
  }

  /// 確定：shifts を全部消して shiftMap で作り直す（N117）
  /// 1 つのトランザクションで行い、失敗したら確定前の行に戻して例外を投げる
  /// 消す前の行（shift_date と pattern_id）を返す（出勤前アラームの取り消しに使う）
  /// N140 3/4：有休・半休の差分（vacationChanges）も同じトランザクションで書く（片方だけ書けた状態にしない）
  /// トランザクションの中では txn だけを使う（_databaseHelper.database を呼ぶと固まるため）
  Future<List<({String shiftDate, String? patternId})>> replaceAllShifts(
    Map<DateTime, ShiftPatternModel?> shiftMap, {
    List<({DateTime date, double? days})> vacationChanges = const [],
  }) async {
    try {
      final db = await _databaseHelper.database;
      final rows = shiftRowsForSave(shiftMap, DateTime.now().toIso8601String());

      final oldShifts = await db.transaction((txn) async {
        final oldRows = await txn.query('shifts', columns: ['shift_date', 'pattern_id']);
        // 今までの deleteAllShifts と同じく、user_id では絞らずに全部消す
        await txn.delete('shifts');
        final batch = txn.batch();
        for (final row in rows) {
          batch.insert('shifts', row, conflictAlgorithm: ConflictAlgorithm.replace);
        }
        await batch.commit(noResult: true);
        await VacationRepository.applyVacationChanges(txn, _userId, vacationChanges);  // N140 3/4
        return oldRows
            .map((row) => (
                  shiftDate: row['shift_date'] as String,
                  patternId: row['pattern_id'] as String?,
                ))
            .toList();
      });

      debugPrint('✅ replaceAllShifts: 古い行 ${oldShifts.length} 件 → 新しい行 ${rows.length} 件'
          '（有休・半休の変更 ${vacationChanges.length} 日）');
      return oldShifts;
    } catch (e) {
      debugPrint('❌ Error replacing shifts: $e');
      rethrow;  // N117：画面で失敗を知らせ、確定前の状態に残す
    }
  }

  /// N226 2/3：その日の shifts の行が、確認を出したときのパターンのままか
  /// 行がない・どれかの行の pattern_id が違えば false（何も変えずに ShiftChangedException にする）
  static bool shiftRowsMatch(List<Map<String, Object?>> rows, String expectedPatternId) =>
      rows.isNotEmpty && rows.every((row) => row['pattern_id'] == expectedPatternId);

  /// N226 2/3：有給使用記録の画面で、出勤のシフトを有休のパターンに置き換えて、有休（1.0 日）を記録する
  /// カレンダーで有休を入れて確定したとき（N78）と同じ結果にする。1 つのトランザクションで行い、中では txn だけを使う
  /// 1. その日の行の pattern_id が expectedPatternId（確認を出したときのパターン）と同じかを確かめる
  ///    違う・行がない → ShiftChangedException（何も変えない）
  /// 2. その行の pattern_id を有休のパターン（vacationFullPatternId）にし、updated_at も書き換える（0 件なら StateError）
  /// 3. その日の vacation_usage を消してから 1.0 を入れる（理由はユーザーが入れたまま。N68 の insertUsageIn）
  /// 失敗したらトランザクションごと戻り（DB は元のまま）、例外を呼び出し元に投げる
  /// 出勤前アラーム（pre）の取り消しは、呼び出し元（画面）が成功したあとに行う
  Future<void> replaceShiftWithVacation({
    required DateTime date,
    required String expectedPatternId,
    required String userId,
    String? reason,
  }) async {
    final normalized = DateTime(date.year, date.month, date.day);
    final dateStr = normalized.toIso8601String().split('T').first;  // deleteShift と同じ 2026-08-06 形式
    try {
      final db = await _databaseHelper.database;
      await db.transaction((txn) async {
        final rows = await txn.query(
          'shifts',
          columns: ['pattern_id'],
          where: 'user_id = ? AND shift_date = ?',
          whereArgs: [_userId, dateStr],
        );
        if (!shiftRowsMatch(rows, expectedPatternId)) {
          throw ShiftChangedException(dateStr);
        }

        final updated = await txn.update(
          'shifts',
          {
            'pattern_id': vacationFullPatternId,
            'updated_at': DateTime.now().toIso8601String(),
          },
          where: 'user_id = ? AND shift_date = ?',
          whereArgs: [_userId, dateStr],
        );
        if (updated == 0) {
          throw StateError('シフトを有休に置き換えられませんでした（$dateStr）');
        }

        await VacationRepository.insertUsageIn(
          txn,
          VacationUsage.create(
            userId: userId,
            usageDate: normalized,
            daysUsed: 1.0,
            reason: reason,
          ),
        );
      });
      debugPrint('✅ N226: $dateStr のシフト（$expectedPatternId）を有休に置き換え、有休 1.0 日を記録しました');
    } catch (e) {
      debugPrint('❌ N226: $dateStr のシフトを有休に置き換えられませんでした: $e');
      rethrow;
    }
  }

  /// シフトを削除
  Future<void> deleteShift(DateTime shiftDate) async {
    try {
      final db = await _databaseHelper.database;
      final normalized = DateTime(shiftDate.year, shiftDate.month, shiftDate.day);
      final dateStr = normalized.toIso8601String().split('T').first;

      await db.delete(
        'shifts',
        where: 'user_id = ? AND shift_date = ?',
        whereArgs: [_userId, dateStr],
      );

      print('Shift deleted: $dateStr');
    } catch (e) {
      print('Error deleting shift: $e');
      rethrow;  // N74：失敗を呼び出し元に知らせる
    }
  }

  /// 期間内のシフトを取得
  Future<List<Map<String, dynamic>>> getShiftsForDateRange(
      DateTime startDate, DateTime endDate) async {
    try {
      print('🔍 getShiftsForDateRange() - 検索範囲: ${startDate.toIso8601String()} ～ ${endDate.toIso8601String()}');
    
      final db = await _databaseHelper.database;
    
      // 日付部分だけを取得（時刻なし）
      final startDateStr = '${startDate.year}-${startDate.month.toString().padLeft(2, '0')}-${startDate.day.toString().padLeft(2, '0')}';
      final endDateStr = '${endDate.year}-${endDate.month.toString().padLeft(2, '0')}-${endDate.day.toString().padLeft(2, '0')}';
    
      print('📅 日付範囲（フォーマット後）: $startDateStr ～ $endDateStr');
    
      // SQL クエリで日付を比較（shifts テーブルから）
      final results = await db.query(
        'shifts',
        where: 'user_id = ? AND shift_date >= ? AND shift_date <= ?',
        whereArgs: [_userId, startDateStr, endDateStr],
      );
    
      print('📊 検索結果: ${results.length}件');
      for (final result in results) {
        print('  - ${result['shift_date']}: pattern_id=${result['pattern_id']}');
      }
    
      return results;
    } catch (e) {
      debugPrint('❌ Error getting shifts for date range: $e');
      rethrow;  // N118：「読めなかった」を「シフトがない」と分ける
    }
  }

  // ========== Week 3 Day 8 追加: CalendarEvents テーブル操作メソッド ==========

  /// イベントを作成（単数）
  Future<void> createCalendarEvent(
    DateTime date,
    String eventType,
    String eventEmoji, {
    String? eventName,
    String? notes,
  }) async {
    try {
      final db = await _databaseHelper.database;

      // 日付を正規化（時刻なし）
      final normalized = DateTime(date.year, date.month, date.day);
      final dateStr = normalized.toIso8601String().split('T').first; // 2026-08-06 形式
      final now = DateTime.now().toIso8601String();
      final eventId = uuid.v4();

      print('💾 createCalendarEvent() - 保存: $dateStr / type=$eventType / emoji=$eventEmoji');

      await db.insert(
        'calendar_events',
        {
          'id': eventId,
          'user_id': _userId,
          'event_date': dateStr,
          'event_type': eventType,
          'event_emoji': eventEmoji,
          'event_name': eventName,
          'notes': notes,
          'created_at': now,
          'updated_at': now,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );

      print('✅ createCalendarEvent() 完了: $dateStr');
    } catch (e) {
      print('❌ Error creating calendar event: $e');
      rethrow;  // N115：失敗を呼び出し元に知らせる
    }
  }

  /// イベントを削除
  Future<void> deleteCalendarEvent(String eventId) async {
    try {
      final db = await _databaseHelper.database;

      await db.delete(
        'calendar_events',
        where: 'id = ?',
        whereArgs: [eventId],
      );

      print('✅ Calendar event deleted: $eventId');
    } catch (e) {
      print('❌ Error deleting calendar event: $e');
    }
  }

  /// 特定の日付のイベントを削除
  Future<void> deleteCalendarEventByDate(DateTime date) async {
    try {
      final db = await _databaseHelper.database;
      final normalized = DateTime(date.year, date.month, date.day);
      final dateStr = normalized.toIso8601String().split('T').first;

      await db.delete(
        'calendar_events',
        where: 'user_id = ? AND event_date = ?',
        whereArgs: [_userId, dateStr],
      );

      print('✅ Calendar events deleted for date: $dateStr');
    } catch (e) {
      print('❌ Error deleting calendar events for date: $e');
      rethrow;  // N74：失敗を呼び出し元に知らせる
    }
  }

  /// 期間内のイベントを取得
  Future<List<CalendarEvent>> getCalendarEventsForDateRange(
    DateTime startDate,
    DateTime endDate,
  ) async {
    try {
      print('🔍 getCalendarEventsForDateRange() - 検索範囲: ${startDate.toIso8601String()} ～ ${endDate.toIso8601String()}');

      final db = await _databaseHelper.database;

      // 日付部分だけを取得（時刻なし）
      final startDateStr =
          '${startDate.year}-${startDate.month.toString().padLeft(2, '0')}-${startDate.day.toString().padLeft(2, '0')}';
      final endDateStr =
          '${endDate.year}-${endDate.month.toString().padLeft(2, '0')}-${endDate.day.toString().padLeft(2, '0')}';

      print('📅 日付範囲（フォーマット後）: $startDateStr ～ $endDateStr');

      // SQL クエリで日付を比較（calendar_events テーブルから）
      final results = await db.query(
        'calendar_events',
        where: 'user_id = ? AND event_date >= ? AND event_date <= ?',
        whereArgs: [_userId, startDateStr, endDateStr],
        orderBy: 'event_date ASC',
      );

      print('📊 検索結果: ${results.length}件');
      for (final result in results) {
        print('  - ${result['event_date']}: ${result['event_emoji']} ${result['event_type']}');
      }

      return results.map((map) => CalendarEvent.fromMap(map)).toList();
    } catch (e) {
      debugPrint('❌ Error getting calendar events for date range: $e');
      rethrow;  // N118：「読めなかった」を「イベントがない」と分ける
    }
  }

  /// 全イベントを取得
  Future<List<CalendarEvent>> getAllCalendarEvents() async {
    try {
      final db = await _databaseHelper.database;
      final results = await db.query(
        'calendar_events',
        where: 'user_id = ?',
        whereArgs: [_userId],
        orderBy: 'event_date ASC',
      );

      print('📊 All calendar events: ${results.length}件');
      return results.map((map) => CalendarEvent.fromMap(map)).toList();
    } catch (e) {
      print('❌ Error getting all calendar events: $e');
      return [];
    }
  }

  // ========================================================================

  /// ============ Helper Methods ============

  /// 文字列を ShiftType に変換
  /// 保存形式はスネークケース（off_day など）。古い形式（dayOff など）も読めるようにする
  ShiftType _stringToShiftType(String type) {
    switch (type.toLowerCase()) {
      case 'off_day':
      case 'dayoff':
        return ShiftType.dayOff;
      case 'vacation':
        return ShiftType.vacation;
      case 'half_vacation':
      case 'halfvacation':
        return ShiftType.halfVacation;
      case 'work':
      default:
        return ShiftType.work;
    }
  }

  /// ShiftType を文字列に変換（スネークケースで保存）
  String _shiftTypeToString(ShiftType type) {
    switch (type) {
      case ShiftType.dayOff:
        return 'off_day';
      case ShiftType.vacation:
        return 'vacation';
      case ShiftType.halfVacation:
        return 'half_vacation';
      case ShiftType.work:
        return 'work';
    }
  }

  /// 文字列を TimeOfDay に変換
  /// 形式: "HH:mm"
  TimeOfDay _parseTimeOfDay(String timeStr) {
    final parts = timeStr.split(':');
    return TimeOfDay(
      hour: int.parse(parts[0]),
      minute: int.parse(parts[1]),
    );
  }
  /// ========== Week 4 Day 1 追加: app_settings テーブル操作メソッド ==========

  /// 設定を取得
  Future<AppSettings?> gety(String userId) async {
    try {
      final db = await _databaseHelper.database;
      final results = await db.query(
        'app_settings',
        where: 'user_id = ?',
        whereArgs: [userId],
      );

      if (results.isEmpty) {
        print('⚠️ No app settings found for user: $userId');
        return null;
      }

      return AppSettings.fromMap(results.first);
    } catch (e) {
      print('❌ Error getting app settings: $e');
      return null;
    }
  }

  /// 設定を作成または更新
  Future<void> createOrUpdateAppSettings(AppSettings settings) async {
    try {
      final db = await _databaseHelper.database;
      final now = DateTime.now().toIso8601String();
      
      final map = settings.toMap();
      map.remove('id');
      map.remove('is_alarm_enabled');  // ← 追加：DB に保存しない
      map['updated_at'] = now;
      map['name'] = null;
      map['age'] = null;
      map['gender'] = null;
      map['shift_pattern'] = null;
      map['language'] = 'ja';

      final existing = await db.query(
        'app_settings',
        where: 'user_id = ?',
        whereArgs: [settings.userId],
      );

      if (existing.isNotEmpty) {
        await db.update(
          'app_settings',
          map,
          where: 'user_id = ?',
          whereArgs: [settings.userId],
        );
        print('✅ AppSettings更新: userId=${settings.userId}, sound=${settings.selectedAlarmSound}');
      } else {
        await db.insert('app_settings', map);
        print('✅ AppSettings新規作成: userId=${settings.userId}, sound=${settings.selectedAlarmSound}');
      }
    } catch (e) {
      print('❌ Error: $e');
      rethrow;
    }
  }

  /// アラーム時間だけを更新
  Future<void> updateAlarmTimeBeforeShift(String userId, int minutes) async {
    try {
      final db = await _databaseHelper.database;
      final now = DateTime.now().toIso8601String();

      await db.update(
        'app_settings',
        {
          'alarm_time_before_shift': minutes,
          'updated_at': now,
        },
        where: 'user_id = ?',
        whereArgs: [userId],
      );

      print('✅ Alarm time updated: $userId → ${minutes}分前');
    } catch (e) {
      print('❌ Error updating alarm time: $e');
    }
  }

  /// N193：案内の表示（advice_promo_visible）の列だけを更新する
  /// ほかの列（分数・起床時刻・音・premium）には触らない。行がなければ既定の行（AppSettings.defaultRow）を作る
  /// 失敗は呼び出し元に上げる
  Future<void> updateAdvicePromoVisible(String userId, bool visible) async {
    final db = await _databaseHelper.database;
    await db.transaction((txn) async {
      final now = DateTime.now();
      final updated = await txn.update(
        'app_settings',
        {
          'advice_promo_visible': visible ? 1 : 0,
          'updated_at': now.toIso8601String(),
        },
        where: 'user_id = ?',
        whereArgs: [userId],
      );
      if (updated == 0) {
        await txn.insert('app_settings', {
          ...AppSettings.defaultRow(userId, now),
          'advice_promo_visible': visible ? 1 : 0,
        });
      }
    });
    debugPrint('✅ N193: 案内の表示を保存: $userId → $visible');
  }

  /// 1a：プレミアムの状態（is_premium_user）の列だけを更新する
  /// ほかの列（分数・起床時刻・音・案内の表示）には触らない。行がなければ既定の行（AppSettings.defaultRow）を作る
  /// 失敗は呼び出し元に上げる
  Future<void> updateIsPremiumUser(String userId, bool isPremium) async {
    final db = await _databaseHelper.database;
    await db.transaction((txn) => writeIsPremiumUser(txn, userId, isPremium, DateTime.now()));
    debugPrint('✅ 1a: プレミアムの状態を保存: $userId → $isPremium');
  }

  /// 1a：updateIsPremiumUser の transaction の中で書く部分（テストでは偽の DatabaseExecutor を渡す）
  @visibleForTesting
  static Future<void> writeIsPremiumUser(
    DatabaseExecutor txn,
    String userId,
    bool isPremium,
    DateTime now,
  ) async {
    final updated = await txn.update(
      'app_settings',
      {
        'is_premium_user': isPremium ? 1 : 0,
        'updated_at': now.toIso8601String(),
      },
      where: 'user_id = ?',
      whereArgs: [userId],
    );
    if (updated == 0) {
      await txn.insert('app_settings', {
        ...AppSettings.defaultRow(userId, now),
        'is_premium_user': isPremium ? 1 : 0,
      });
    }
  }

  /// ================================================================
  /// AppSettings を取得
  Future<AppSettings?> getAppSettings(String userId) async {
    try {
      final db = await _databaseHelper.database;
      final results = await db.query(
        'app_settings',
        where: 'user_id = ?',
        whereArgs: [userId],
      );

      if (results.isEmpty) {
        print('⚠️ No app settings found for user: $userId');
        return null;
      }

      return AppSettings.fromMap(results.first);
    } catch (e) {
      print('✗ Error getting app settings: $e');
      rethrow;  // N118：「読めなかった」を「行がない」と分ける（AppSettings.fromMap の例外も含む）
    }
  }
}