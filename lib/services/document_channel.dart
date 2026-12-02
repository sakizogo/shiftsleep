// N209 3/5：記録の書き出し・読み込みの保存先（SAF。MainActivity の com.sakizoapps.shiftsleep/documents）
//
// - createDocument：保存先を選んでもらい、bytes を書く（ACTION_CREATE_DOCUMENT）
// - openDocument：ファイルを選んでもらい、中身を読む（ACTION_OPEN_DOCUMENT。maxBytes を超えたら tooLarge）
// - appVersion：versionName+versionCode（例 1.0.0+4）。読めなければ null
// - 結果は enum・クラスに写す。例外は外に出さない。例外の中身は debugPrint にだけ出す
// - channel は差し替えられる（テスト用）
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter/services.dart';
import 'package:shiftsleep/services/data_transfer_format.dart';

/// 保存先の channel
const MethodChannel documentMethodChannel = MethodChannel('com.sakizoapps.shiftsleep/documents');

/// 書き出しの結果
enum DocumentSaveOutcome {
  /// 書けた
  saved,

  /// 保存先の画面でキャンセルした
  cancelled,

  /// ほかの保存先・ファイルを選ぶ画面を開いている（二度押し）
  alreadyActive,

  /// 保存先は選んだが、書けなかった（途中のファイルは消しにいく）
  writeFailed,

  /// そのほかの失敗（画面を開けない・channel がないなど）
  failed,
}

/// 読み込みの結果の種類
enum DocumentOpenOutcome {
  /// 読めた（bytes に中身）
  opened,

  /// ファイルを選ぶ画面でキャンセルした
  cancelled,

  /// ファイルが大きすぎる
  tooLarge,

  /// ほかの保存先・ファイルを選ぶ画面を開いている（二度押し）
  alreadyActive,

  /// そのほかの失敗（読めない・画面を開けない・channel がないなど）
  failed,
}

/// 読み込みの結果（bytes は opened のときだけ）
class DocumentOpenResult {
  final DocumentOpenOutcome outcome;
  final Uint8List? bytes;

  const DocumentOpenResult._(this.outcome, [this.bytes]);

  const DocumentOpenResult.opened(Uint8List bytes) : this._(DocumentOpenOutcome.opened, bytes);

  static const cancelled = DocumentOpenResult._(DocumentOpenOutcome.cancelled);
  static const tooLarge = DocumentOpenResult._(DocumentOpenOutcome.tooLarge);
  static const alreadyActive = DocumentOpenResult._(DocumentOpenOutcome.alreadyActive);
  static const failed = DocumentOpenResult._(DocumentOpenOutcome.failed);
}

class DocumentChannel {
  final MethodChannel _channel;

  const DocumentChannel([this._channel = documentMethodChannel]);

  /// 保存先を選んでもらい、bytes を書く
  Future<DocumentSaveOutcome> createDocument({
    required String fileName,
    required String mimeType,
    required Uint8List bytes,
  }) async {
    try {
      final result = await _channel.invokeMethod<Object?>('createDocument', {
        'fileName': fileName,
        'mimeType': mimeType,
        'bytes': bytes,
      });
      final status = result is Map ? result['status'] : null;
      switch (status) {
        case 'saved':
          return DocumentSaveOutcome.saved;
        case 'cancelled':
          return DocumentSaveOutcome.cancelled;
        default:
          debugPrint('❌ [DocumentChannel] 書き出しの結果が読めません: $status');
          return DocumentSaveOutcome.failed;
      }
    } on PlatformException catch (e) {
      debugPrint('❌ [DocumentChannel] 書き出せませんでした: ${e.code}: ${e.message}');
      return switch (e.code) {
        'ALREADY_ACTIVE' => DocumentSaveOutcome.alreadyActive,
        'WRITE_FAILED' => DocumentSaveOutcome.writeFailed,
        _ => DocumentSaveOutcome.failed,
      };
    } catch (e) {
      debugPrint('❌ [DocumentChannel] 書き出せませんでした: $e');
      return DocumentSaveOutcome.failed;
    }
  }

  /// ファイルを選んでもらい、中身を読む（maxBytes を超えたら tooLarge）
  Future<DocumentOpenResult> openDocument({int maxBytes = transferMaxBytes}) async {
    try {
      final result = await _channel.invokeMethod<Object?>('openDocument', {'maxBytes': maxBytes});
      final status = result is Map ? result['status'] : null;
      switch (status) {
        case 'opened':
          final bytes = (result as Map)['bytes'];
          if (bytes is! Uint8List) {
            debugPrint('❌ [DocumentChannel] 読んだ中身がありません');
            return DocumentOpenResult.failed;
          }
          if (bytes.length > maxBytes) {
            debugPrint('⚠️ [DocumentChannel] ファイルが大きすぎます（${bytes.length} バイト）');
            return DocumentOpenResult.tooLarge;
          }
          return DocumentOpenResult.opened(bytes);
        case 'cancelled':
          return DocumentOpenResult.cancelled;
        default:
          debugPrint('❌ [DocumentChannel] 読み込みの結果が読めません: $status');
          return DocumentOpenResult.failed;
      }
    } on PlatformException catch (e) {
      debugPrint('❌ [DocumentChannel] ファイルを読めませんでした: ${e.code}: ${e.message}');
      return switch (e.code) {
        'TOO_LARGE' => DocumentOpenResult.tooLarge,
        'ALREADY_ACTIVE' => DocumentOpenResult.alreadyActive,
        _ => DocumentOpenResult.failed,
      };
    } catch (e) {
      debugPrint('❌ [DocumentChannel] ファイルを読めませんでした: $e');
      return DocumentOpenResult.failed;
    }
  }

  /// アプリのバージョン（versionName+versionCode）。読めなければ null
  Future<String?> appVersion() async {
    try {
      final version = await _channel.invokeMethod<Object?>('getAppVersion');
      if (version is String && version.isNotEmpty) return version;
      debugPrint('⚠️ [DocumentChannel] アプリのバージョンが読めません: $version');
      return null;
    } catch (e) {
      debugPrint('❌ [DocumentChannel] アプリのバージョンを読めませんでした: $e');
      return null;
    }
  }
}
