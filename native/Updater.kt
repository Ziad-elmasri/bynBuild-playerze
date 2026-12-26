package com.ziadelmasri.playerze

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.NetworkType
import androidx.work.PeriodicWorkRequest
import androidx.work.WorkManager
import androidx.work.Worker
import androidx.work.WorkerParameters
import org.json.JSONObject
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.TimeUnit

/** Installs a downloaded update and looks for new versions in the background. */
object Updater {
    const val ACTION_OPEN = "com.ziadelmasri.playerze.UPDATE"
    private const val WORK = "update-check"
    private const val CHANNEL = "updates"

    fun installedCode(context: Context): Long {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        return if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else @Suppress("DEPRECATION") info.versionCode.toLong()
    }

    fun canInstall(context: Context) = Build.VERSION.SDK_INT < 26 || context.packageManager.canRequestPackageInstalls()

    fun openInstallSettings(context: Context) {
        if (Build.VERSION.SDK_INT < 26) return
        context.startActivity(
            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}"))
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
    }

    /** "permission", "broken", "package", "older" or "started". Writing the file takes a moment: call off the main thread. */
    fun install(context: Context, path: String): String {
        if (!canInstall(context)) return "permission"
        val file = File(path)
        @Suppress("DEPRECATION")
        val apk = context.packageManager.getPackageArchiveInfo(path, 0) ?: return "broken"
        if (apk.packageName != context.packageName) return "package"
        val code = if (Build.VERSION.SDK_INT >= 28) apk.longVersionCode else @Suppress("DEPRECATION") apk.versionCode.toLong()
        if (code < installedCode(context)) return "older"
        val installer = context.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
        params.setAppPackageName(context.packageName)
        val id = installer.createSession(params)
        try {
            installer.openSession(id).use { session ->
                session.openWrite("base.apk", 0, file.length()).use { out ->
                    file.inputStream().use { it.copyTo(out, 1 shl 16) }
                    session.fsync(out)
                }
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or
                    (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
                val done = PendingIntent.getBroadcast(context, id, Intent(context, InstallReceiver::class.java), flags)
                session.commit(done.intentSender)
            }
        } catch (e: Exception) {
            installer.abandonSession(id)
            throw e
        }
        return "started"
    }

    // ---------- background check ----------

    private fun prefs(context: Context) = context.getSharedPreferences("updates", Context.MODE_PRIVATE)

    fun schedule(context: Context, repo: String, build: Long, enabled: Boolean, arabic: Boolean) {
        val manager = WorkManager.getInstance(context)
        if (!enabled || repo.isEmpty()) {
            manager.cancelUniqueWork(WORK)
            return
        }
        prefs(context).edit().putString("repo", repo).putLong("build", build).putBoolean("arabic", arabic).apply()
        val request = PeriodicWorkRequest.Builder(UpdateWorker::class.java, 12, TimeUnit.HOURS)
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .build()
        manager.enqueueUniquePeriodicWork(WORK, ExistingPeriodicWorkPolicy.UPDATE, request)
    }

    fun check(context: Context) {
        val p = prefs(context)
        val repo = p.getString("repo", "") ?: ""
        if (repo.isEmpty()) return
        val connection = URL("https://api.github.com/repos/$repo/releases/latest").openConnection() as HttpURLConnection
        try {
            connection.connectTimeout = 10_000
            connection.readTimeout = 10_000
            connection.setRequestProperty("Accept", "application/vnd.github+json")
            connection.setRequestProperty("User-Agent", "Playerze")
            if (connection.responseCode != 200) return
            val data = JSONObject(connection.inputStream.bufferedReader().use { it.readText() })
            val tag = data.optString("tag_name")
            val build = tag.substringAfterLast('-').toLongOrNull() ?: return
            if (build <= maxOf(p.getLong("build", 0), installedCode(context))) return
            if (build == p.getLong("notified", 0)) return
            val version = data.optString("name").substringAfterLast(" v", "")
            if (notify(context, version, p.getBoolean("arabic", true))) p.edit().putLong("notified", build).apply()
        } finally {
            connection.disconnect()
        }
    }

    private fun notify(context: Context, version: String, arabic: Boolean): Boolean {
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return false
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (Build.VERSION.SDK_INT >= 26) {
            val name = if (arabic) "التحديثات" else "Updates"
            manager.createNotificationChannel(NotificationChannel(CHANNEL, name, NotificationManager.IMPORTANCE_DEFAULT))
        }
        val open = PendingIntent.getActivity(
            context, 91,
            Intent(context, MainActivity::class.java).setAction(ACTION_OPEN)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, CHANNEL)
        else @Suppress("DEPRECATION") Notification.Builder(context)
        builder.setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setContentTitle(if (arabic) "تحديث جديد متاح (v$version)" else "New update available (v$version)")
            .setContentText(if (arabic) "اضغط للتحميل والتثبيت" else "Tap to download and install")
            .setContentIntent(open)
            .setAutoCancel(true)
        manager.notify(9100, builder.build())
        return true
    }
}

class UpdateWorker(context: Context, params: WorkerParameters) : Worker(context, params) {
    override fun doWork(): Result {
        try {
            Updater.check(applicationContext)
        } catch (e: Exception) {
            // No connection or a bad answer: the next round tries again.
        }
        return Result.success()
    }
}

/** Hears from Android how the install went. */
class InstallReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)
        if (status == PackageInstaller.STATUS_PENDING_USER_ACTION) {
            // Android's own "install this update?" screen.
            @Suppress("DEPRECATION")
            val confirm = intent.getParcelableExtra<Intent>(Intent.EXTRA_INTENT) ?: return
            try {
                context.startActivity(confirm.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
            } catch (e: Exception) {
                MainActivity.send("installStatus", mapOf("status" to 1, "message" to e.toString()))
            }
            return
        }
        val message = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: ""
        MainActivity.send("installStatus", mapOf("status" to status, "message" to message))
    }
}
