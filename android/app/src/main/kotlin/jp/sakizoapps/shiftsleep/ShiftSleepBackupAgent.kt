package jp.sakizoapps.shiftsleep

import android.app.backup.BackupAgent
import android.app.backup.BackupDataInput
import android.app.backup.BackupDataOutput
import android.content.Context
import android.os.ParcelFileDescriptor
import android.util.Log
import java.io.File

// N222 2/4: バックアップから戻ったことの目印
// Manifest の fullBackupOnly="true" で、バックアップと復元は自動バックアップ（除外ルールつき）のまま行う
// 復元が終わったら（onRestoreFinished）、no_backup に目印を書き、端末ごとの控えを空にする
// 片付けの残り（FlutterSharedPreferences のキー・進行中の記録・登録し直し）は、アプリを開いたときに Dart 側で行う
// 復元の間はアプリが制限されたモードで動くので、Flutter には頼らない。例外は外に出さず Log だけ
class ShiftSleepBackupAgent : BackupAgent() {
    companion object {
        private const val TAG = "ShiftSleepBackupAgent"

        // no_backup の中の目印のファイル名（no_backup はバックアップされない）
        private const val RESTORE_MARKER_NAME = "restored_from_backup"

        // 復元のあとに空にする端末ごとの控え（除外ルールと同じもの。古い版のバックアップから戻したときの保険）
        private val DEVICE_PREFS_TO_CLEAR = listOf(
            "shiftsleep_native_alarms",
            "scheduled_notifications",
            "flutter_local_notifications_plugin",
        )

        fun restoreMarkerFile(context: Context): File =
            File(context.noBackupFilesDir, RESTORE_MARKER_NAME)

        // 目印があるか（消さない）
        fun hasRestoreMarker(context: Context): Boolean = restoreMarkerFile(context).exists()

        // 目印を消す。戻り値 true=消せた・もともとない / false=消せなかった
        fun clearRestoreMarker(context: Context): Boolean {
            val file = restoreMarkerFile(context)
            return !file.exists() || file.delete()
        }
    }

    // fullBackupOnly="true" なので呼ばれない（キーと値のバックアップは使わない）
    override fun onBackup(
        oldState: ParcelFileDescriptor?,
        data: BackupDataOutput?,
        newState: ParcelFileDescriptor
    ) {
    }

    // fullBackupOnly="true" なので呼ばれない（キーと値のバックアップは使わない）
    override fun onRestore(
        data: BackupDataInput?,
        appVersionCode: Int,
        newState: ParcelFileDescriptor
    ) {
    }

    override fun onRestoreFinished() {
        // 目印をいちばん先に書く（このあとの片付けに失敗しても、Dart 側で戻ったと分かるように）
        try {
            restoreMarkerFile(this).writeText(System.currentTimeMillis().toString())
            Log.d(TAG, "📦 バックアップから戻ったので目印を書きました")
        } catch (e: Exception) {
            Log.e(TAG, "❌ 目印を書けませんでした: ${e.message}")
        }

        for (name in DEVICE_PREFS_TO_CLEAR) {
            try {
                val committed = getSharedPreferences(name, Context.MODE_PRIVATE).edit().clear().commit()
                Log.d(TAG, "🧹 端末ごとの控えを空にしました（$name, commit=$committed）")
            } catch (e: Exception) {
                Log.e(TAG, "❌ 端末ごとの控えを空にできませんでした（$name）: ${e.message}")
            }
        }
    }
}
