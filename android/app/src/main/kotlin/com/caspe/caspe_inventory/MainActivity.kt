package com.caspe.caspe_inventory

import android.app.Activity
import android.content.Intent
import android.net.Uri
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlin.concurrent.thread

/**
 * The app's only native code:
 * - "caspe/printer": the Bluetooth receipt printer (lib/data/printer.dart).
 * - "caspe/files": saves a backup to a place the user picks, a piece at a time,
 *   so years of data never have to fit in memory (lib/ui/widgets.dart).
 * - "caspe/update": installs app updates (lib/data/update_service.dart).
 */
class MainActivity : FlutterActivity() {
    private val printer by lazy { BluetoothPrinter(applicationContext) }
    private val updater by lazy { AppUpdater(applicationContext) }
    private var savePath: String? = null
    private var saveResult: MethodChannel.Result? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "caspe/printer").setMethodCallHandler { call, result ->
            when (call.method) {
                "state" -> printer.state(result)
                "paired" -> printer.paired(result)
                "print" -> {
                    val address = call.argument<String>("address")
                    val bytes = call.argument<ByteArray>("bytes")
                    if (address.isNullOrEmpty() || bytes == null) {
                        result.error("BAD_ARGS", "Printer address and receipt bytes are needed.", null)
                    } else {
                        printer.print(address, bytes, result)
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "caspe/files").setMethodCallHandler { call, result ->
            when (call.method) {
                "save" -> {
                    val path = call.argument<String>("path")
                    val name = call.argument<String>("name")
                    if (path == null || name == null || saveResult != null) {
                        result.error("BAD_ARGS", "A file to save is needed, one at a time.", null)
                    } else {
                        startSave(path, name, result)
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "caspe/update").setMethodCallHandler(::handleUpdate)
    }

    private fun handleUpdate(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "version" -> result.success(updater.version())
            "canInstall" -> result.success(updater.canInstall())
            "allowInstall" -> result.success(updater.openInstallSettings(this))
            "busy" -> {
                AppUpdater.busy = call.argument<Boolean>("busy") ?: false
                result.success(null)
            }
            "ready" -> {
                updater.setReady(call.argument<String>("path"), call.argument<Boolean>("auto") ?: false)
                result.success(null)
            }
            "takeProblem" -> result.success(updater.takeProblem())
            "install" -> {
                val path = call.argument<String>("path")
                if (path == null) {
                    result.error("BAD_ARGS", "The update file is needed.", null)
                } else {
                    thread {
                        val problem = updater.install(File(path), silent = false)
                        runOnUiThread {
                            if (problem == null) result.success(null) else result.error("INSTALL_FAILED", problem, null)
                        }
                    }
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun startSave(path: String, name: String, result: MethodChannel.Result) {
        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT)
            .addCategory(Intent.CATEGORY_OPENABLE)
            .setType("application/octet-stream")
            .putExtra(Intent.EXTRA_TITLE, name)
        savePath = path
        saveResult = result
        try {
            startActivityForResult(intent, SAVE_REQUEST)
        } catch (e: Exception) {
            savePath = null
            saveResult = null
            result.error("NO_PICKER", "This device has no screen for choosing where to save.", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != SAVE_REQUEST) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = saveResult
        val path = savePath
        saveResult = null
        savePath = null
        val uri: Uri? = data?.data
        if (result == null || path == null) return
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(false)
            return
        }
        thread {
            try {
                val out = contentResolver.openOutputStream(uri) ?: throw java.io.IOException("Could not open the chosen place.")
                out.use { o -> File(path).inputStream().use { it.copyTo(o) } }
                runOnUiThread { result.success(true) }
            } catch (e: Exception) {
                runOnUiThread { result.error("SAVE_FAILED", e.message ?: "The file could not be saved.", null) }
            }
        }
    }

    private companion object {
        const val SAVE_REQUEST = 48121
    }
}
