package com.blacknode.optima

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.MediaRecorder
import android.net.Uri
import android.os.Build
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import java.util.Locale
import java.util.UUID
import java.util.concurrent.Executor

class ChatMediaProvider : FileProvider()

internal class ChatMedia(
    private val activity: Activity,
    private val worker: Executor,
    private val audioFinished: (String) -> Unit,
) {
    private data class Pick(val kind: String, val result: MethodChannel.Result)

    private val directory get() = File(activity.filesDir, "optima-chat")
    private var picking: Pick? = null
    private var microphone: MethodChannel.Result? = null
    private var recorder: MediaRecorder? = null
    private var recording: File? = null
    private var player: MediaPlayer? = null

    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "attachmentDirectory" -> result.success(directory.absolutePath)
            "pickAttachment" -> pick(call.arguments as? String, result)
            "discardAttachment" -> {
                resolve(call.arguments as? String)?.delete()
                result.success(null)
            }
            "openAttachment" -> open(call, result)
            "playAttachment" -> play(call.arguments as? String, result)
            "stopAudio" -> {
                stopPlayer()
                result.success(null)
            }
            "beginVoice" -> beginVoice(result)
            "finishVoice" -> finishVoice(call.arguments == true, result)
            else -> return false
        }
        return true
    }

    private fun pick(kind: String?, result: MethodChannel.Result) {
        val type = when (kind) {
            "file" -> "*/*"
            "image" -> "image/*"
            "audio" -> "audio/*"
            else -> return unavailable(result)
        }
        if (picking != null) return unavailable(result)
        picking = Pick(kind ?: return unavailable(result), result)
        try {
            @Suppress("DEPRECATION")
            activity.startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                this.type = type
            }, PICK_ATTACHMENT)
        } catch (_: ActivityNotFoundException) {
            picking = null
            unavailable(result)
        }
    }

    fun activityResult(request: Int, code: Int, uri: Uri?): Boolean {
        if (request != PICK_ATTACHMENT) return false
        val current = picking ?: return true
        picking = null
        if (code != Activity.RESULT_OK || uri == null) {
            current.result.success(null)
            return true
        }
        worker.execute {
            val attachment = runCatching { importFile(uri, current.kind) }.getOrNull()
            activity.runOnUiThread {
                if (!activity.isDestroyed) {
                    if (attachment == null) unavailable(current.result)
                    else current.result.success(attachment)
                } else if (attachment != null) {
                    resolve(attachment["storageKey"] as? String)?.delete()
                }
            }
        }
        return true
    }

    private fun importFile(uri: Uri, kind: String): Map<String, Any> {
        val resolver = activity.contentResolver
        val name = resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { document ->
                if (document.moveToFirst()) document.getString(0) else null
            }?.substringAfterLast('/')?.substringAfterLast('\\')?.take(200)
            ?.takeIf { it.isNotBlank() } ?: "attachment"
        val types = MimeTypeMap.getSingleton()
        val mimeType = resolver.getType(uri)?.takeUnless { it == "application/octet-stream" }
            ?: types.getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase(Locale.ROOT))
            ?: when (kind) {
                "image" -> "image/*"
                "audio" -> "audio/*"
                else -> "application/octet-stream"
            }
        val extension = types.getExtensionFromMimeType(mimeType)
            ?: name.substringAfterLast('.', "").lowercase(Locale.ROOT)
        val target = newFile(extension)
        try {
            val input = resolver.openInputStream(uri) ?: throw IOException("Document stream unavailable")
            input.use { source -> target.outputStream().use { sink -> source.copyTo(sink) } }
            return metadata(target, name, kind, mimeType)
        } catch (error: Exception) {
            target.delete()
            throw error
        }
    }

    private fun newFile(extension: String): File {
        if (!directory.isDirectory && !directory.mkdirs()) {
            throw IOException("Attachment directory unavailable")
        }
        val suffix = extension.takeIf { it.matches(Regex("[a-z0-9]{1,12}")) }
            ?.let { "." + it } ?: ""
        return File(directory, UUID.randomUUID().toString() + suffix)
    }

    private fun resolve(key: String?): File? {
        if (key == null || !key.matches(storageKey)) return null
        return File(directory, key)
    }

    private fun metadata(file: File, name: String, kind: String, mime: String): Map<String, Any> =
        mapOf(
            "storageKey" to file.name,
            "name" to name,
            "kind" to kind,
            "mimeType" to mime,
            "bytes" to file.length(),
        )

    private fun open(call: MethodCall, result: MethodChannel.Result) {
        val file = resolve(call.argument<String>("storageKey"))
        if (file == null || !file.isFile) return unavailable(result)
        try {
            val uri = FileProvider.getUriForFile(activity, activity.packageName + ".chatmedia", file)
            val view = Intent(Intent.ACTION_VIEW)
                .setDataAndType(uri, call.argument<String>("mimeType") ?: "application/octet-stream")
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                .apply { clipData = ClipData.newRawUri("attachment", uri) }
            activity.startActivity(Intent.createChooser(view, call.argument<String>("name")))
            result.success(null)
        } catch (_: Exception) {
            unavailable(result)
        }
    }

    private fun play(key: String?, result: MethodChannel.Result) {
        val file = resolve(key)
        if (file == null || !file.isFile) return unavailable(result)
        stopPlayer()
        val next = MediaPlayer()
        player = next
        try {
            next.setAudioAttributes(AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_MEDIA)
                .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                .build())
            next.setDataSource(file.absolutePath)
            next.setOnCompletionListener {
                if (player === next) {
                    stopPlayer()
                    audioFinished(file.name)
                }
            }
            next.setOnErrorListener { _, _, _ ->
                if (player === next) {
                    stopPlayer()
                    audioFinished(file.name)
                }
                true
            }
            next.prepare()
            next.start()
            result.success(null)
        } catch (_: Exception) {
            stopPlayer()
            unavailable(result)
        }
    }

    private fun stopPlayer() {
        player?.release()
        player = null
    }

    private fun beginVoice(result: MethodChannel.Result) {
        if (recorder != null || microphone != null) return recordingFailed(result)
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            startRecorder(result)
            return
        }
        microphone = result
        activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), MICROPHONE_PERMISSION)
    }

    fun permissionResult(code: Int): Boolean {
        if (code != MICROPHONE_PERMISSION) return false
        val result = microphone ?: return true
        microphone = null
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            startRecorder(result)
        } else {
            result.error("microphoneDenied", "Microphone access was denied.", null)
        }
        return true
    }

    private fun startRecorder(result: MethodChannel.Result) {
        stopPlayer()
        try {
            val target = newFile("m4a")
            recording = target
            @Suppress("DEPRECATION")
            val device = if (Build.VERSION.SDK_INT >= 31) MediaRecorder(activity) else MediaRecorder()
            recorder = device
            device.setAudioSource(MediaRecorder.AudioSource.MIC)
            device.setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            device.setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            device.setOutputFile(target.absolutePath)
            device.prepare()
            device.start()
            result.success(null)
        } catch (_: Exception) {
            discardRecording()
            recordingFailed(result)
        }
    }

    private fun finishVoice(keep: Boolean, result: MethodChannel.Result) {
        val device = recorder
        val target = recording
        recorder = null
        recording = null
        if (device == null || target == null) {
            if (keep) recordingFailed(result) else result.success(null)
            return
        }
        val stopped = runCatching { device.stop() }.isSuccess
        device.release()
        if (!keep) {
            target.delete()
            result.success(null)
        } else if (!stopped || target.length() == 0L) {
            target.delete()
            recordingFailed(result)
        } else {
            result.success(metadata(target, "voice.m4a", "voice", "audio/mp4"))
        }
    }

    private fun discardRecording() {
        recorder?.let {
            runCatching { it.stop() }
            it.release()
        }
        recorder = null
        recording?.delete()
        recording = null
    }

    fun stopSession() {
        stopPlayer()
        discardRecording()
    }

    private fun unavailable(result: MethodChannel.Result) =
        result.error("attachmentUnavailable", "Could not open the attachment.", null)

    private fun recordingFailed(result: MethodChannel.Result) =
        result.error("recordingFailed", "The recording could not be saved.", null)

    companion object {
        private const val PICK_ATTACHMENT = 204
        private const val MICROPHONE_PERMISSION = 205
        private val storageKey = Regex("[a-f0-9-]{36}(\\.[a-z0-9]{1,12})?")
    }
}
