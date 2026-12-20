package com.blacknode.optima

import android.app.Activity
import android.content.Intent
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.concurrent.Executor

internal class BackupFiles(private val activity: Activity, private val executor: Executor) {
    private data class Request(val source: File?, val result: MethodChannel.Result)
    private val directory get() = File(activity.cacheDir, "optima-backup")
    private var pending: Request? = null

    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "backupDirectory" -> result.success(directory.absolutePath)
            "pickBackup", "saveBackup" -> launch(call, result)
            else -> return false
        }
        return true
    }

    private fun launch(call: MethodCall, result: MethodChannel.Result) {
        if (pending != null) return failure(result)
        val saving = call.method == "saveBackup"
        try {
            val source = if (saving) {
                val candidate = File(call.arguments as? String ?: return failure(result)).canonicalFile
                if (candidate.name != "Optima-backup.json" ||
                    candidate.parentFile?.parentFile != directory.canonicalFile ||
                    !candidate.isFile
                ) return failure(result)
                candidate
            } else null
            val intent = Intent(if (saving) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT)
                .addCategory(Intent.CATEGORY_OPENABLE)
                .setType(if (saving) "application/json" else "*/*")
            if (source != null) intent.putExtra(Intent.EXTRA_TITLE, source.name)
            pending = Request(source, result)
            activity.startActivityForResult(intent, PICK_BACKUP)
        } catch (_: Exception) {
            pending = null
            failure(result)
        }
    }

    fun activityResult(code: Int, outcome: Int, data: Intent?): Boolean {
        if (code != PICK_BACKUP) return false
        val request = pending ?: return true
        pending = null
        val uri = data?.data
        if (outcome != Activity.RESULT_OK || uri == null) {
            request.result.success(if (request.source == null) null else false)
            return true
        }
        executor.execute {
            var temporary: File? = null
            try {
                val resolver = activity.contentResolver
                val source = request.source
                val value: Any = if (source != null) {
                    val output = resolver.openOutputStream(uri, "wt") ?: throw IOException()
                    output.use { source.inputStream().use { input -> input.copyTo(it) } }
                    true
                } else {
                    directory.mkdirs()
                    val target = File.createTempFile("import-", ".json", directory)
                    temporary = target
                    val input = resolver.openInputStream(uri) ?: throw IOException()
                    input.use {
                        target.outputStream().use { output ->
                            val bytes = ByteArray(64 * 1024)
                            var total = 0
                            while (true) {
                                val count = input.read(bytes)
                                if (count < 0) break
                                total += count
                                if (total > LIMIT) throw TooLarge()
                                output.write(bytes, 0, count)
                            }
                        }
                    }
                    target.absolutePath
                }
                activity.runOnUiThread { request.result.success(value) }
            } catch (error: Exception) {
                temporary?.delete()
                activity.runOnUiThread {
                    if (error is TooLarge) request.result.error("backupTooLarge", null, null)
                    else failure(request.result)
                }
            }
        }
        return true
    }

    private fun failure(result: MethodChannel.Result) =
        result.error("backupIoFailed", "Could not read or save the Optima backup.", null)

    private class TooLarge : IOException()

    companion object {
        private const val PICK_BACKUP = 207
        private const val LIMIT = 64 * 1024 * 1024
    }
}
