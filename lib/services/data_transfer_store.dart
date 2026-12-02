// N209 2/5：記録の書き出し・読み込みの DB と SharedPreferences の読み書き
//
// - readForExport：読むだけの transaction で 8 つのテーブルを user_id = 'test_user' で読み、prefs の 9 つのキーを読む
// - backupPrefs：読み込む前に、prefs の 9 つのキーの今の値を控える（控えにないキーは「値がなかった」）
// - replaceDb：1 つの transaction の中で
//     1. 今の is_premium_user を読む（行がない・読めない値なら 0）
//     2. 8 つのテーブルの test_user の行を DELETE（default_user のパターンの行は残る）
//     3. batch で INSERT（user_id は test_user。app_settings はファイルが 0 行でも既定値の 1 行を書く・D9）
//   transaction の中は txn だけを使う。例外が出たら transaction が丸ごと戻り、failed を返す
// - writePrefs：ファイルの値を書く（null は remove）。1 つでも失敗したら控えに戻す（D8 A：DB は新しいまま）
// - 例外の中身は debugPrint にだけ出す（戻り値・文言には入れない）
// - DB は TransferDb、prefs は Future<SharedPreferences> Function() で差し替えられる（テスト用）
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import 'package:shiftsleep/database/database_helper.dart';
import 'package:shiftsleep/services/data_transfer_format.dart';

/// transaction の中で使う操作（sqflite の Transaction の、ここで使う分だけ）
abstract class TransferDbExecutor {
  Future<List<Map<String, Object?>>> query(
    String table, {
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
  });

  Future<int> delete(String table, {String? where, List<Object?>? whereArgs});

  TransferBatch batch();
}

/// まとめて書く INSERT（commit で書く）
abstract class TransferBatch {
  void insert(String table, Map<String, Object?> values);

  Future<void> commit();
}

/// transaction を始められる DB
abstract class TransferDb {
  /// action の中で例外が出たら、transaction は丸ごと戻り、例外はそのまま外に出る
  Future<T> transaction<T>(Future<T> Function(TransferDbExecutor txn) action);
}

/// 本物（sqflite）
class SqfliteTransferDb implements TransferDb {
  final Database _db;

  SqfliteTransferDb(this._db);

  @override
  Future<T> transaction<T>(Future<T> Function(TransferDbExecutor txn) action) =>
      _db.transaction((txn) => action(_SqfliteExecutor(txn)));
}

class _SqfliteExecutor implements TransferDbExecutor {
  final Transaction _txn;

  _SqfliteExecutor(this._txn);

  @override
  Future<List<Map<String, Object?>>> query(
    String table, {
    List<String>? columns,
    String? where,
    List<Object?>? whereArgs,
  }) =>
      _txn.query(table, columns: columns, where: where, whereArgs: whereArgs);

  @override
  Future<int> delete(String table, {String? where, List<Object?>? whereArgs}) =>
      _txn.delete(table, where: where, whereArgs: whereArgs);

  @override
  TransferBatch batch() => _SqfliteBatch(_txn.batch());
}

class _SqfliteBatch implements TransferBatch {
  final Batch _batch;

  _SqfliteBatch(this._batch);

  @override
  void insert(String table, Map<String, Object?> values) => _batch.insert(table, values);

  @override
  Future<void> commit() => _batch.commit(noResult: true);
}

/// 書き出す中身（DB の行と prefs の値。prefs の値がないキーは null）
typedef TransferExportData = ({TransferRows tables, Map<String, Object?> prefs});

/// 読み込む前の prefs の控え（values にあるキーは値があった・ないキーは値がなかった）
class TransferPrefsBackup {
  final Map<String, Object> values;

  const TransferPrefsBackup(this.values);
}

/// DB の置き換えの結果
enum TransferDbWriteResult {
  /// 置き換えた
  written,

  /// 置き換えられなかった（transaction が戻ったので、DB は読み込む前のまま）
  failed,
}

/// prefs の書き込みの結果
enum TransferPrefsWriteResult {
  /// すべて書いた
  written,

  /// 一部を書けなかったので、控えに戻した（prefs は読み込む前のまま）
  failedRestored,

  /// 一部を書けず、控えにも戻しきれなかった（prefs が読み込む前とファイルの値の混ざった状態かもしれない）
  failedNotRestored,
}

/// 読み込むときの user_id の条件
const String _whereUser = 'user_id = ?';
const List<Object?> _whereUserArgs = [transferUserId];

/// D9：ファイルの app_settings が 0 行のときに書く行（is_premium_user・user_id は replaceDb で足す）
/// 既定値のある列は既定値、それ以外は null。created_at・updated_at は now
Map<String, Object?> transferDefaultAppSettingsRow(DateTime now) {
  final table = transferTables.firstWhere((t) => t.name == 'app_settings');
  final timestamp = now.toIso8601String();
  return {
    for (final column in table.columns)
      column.name: switch (column.name) {
        'created_at' || 'updated_at' => timestamp,
        _ => column.defaultValue,
      },
  };
}

class DataTransferStore {
  final Future<TransferDb> Function() _openDb;
  final Future<SharedPreferences> Function() _prefs;
  final DateTime Function() _now;

  DataTransferStore({
    required Future<TransferDb> Function() openDb,
    required Future<SharedPreferences> Function() prefs,
    required DateTime Function() now,
  })  : _openDb = openDb,
        _prefs = prefs,
        _now = now;

  /// 本物
  factory DataTransferStore.real() => DataTransferStore(
        openDb: () async => SqfliteTransferDb(await DatabaseHelper().database),
        prefs: SharedPreferences.getInstance,
        now: DateTime.now,
      );

  /// 書き出す中身を読む。読めなければ null（例外は debugPrint だけ）
  Future<TransferExportData?> readForExport() async {
    try {
      final db = await _openDb();
      final tables = await db.transaction((txn) async {
        final TransferRows rows = {};
        for (final table in transferTables) {
          rows[table.name] = await txn.query(
            table.name,
            columns: [for (final column in table.columns) column.name],
            where: _whereUser,
            whereArgs: _whereUserArgs,
          );
        }
        return rows;
      });
      final prefs = await _prefs();
      return (
        tables: tables,
        prefs: {for (final pref in transferPrefs) pref.key: prefs.get(pref.key)},
      );
    } catch (e) {
      debugPrint('❌ [DataTransferStore] 書き出す中身を読めませんでした: $e');
      return null;
    }
  }

  /// prefs の 9 つのキーの今の値を控える。読めなければ null（そのときは読み込みを始めない）
  Future<TransferPrefsBackup?> backupPrefs() async {
    try {
      final prefs = await _prefs();
      final values = <String, Object>{};
      for (final pref in transferPrefs) {
        final value = prefs.get(pref.key);
        if (value != null) values[pref.key] = value;
      }
      return TransferPrefsBackup(values);
    } catch (e) {
      debugPrint('❌ [DataTransferStore] 読み込む前の設定を控えられませんでした: $e');
      return null;
    }
  }

  /// DB を、ファイルの中身で置き換える（1 つの transaction）
  Future<TransferDbWriteResult> replaceDb(TransferPayload payload) async {
    try {
      final db = await _openDb();
      final now = _now();
      await db.transaction((txn) async {
        // 1. 今の is_premium_user（行がない・読めない値なら 0）
        final premiumRows = await txn.query(
          'app_settings',
          columns: ['is_premium_user'],
          where: _whereUser,
          whereArgs: _whereUserArgs,
        );
        final premium = premiumRows.isEmpty ? null : premiumRows.first['is_premium_user'];
        final isPremiumUser = premium is int ? premium : 0;

        // 2. test_user の行を消す
        for (final table in transferTables) {
          await txn.delete(table.name, where: _whereUser, whereArgs: _whereUserArgs);
        }

        // 3. ファイルの行を書く（app_settings は 0 行でも 1 行書く・D9）
        final batch = txn.batch();
        for (final table in transferTables) {
          var rows = payload.tables[table.name] ?? const <Map<String, Object?>>[];
          if (table.name == 'app_settings' && rows.isEmpty) {
            rows = [transferDefaultAppSettingsRow(now)];
          }
          for (final row in rows) {
            batch.insert(table.name, {
              ...row,
              'user_id': transferUserId,
              if (table.name == 'app_settings') 'is_premium_user': isPremiumUser,
            });
          }
        }
        await batch.commit();
      });
      debugPrint('✅ [DataTransferStore] DB を置き換えました');
      return TransferDbWriteResult.written;
    } catch (e) {
      debugPrint('❌ [DataTransferStore] DB を置き換えられませんでした（読み込む前のままです）: $e');
      return TransferDbWriteResult.failed;
    }
  }

  /// prefs を書く（null は remove）。1 つでも書けなければ、控えに戻す
  Future<TransferPrefsWriteResult> writePrefs(
    Map<String, Object?> values,
    TransferPrefsBackup backup,
  ) async {
    final SharedPreferences prefs;
    try {
      prefs = await _prefs();
    } catch (e) {
      // 何も書いていないので、読み込む前のまま
      debugPrint('❌ [DataTransferStore] SharedPreferences を開けませんでした: $e');
      return TransferPrefsWriteResult.failedRestored;
    }

    for (final pref in transferPrefs) {
      if (!await _write(prefs, pref.key, values[pref.key])) {
        debugPrint('⚠️ [DataTransferStore] 設定を書けなかったため、読み込む前の値に戻します: ${pref.key}');
        return await _restore(prefs, backup)
            ? TransferPrefsWriteResult.failedRestored
            : TransferPrefsWriteResult.failedNotRestored;
      }
    }
    debugPrint('✅ [DataTransferStore] 設定を書きました');
    return TransferPrefsWriteResult.written;
  }

  /// 控えに戻す。すべて戻せたら true（1 つ失敗しても、ほかのキーは戻しにいく）
  Future<bool> _restore(SharedPreferences prefs, TransferPrefsBackup backup) async {
    var restored = true;
    for (final pref in transferPrefs) {
      if (!await _write(prefs, pref.key, backup.values[pref.key])) {
        restored = false;
        debugPrint('❌ [DataTransferStore] 設定を読み込む前の値に戻せませんでした: ${pref.key}');
      }
    }
    return restored;
  }

  /// 1 つのキーを書く（null は remove）。書けたら true。false・例外・知らない型は false
  static Future<bool> _write(SharedPreferences prefs, String key, Object? value) async {
    try {
      return switch (value) {
        null => await prefs.remove(key),
        bool v => await prefs.setBool(key, v),
        int v => await prefs.setInt(key, v),
        String v => await prefs.setString(key, v),
        _ => false,
      };
    } catch (e) {
      debugPrint('❌ [DataTransferStore] 設定を書くときに失敗しました: $key: $e');
      return false;
    }
  }
}
