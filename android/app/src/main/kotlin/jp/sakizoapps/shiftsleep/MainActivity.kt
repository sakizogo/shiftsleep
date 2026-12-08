package jp.sakizoapps.shiftsleep
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.app.Activity
import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import android.util.Log
import java.io.ByteArrayOutputStream
import java.io.IOException
import jp.sakizoapps.shiftsleep.AlarmReceiver  // ← 🆕 追加

class MainActivity: FlutterActivity() {
    private val CHANNEL = "com.sakizoapps.shiftsleep/alarm"

    // N209 3/5: 記録の書き出し・読み込みの保存先（SAF）
    private val DOCUMENT_CHANNEL = "com.sakizoapps.shiftsleep/documents"

    // N209 3/5: 保存先の画面の結果を待っている呼び出し（1 つだけ。Activity が作り直されると null になる）
    private var pendingDocumentResult: MethodChannel.Result? = null
    private var pendingWriteBytes: ByteArray? = null
    private var pendingMaxBytes: Long = 0L

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        createNotificationChannel()

        // N209 3/5: 記録の書き出し・読み込み（createDocument・openDocument・getAppVersion）
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DOCUMENT_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "createDocument" -> {
                    val fileName = call.argument<String>("fileName")
                    val mimeType = call.argument<String>("mimeType")
                    val bytes = call.argument<ByteArray>("bytes")
                    if (fileName == null || mimeType == null || bytes == null) {
                        result.error("BAD_ARGS", "fileName・mimeType・bytes が必要です", null)
                        return@setMethodCallHandler
                    }
                    if (pendingDocumentResult != null) {
                        result.error("ALREADY_ACTIVE", "保存先の画面を開いています", null)
                        return@setMethodCallHandler
                    }
                    val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = mimeType
                        putExtra(Intent.EXTRA_TITLE, fileName)
                    }
                    pendingWriteBytes = bytes
                    startDocumentActivity(intent, REQUEST_CREATE_DOCUMENT, result)
                }
                "openDocument" -> {
                    val maxBytes = call.argument<Number>("maxBytes")?.toLong()
                    if (maxBytes == null || maxBytes <= 0L) {
                        result.error("BAD_ARGS", "maxBytes が必要です", null)
                        return@setMethodCallHandler
                    }
                    if (pendingDocumentResult != null) {
                        result.error("ALREADY_ACTIVE", "ファイルを選ぶ画面を開いています", null)
                        return@setMethodCallHandler
                    }
                    val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                        addCategory(Intent.CATEGORY_OPENABLE)
                        type = "*/*"
                        // Drive やダウンロードでは .json が octet-stream として扱われることがある
                        putExtra(Intent.EXTRA_MIME_TYPES, arrayOf("application/json", "text/plain", "application/octet-stream"))
                    }
                    pendingMaxBytes = maxBytes
                    startDocumentActivity(intent, REQUEST_OPEN_DOCUMENT, result)
                }
                "getAppVersion" -> {
                    try {
                        result.success(appVersion())
                    } catch (e: Exception) {
                        Log.e("MainActivity", "❌ アプリのバージョンを読めませんでした: ${e.message}")
                        result.error("VERSION_FAILED", "アプリのバージョンを読めませんでした", e.message)
                    }
                }
                else -> result.notImplemented()
            }
        }
        
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "scheduleAlarmWithAlarmManager" -> {
                    val timestampMs = call.argument<Long>("timestampMs") ?: 0L
                    val alarmId = call.argument<Int>("alarmId") ?: 0
                    val title = call.argument<String>("title") ?: "Alarm"
                    val body = call.argument<String>("body") ?: ""
                    val selectedAlarmSound = call.argument<String>("selectedAlarmSound") ?: "default"
                    
                    // ✅ Step1-B: 過去時刻は登録しない（setExactAndAllowWhileIdle は過去時刻だと即時発火する）
                    // ※ 同じ alarmId の既存予約はキャンセルしない（他の呼び出し元の有効な予約を守るため）
                    val now = System.currentTimeMillis()
                    if (timestampMs <= now) {
                        Log.w("MainActivity", "⏭️ 過去時刻のため登録スキップ（ID: $alarmId, time=$timestampMs, now=$now）")
                        result.error("PAST_TIME", "過去時刻のためアラームを登録しません", alarmId)
                        return@setMethodCallHandler
                    }

                    // ✅ Step2-1: 登録結果に応じて戻り値を分ける（null=成功 / それ以外=エラーコード）
                    val errorCode = scheduleAlarmWithAlarmManager(timestampMs, alarmId, title, body, selectedAlarmSound)
                    if (errorCode == null) {
                        result.success("AlarmManager スケジュール成功")
                    } else {
                        result.error(errorCode, "AlarmManager スケジュール失敗", alarmId)
                    }
                }
                "cancelAlarmWithAlarmManager" -> {
                    val alarmId = call.argument<Int>("alarmId") ?: 0
                    // ✅ Step1-A: 取消結果に応じて戻り値を分ける（null=例外）
                    when (cancelAlarmWithAlarmManager(alarmId)) {
                        true -> result.success("AlarmManager キャンセル成功")
                        false -> result.success("AlarmManager キャンセル対象なし")
                        null -> result.error("CANCEL_FAILED", "AlarmManager キャンセル失敗", alarmId)
                    }
                }
                "cancelAllAlarms" -> {
                    // N181: アラームを OFF にしたときに、控えにある予約をまとめて取り消す（件数の Map を返す）
                    try {
                        result.success(AlarmScheduler.cancelAll(this))
                    } catch (e: Exception) {
                        Log.e("MainActivity", "❌ 控えの予約のまとめての取り消しエラー: ${e.message}")
                        result.error("CANCEL_ALL_FAILED", "控えの予約をまとめて取り消せませんでした", e.message)
                    }
                }
                "listSavedAlarmIds" -> {
                    // N257 2/5: 控えにある予約の ID の一覧を返す（reschedule で古い pre を取り消すため）
                    try {
                        result.success(AlarmScheduler.savedAlarmIds(this))
                    } catch (e: Exception) {
                        Log.e("MainActivity", "❌ 控えの予約の一覧を読めませんでした: ${e.message}")
                        result.error("LIST_SAVED_FAILED", "控えの予約の一覧を読めませんでした", e.message)
                    }
                }
                "restoreAlarms" -> {
                    // N126: アプリを開いたときに控えから登録し直す（件数の Map を返す）
                    try {
                        result.success(AlarmScheduler.restoreAll(this))
                    } catch (e: Exception) {
                        Log.e("MainActivity", "❌ 控えからの登録し直しエラー: ${e.message}")
                        result.error("RESTORE_FAILED", "控えからの登録し直しに失敗", e.message)
                    }
                }
                "takeRestoreMarker" -> {
                    // N222 2/4: バックアップから戻った目印があるか（消さない。消すのは clearRestoreMarker）
                    try {
                        result.success(ShiftSleepBackupAgent.hasRestoreMarker(this))
                    } catch (e: Exception) {
                        Log.e("MainActivity", "❌ 復元の目印を確かめられませんでした: ${e.message}")
                        result.error("MARKER_READ_FAILED", "復元の目印を確かめられませんでした", e.message)
                    }
                }
                "clearRestoreMarker" -> {
                    // N222 2/4: 復元の目印を消す（true=消せた・もともとない / false=消せなかった）
                    try {
                        result.success(ShiftSleepBackupAgent.clearRestoreMarker(this))
                    } catch (e: Exception) {
                        Log.e("MainActivity", "❌ 復元の目印を消せませんでした: ${e.message}")
                        result.error("MARKER_CLEAR_FAILED", "復元の目印を消せませんでした", e.message)
                    }
                }
                "stopAlarm" -> {
                    // N129 2/2: 止められなかったら Dart に伝える（ホームの［止める］で ⚠️ を出すため）
                    if (stopAlarm()) {
                        result.success("アラーム停止")
                    } else {
                        result.error("STOP_FAILED", "アラームを止められませんでした", null)
                    }
                }
                "isAlarmSoundPlaying" -> {
                    // N129 2/2: サービスと予備の経路（AlarmReceiver の MediaPlayer）のどちらかで鳴っていれば true
                    result.success(AlarmSoundService.isSoundPlaying || AlarmReceiver.isAlarmPlaying)
                }
                else -> result.notImplemented()
            }
        }
    }

    // N209 3/5: 保存先・ファイルを選ぶ画面を開く。開けなければ待っている呼び出しを片付けて NO_PICKER
    private fun startDocumentActivity(intent: Intent, requestCode: Int, result: MethodChannel.Result) {
        pendingDocumentResult = result
        try {
            startActivityForResult(intent, requestCode)
        } catch (e: ActivityNotFoundException) {
            clearPendingDocument()
            Log.e("MainActivity", "❌ 保存先の画面を開けませんでした: ${e.message}")
            result.error("NO_PICKER", "保存先の画面を開けませんでした", e.message)
        }
    }

    private fun clearPendingDocument() {
        pendingDocumentResult = null
        pendingWriteBytes = null
        pendingMaxBytes = 0L
    }

    // N209 3/5: 保存先の画面の結果。super を先に呼ぶ（プラグインに渡すため）。ここで使う requestCode だけ処理する
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != REQUEST_CREATE_DOCUMENT && requestCode != REQUEST_OPEN_DOCUMENT) return

        val result = pendingDocumentResult
        val bytes = pendingWriteBytes
        val maxBytes = pendingMaxBytes
        clearPendingDocument()
        if (result == null) {
            // Activity が作り直されて、待っている呼び出しがない（Dart の側も新しくなっている）
            Log.w("MainActivity", "⚠️ 保存先の画面の結果を受け取る呼び出しがないため読み飛ばします（requestCode=$requestCode）")
            // 書き出しの結果なら、保存先に空のファイルができている。0 バイトのときだけ消す（別のスレッドで）
            // 同じ名前の既存のファイル（上書き）の URI が返ることがあるので、大きさが 0 でない・分からないときは消さない
            val orphanUri = data?.data
            if (requestCode == REQUEST_CREATE_DOCUMENT && resultCode == Activity.RESULT_OK && orphanUri != null) {
                Thread {
                    try {
                        val size = contentResolver.query(orphanUri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                            if (cursor.moveToFirst() && !cursor.isNull(0)) cursor.getLong(0) else null
                        }
                        if (size == 0L) {
                            val deleted = DocumentsContract.deleteDocument(contentResolver, orphanUri)
                            Log.w("MainActivity", "🗑️ 受け取る呼び出しのない書き出しの空のファイルを消しました（deleted=$deleted）")
                        } else {
                            Log.w("MainActivity", "⚠️ 受け取る呼び出しのない書き出しのファイルは、大きさが 0 ではない・分からないため消しません（size=$size）")
                        }
                    } catch (e: Exception) {
                        Log.w("MainActivity", "⚠️ 受け取る呼び出しのない書き出しのファイルを調べられなかったため消しません: ${e.message}")
                    }
                }.start()
            }
            return
        }
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(mapOf("status" to "cancelled"))
            return
        }
        if (requestCode == REQUEST_CREATE_DOCUMENT) {
            if (bytes == null) {
                result.error("WRITE_FAILED", "書き出す中身がありません", null)
                return
            }
            Thread { writeDocument(uri, bytes, result) }.start()
        } else {
            Thread { readDocument(uri, maxBytes, result) }.start()
        }
    }

    // N209 3/5: 別のスレッドで書く。書けなければ途中のファイルを消して WRITE_FAILED（結果は UI スレッドで返す）
    private fun writeDocument(uri: Uri, bytes: ByteArray, result: MethodChannel.Result) {
        try {
            val stream = try {
                contentResolver.openOutputStream(uri, "wt")
            } catch (e: Exception) {
                Log.w("MainActivity", "⚠️ \"wt\" で開けなかったため \"w\" で開きます: ${e.message}")
                null
            } ?: contentResolver.openOutputStream(uri, "w") ?: throw IOException("openOutputStream が null")
            stream.use {
                it.write(bytes)
                it.flush()
            }
            Log.d("MainActivity", "✅ 記録を書き出しました（${bytes.size} バイト）")
            runOnUiThread { result.success(mapOf("status" to "saved")) }
        } catch (e: Exception) {
            Log.e("MainActivity", "❌ 記録を書き出せませんでした: ${e.message}")
            try {
                DocumentsContract.deleteDocument(contentResolver, uri)
            } catch (deleteError: Exception) {
                Log.e("MainActivity", "❌ 途中まで書いたファイルを消せませんでした: ${deleteError.message}")
            }
            runOnUiThread { result.error("WRITE_FAILED", "記録を書き出せませんでした", e.message) }
        }
    }

    // N209 3/5: 別のスレッドで読む。maxBytes を超えたら TOO_LARGE（大きさが分からなければ読みながら数える）
    private fun readDocument(uri: Uri, maxBytes: Long, result: MethodChannel.Result) {
        try {
            val size = contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst() && !cursor.isNull(0)) cursor.getLong(0) else null
            }
            if (size != null && size > maxBytes) {
                Log.w("MainActivity", "⚠️ ファイルが大きすぎます（$size バイト）")
                runOnUiThread { result.error("TOO_LARGE", "ファイルが大きすぎます", size) }
                return
            }
            val out = ByteArrayOutputStream()
            var tooLarge = false
            val input = contentResolver.openInputStream(uri) ?: throw IOException("openInputStream が null")
            input.use { stream ->
                val buffer = ByteArray(64 * 1024)
                var total = 0L
                while (true) {
                    val read = stream.read(buffer)
                    if (read < 0) break
                    total += read
                    if (total > maxBytes) {
                        tooLarge = true
                        break
                    }
                    out.write(buffer, 0, read)
                }
            }
            if (tooLarge) {
                Log.w("MainActivity", "⚠️ ファイルが大きすぎます（読みながら $maxBytes バイトを超えました）")
                runOnUiThread { result.error("TOO_LARGE", "ファイルが大きすぎます", null) }
                return
            }
            val bytes = out.toByteArray()
            Log.d("MainActivity", "✅ ファイルを読みました（${bytes.size} バイト）")
            runOnUiThread { result.success(mapOf("status" to "opened", "bytes" to bytes)) }
        } catch (e: Exception) {
            Log.e("MainActivity", "❌ ファイルを読めませんでした: ${e.message}")
            runOnUiThread { result.error("READ_FAILED", "ファイルを読めませんでした", e.message) }
        }
    }

    // N209 3/5: versionName+versionCode（例 1.0.0+4）
    @Suppress("DEPRECATION")
    private fun appVersion(): String {
        val info = packageManager.getPackageInfo(packageName, 0)
        val code = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else info.versionCode.toLong()
        return "${info.versionName}+$code"
    }

    companion object {
        // N209 3/5: 保存先の画面の requestCode（プラグインとぶつからない値）
        private const val REQUEST_CREATE_DOCUMENT = 0x5A01
        private const val REQUEST_OPEN_DOCUMENT = 0x5A02
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val name = "アラーム"
            val descriptionText = "シフト睡眠アプリのアラーム通知"
            val importance = android.app.NotificationManager.IMPORTANCE_HIGH
            val channel = android.app.NotificationChannel("alarm_channel", name, importance).apply {
                description = descriptionText
                enableVibration(true)
                setShowBadge(true)
            }
            val notificationManager: android.app.NotificationManager =
                getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
            notificationManager.createNotificationChannel(channel)
            Log.d("MainActivity", "✅ Notification Channel 作成完了（alarm_channel）")
        }
    }

    // ✅ Step2-1: 戻り値 null=登録成功 / "EXACT_ALARM_DENIED"=権限なし / "SCHEDULE_FAILED"=その他の失敗
    private fun scheduleAlarmWithAlarmManager(
        timestampMs: Long,
        alarmId: Int,
        title: String,
        body: String,
        selectedAlarmSound: String
    ): String? {
        // ✅ H2 Step 3: 予約の保存（登録と保存は AlarmScheduler に移動）
        return AlarmScheduler.schedule(this, timestampMs, alarmId, title, body, selectedAlarmSound)
    }

    // ✅ Step1-A: 戻り値 true=取消成功 / false=対象なし / null=例外
    private fun cancelAlarmWithAlarmManager(alarmId: Int): Boolean? {
        // ✅ H2 Step 3: 予約の保存（取消と保存分の削除は AlarmScheduler に移動）
        return AlarmScheduler.cancel(this, alarmId)
    }

    // N129 2/2: 戻り値 true=止めた / false=鳴っている音を止められなかったかもしれない
    private fun stopAlarm(): Boolean {
        Log.d("MainActivity", "🔴 stopAlarm 呼び出し")
        var stopped = true

        // N29: フォアグラウンドサービスで鳴っている音を止める
        // N129 2/2 D1: 予備の MediaPlayer の例外で届かなくならないよう、先に行う
        try {
            stopService(Intent(this, AlarmSoundService::class.java))
        } catch (e: Exception) {
            stopped = false
            Log.e("MainActivity", "❌ サービスの停止エラー: ${e.message}")
        }
        // N141: 止めたあとに見張りの予約で鳴り直さないように取り消す（失敗してもログだけ。戻り値は変えない）
        AlarmScheduler.cancelWatchdog(this)

        // 🆕 companion object の変数に直接アクセス
        // N129 2/2 D1: prepare() に失敗した MediaPlayer が残っていると stop() は例外になる。
        // 鳴っていなければ失敗にせず、次に止めるときに同じ例外が出ないよう必ず片付ける
        val wasPlaying = AlarmReceiver.isAlarmPlaying
        try {
            AlarmReceiver.isAlarmPlaying = false
            AlarmReceiver.alarmHandler?.removeCallbacksAndMessages(null)
            AlarmReceiver.alarmHandler = null
            try {
                AlarmReceiver.mediaPlayer?.stop()
            } finally {
                AlarmReceiver.mediaPlayer?.release()
                AlarmReceiver.mediaPlayer = null
            }
        } catch (e: Exception) {
            if (wasPlaying) stopped = false
            Log.e("MainActivity", "❌ 予備の MediaPlayer の停止エラー: ${e.message}")
        }
        // N134: 予備の経路の WakeLock とバイブも手放す（失敗してもログだけ。戻り値は変えない）
        AlarmReceiver.releaseFallbackResources(this)

        // N6: 音を止めたら、残っているアラーム通知（alarm_channel）もすべて消す
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val nm = getSystemService(NotificationManager::class.java)
                nm?.activeNotifications
                    ?.filter { it.notification.channelId == "alarm_channel" }
                    ?.forEach { nm?.cancel(it.tag, it.id) }
            }
        } catch (e: Exception) {
            Log.e("MainActivity", "❌ 通知の削除エラー: ${e.message}")
        }

        Log.d("MainActivity", if (stopped) "✅ アラーム停止完了" else "⚠️ アラームを止められませんでした")
        return stopped
    }
}