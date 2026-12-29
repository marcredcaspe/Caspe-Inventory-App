package com.caspe.caspe_inventory

import android.app.Activity
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.net.Uri
import android.os.Build
import android.provider.Settings
import java.io.File
import kotlin.concurrent.thread

/**
 * Installs a new version of this app over itself. Android keeps the app's data, and
 * refuses any file that is not signed with the same key as the installed app.
 *
 * On Android 12 and newer the app may update itself with no tap. Older versions, and
 * any tablet that still wants a tap, show Android's own "Update this app?" screen.
 */
class AppUpdater(private val context: Context) {
    private val prefs = context.getSharedPreferences("caspe_update", Context.MODE_PRIVATE)

    @Suppress("DEPRECATION")
    private fun codeOf(info: android.content.pm.PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()

    private fun installedCode(): Long = codeOf(context.packageManager.getPackageInfo(context.packageName, 0))

    fun version(): Map<String, Any?> {
        val info = context.packageManager.getPackageInfo(context.packageName, 0)
        return mapOf("code" to codeOf(info), "name" to info.versionName)
    }

    /** Whether the user has allowed this app to install updates (Android asks once). */
    fun canInstall(): Boolean = Build.VERSION.SDK_INT < 26 || context.packageManager.canRequestPackageInstalls()

    fun openInstallSettings(activity: Activity): Boolean {
        if (Build.VERSION.SDK_INT < 26) return true
        return try {
            activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:${context.packageName}")))
            true
        } catch (e: Exception) {
            false
        }
    }

    /** Remembers a downloaded update, and when [auto] is on, installs it once the tablet is idle. */
    fun setReady(path: String?, auto: Boolean) {
        prefs.edit().putString("path", path).apply()
        val jobs = context.getSystemService(Context.JOB_SCHEDULER_SERVICE) as JobScheduler
        if (path == null || !auto || Build.VERSION.SDK_INT < 31) {
            jobs.cancel(JOB_ID)
            return
        }
        jobs.schedule(
            JobInfo.Builder(JOB_ID, ComponentName(context, UpdateJob::class.java))
                .setRequiresDeviceIdle(true)
                .build(),
        )
    }

    /** Runs from [UpdateJob]. Does nothing while a sale is being rung up. */
    fun installWhileIdle() {
        val path = prefs.getString("path", null) ?: return
        if (busy || !canInstall()) return
        install(File(path), silent = true)
    }

    /** Hands the file to Android. Returns a problem in plain words, or null when it was accepted. */
    fun install(file: File, silent: Boolean): String? {
        val manager = context.packageManager
        val update = manager.getPackageArchiveInfo(file.path, 0) ?: return "The update file is damaged. It will be downloaded again."
        if (update.packageName != context.packageName) return "That file is not a Caspe Inventory update."
        if (codeOf(update) <= installedCode()) return "This version is already installed."

        val installer = manager.packageInstaller
        var sessionId = -1
        return try {
            val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL)
            params.setAppPackageName(context.packageName)
            params.setSize(file.length())
            if (Build.VERSION.SDK_INT >= 31) {
                params.setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
            }
            sessionId = installer.createSession(params)
            installer.openSession(sessionId).use { session ->
                session.openWrite("caspe-inventory", 0, file.length()).use { out ->
                    file.inputStream().use { it.copyTo(out) }
                    session.fsync(out)
                }
                val answer = Intent(context, UpdateReceiver::class.java).putExtra(UpdateReceiver.SILENT, silent)
                val flags = PendingIntent.FLAG_UPDATE_CURRENT or (if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0)
                session.commit(PendingIntent.getBroadcast(context, sessionId, answer, flags).intentSender)
            }
            null
        } catch (e: Exception) {
            if (sessionId >= 0) runCatching { installer.abandonSession(sessionId) }
            "The update could not be installed: ${e.message ?: e.javaClass.simpleName}"
        }
    }

    fun saveProblem(text: String) = prefs.edit().putString("problem", text).apply()

    /** The last install problem, shown once. */
    fun takeProblem(): String? {
        val text = prefs.getString("problem", null)
        if (text != null) prefs.edit().remove("problem").apply()
        return text
    }

    companion object {
        private const val JOB_ID = 7301

        /** True while there is something in the cart. */
        @Volatile
        var busy = false
    }
}

/** Android's answer to an install: ask the user, done, or failed. */
class UpdateReceiver : BroadcastReceiver() {
    @Suppress("DEPRECATION")
    override fun onReceive(context: Context, intent: Intent) {
        val updater = AppUpdater(context.applicationContext)
        val silent = intent.getBooleanExtra(SILENT, false)
        val sessionId = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
        when (intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
            PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                if (silent) {
                    // Android wants a tap. Nobody is there, so leave it for "Update now" on Home.
                    runCatching { context.packageManager.packageInstaller.abandonSession(sessionId) }
                } else {
                    val ask: Intent? = intent.getParcelableExtra(Intent.EXTRA_INTENT)
                    if (ask != null) context.startActivity(ask.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                }
            }
            PackageInstaller.STATUS_SUCCESS -> updater.setReady(null, false)
            PackageInstaller.STATUS_FAILURE_ABORTED -> Unit // the user tapped Cancel
            PackageInstaller.STATUS_FAILURE_CONFLICT ->
                updater.saveProblem("Android refused the update because it was signed with a different key. Do not uninstall the app: that deletes the store's data.")
            PackageInstaller.STATUS_FAILURE_STORAGE ->
                updater.saveProblem("There is not enough free space on the tablet for the update.")
            PackageInstaller.STATUS_FAILURE_BLOCKED ->
                updater.saveProblem("Android blocked the update. Check that the app is registered with Google, then try again.")
            else ->
                updater.saveProblem("The update did not install: ${intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE) ?: "unknown reason"}")
        }
    }

    companion object {
        const val SILENT = "silent"
    }
}

/** Android starts this when the tablet has been unused for a while, such as after closing. */
class UpdateJob : JobService() {
    override fun onStartJob(params: JobParameters): Boolean {
        thread {
            runCatching { AppUpdater(applicationContext).installWhileIdle() }
            jobFinished(params, false)
        }
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean = true
}
