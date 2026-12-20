package com.blacknode.optima

import android.Manifest
import android.app.Activity
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTrack
import android.media.MediaRecorder
import android.media.audiofx.AcousticEchoCanceler
import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.ArrayBlockingQueue

internal class LiveVoiceAudio(
    private val activity: Activity,
    private val onFrame: (ByteArray) -> Unit,
) {
    private val route = activity.getSystemService(AudioManager::class.java)
    private var previousMode = AudioManager.MODE_NORMAL
    @Suppress("DEPRECATION")
    private var previousSpeaker = false
    @Volatile private var output: AudioTrack? = null
    @Volatile private var input: AudioRecord? = null
    private var echo: AcousticEchoCanceler? = null
    private var pendingMic: MethodChannel.Result? = null

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "start" -> guarded(result) { startOutput() }
            "play" -> {
                val frame = call.arguments as? ByteArray
                if (frame != null && frame.size == FRAME_BYTES && output != null) {
                    if (!playback.offer(frame)) {
                        playback.poll()
                        playback.offer(frame)
                    }
                }
                result.success(null)
            }
            "microphone" -> if (call.arguments == true) microphone(result)
                else guarded(result) { stopInput() }
            "stop" -> guarded(result) { stop() }
            else -> result.notImplemented()
        }
    }

    private val playback = ArrayBlockingQueue<ByteArray>(8)
    private var playbackThread: Thread? = null

    private fun guarded(result: MethodChannel.Result, operation: () -> Unit) {
        try {
            operation()
            result.success(null)
        } catch (_: Exception) {
            result.error("voiceAudioUnavailable", "Live voice audio is unavailable.", null)
        }
    }

    @Suppress("DEPRECATION")
    private fun startOutput() {
        stop()
        previousMode = route.mode
        previousSpeaker = route.isSpeakerphoneOn
        val minimum = AudioTrack.getMinBufferSize(RATE, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT)
        check(minimum > 0)
        val track = AudioTrack.Builder()
            .setAudioAttributes(AudioAttributes.Builder()
                .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                .build())
            .setAudioFormat(AudioFormat.Builder()
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                .setSampleRate(RATE)
                .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                .build())
            .setBufferSizeInBytes(maxOf(minimum, FRAME_BYTES * 4))
            .setTransferMode(AudioTrack.MODE_STREAM)
            .build()
        output = track
        try {
            check(track.state == AudioTrack.STATE_INITIALIZED)
            route.mode = AudioManager.MODE_IN_COMMUNICATION
            if (Build.VERSION.SDK_INT >= 31) {
                val active = route.communicationDevice
                if (active == null || active.type == AudioDeviceInfo.TYPE_BUILTIN_EARPIECE) {
                    route.availableCommunicationDevices.firstOrNull {
                        it.type == AudioDeviceInfo.TYPE_BUILTIN_SPEAKER
                    }?.let { runCatching { route.setCommunicationDevice(it) } }
                }
            } else {
                route.isSpeakerphoneOn = true
            }
            track.play()
            playbackThread = Thread({
                try {
                    while (output === track) {
                        val buffer = playback.take()
                        if (output === track) track.write(buffer, 0, buffer.size)
                    }
                } catch (_: InterruptedException) {
                } catch (_: IllegalStateException) {
                }
            }, "Optima voice playback").also { it.start() }
        } catch (error: Exception) {
            stop()
            throw error
        }
    }

    private fun microphone(result: MethodChannel.Result) {
        if (output == null || pendingMic != null) {
            result.error("voiceAudioUnavailable", "The voice channel is closed.", null)
            return
        }
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            guarded(result) { startInput() }
        } else {
            pendingMic = result
            activity.requestPermissions(arrayOf(Manifest.permission.RECORD_AUDIO), PERMISSION)
        }
    }

    fun permissionResult(code: Int): Boolean {
        if (code != PERMISSION) return false
        val result = pendingMic ?: return true
        pendingMic = null
        if (activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) {
            guarded(result) { startInput() }
        } else {
            result.error("microphoneDenied", "Microphone access was denied.", null)
        }
        return true
    }

    private fun startInput() {
        if (input != null) return
        check(output != null)
        check(activity.checkSelfPermission(Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED)
        val minimum = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        check(minimum > 0)
        val record = AudioRecord(
            MediaRecorder.AudioSource.VOICE_COMMUNICATION,
            RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT,
            maxOf(minimum, FRAME_BYTES * 4),
        )
        input = record
        try {
            check(record.state == AudioRecord.STATE_INITIALIZED)
            if (AcousticEchoCanceler.isAvailable()) {
                echo = runCatching { AcousticEchoCanceler.create(record.audioSessionId) }.getOrNull()
                runCatching { echo?.enabled = true }
            }
            record.startRecording()
            check(record.recordingState == AudioRecord.RECORDSTATE_RECORDING)
            Thread({
                var packet = ByteArray(FRAME_BYTES)
                var read = 0
                try {
                    while (input === record) {
                        val size = record.read(packet, read, packet.size - read)
                        if (size <= 0) break
                        read += size
                        if (read == FRAME_BYTES) {
                            val frame = packet
                            activity.runOnUiThread { if (input === record) onFrame(frame) }
                            packet = ByteArray(FRAME_BYTES)
                            read = 0
                        }
                    }
                } catch (_: IllegalStateException) {
                }
            }, "Optima voice microphone").start()
        } catch (error: Exception) {
            stopInput()
            throw error
        }
    }

    private fun stopInput() {
        val record = input
        input = null
        if (record != null) {
            runCatching { record.stop() }
            echo?.release()
            echo = null
            record.release()
        }
    }

    @Suppress("DEPRECATION")
    fun stop() {
        stopInput()
        val track = output
        output = null
        playbackThread?.interrupt()
        playbackThread = null
        playback.clear()
        if (track != null) {
            runCatching { track.stop() }
            track.release()
            if (Build.VERSION.SDK_INT >= 31) runCatching { route.clearCommunicationDevice() }
            else route.isSpeakerphoneOn = previousSpeaker
            route.mode = previousMode
        }
        pendingMic?.error("voiceAudioUnavailable", "The voice channel is closed.", null)
        pendingMic = null
    }

    companion object {
        private const val RATE = 16000
        private const val FRAME_BYTES = 640
        private const val PERMISSION = 206
    }
}
