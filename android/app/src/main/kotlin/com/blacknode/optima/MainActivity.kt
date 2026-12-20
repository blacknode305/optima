package com.blacknode.optima

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ActivityNotFoundException
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Build
import android.os.SystemClock
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import kotlin.math.roundToInt

class MainActivity : FlutterActivity() {
    private lateinit var deviceChannel: MethodChannel
    private lateinit var chatMedia: ChatMedia
    private lateinit var backups: BackupFiles
    private lateinit var liveVoice: LiveVoiceAudio
    private lateinit var conferenceDiscovery: ConferenceDiscovery
    private val photoExecutor = Executors.newSingleThreadExecutor()
    private var photoResult: MethodChannel.Result? = null
    private var notificationResult: MethodChannel.Result? = null
    private var locationResult: MethodChannel.Result? = null
    private var pendingProfile: String? = null

    private val notifications: NotificationManager
        get() = getSystemService(NotificationManager::class.java)

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        pendingProfile = takeProfile(intent)
        deviceChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.blacknode.optima/device",
        )
        chatMedia = ChatMedia(this, photoExecutor) { storageKey ->
            deviceChannel.invokeMethod("audioFinished", storageKey)
        }
        backups = BackupFiles(this, photoExecutor)
        val voiceChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.blacknode.optima/live-voice",
        )
        liveVoice = LiveVoiceAudio(this) { frame -> voiceChannel.invokeMethod("pcm", frame) }
        voiceChannel.setMethodCallHandler(liveVoice::handle)
        val conferenceChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.blacknode.optima/conference-discovery",
        )
        conferenceDiscovery = ConferenceDiscovery(this, conferenceChannel)
        conferenceChannel.setMethodCallHandler(conferenceDiscovery::handle)
        deviceChannel.setMethodCallHandler { call, result ->
            when (call.method) {
                "readState" -> result.success(
                    getSharedPreferences(STATE, MODE_PRIVATE).getString("json", null),
                )
                "writeState" -> {
                    val saved = getSharedPreferences(STATE, MODE_PRIVATE)
                        .edit().putString("json", call.arguments as String).commit()
                    if (saved) result.success(null)
                    else result.error("saveFailed", "Could not save application state.", null)
                }
                "pickPhoto" -> pickPhoto(result)
                "openWhatsApp" -> result.success(openWhatsApp(call.arguments as? String))
                "notificationsEnabled" -> result.success(notificationsAllowed())
                "requestNotifications" -> requestMessagePermission(result)
                "locationEnabled" -> result.success(isDriver(call.arguments) && locationAllowed())
                "requestLocation" -> {
                    if (isDriver(call.arguments)) requestLocationPermission(result)
                    else result.error("deviceUnavailable", "Location is available to drivers.", null)
                }
                "notifyMessages" -> result.success(notifyMessages(
                    call.argument<String>("profile") ?: "",
                    call.argument<String>("title") ?: "",
                    call.argument<String>("message") ?: "",
                    call.argument<Int>("count") ?: 0,
                ))
                "syncStockReminder" -> {
                    StockReminder.sync(this, call.argument<String>("title").orEmpty(), call.argument<String>("message").orEmpty())
                    result.success(null)
                }
                "clearNotifications" -> {
                    notifications.cancel(MESSAGE_NOTIFICATION)
                    result.success(null)
                }
                "pendingProfile" -> {
                    result.success(pendingProfile)
                    pendingProfile = null
                }
                else -> if (!backups.handle(call, result) && !chatMedia.handle(call, result)) result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val profile = takeProfile(intent) ?: return
        if (::deviceChannel.isInitialized) deviceChannel.invokeMethod("openChats", profile)
        else pendingProfile = profile
    }

    private fun takeProfile(intent: Intent?): String? {
        val profile = intent?.getStringExtra(PROFILE_EXTRA)
        intent?.removeExtra(PROFILE_EXTRA)
        return profile?.takeIf { it in profiles }
    }

    private fun openWhatsApp(value: String?): Boolean {
        val link = value?.let(Uri::parse) ?: return false
        val host = link.host ?: return false
        if (link.scheme != "https" || host !in whatsappHosts ||
            (link.port != -1 && link.port != 443) || link.userInfo != null
        ) return false
        return try {
            startActivity(Intent(Intent.ACTION_VIEW, link))
            true
        } catch (_: ActivityNotFoundException) {
            false
        } catch (_: SecurityException) {
            false
        }
    }

    private fun pickPhoto(result: MethodChannel.Result) {
        if (photoResult != null) {
            result.error("invalidPhoto", "A photo picker is already open.", null)
            return
        }
        photoResult = result
        try {
            startActivityForResult(Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "image/*"
            }, PICK_PHOTO)
        } catch (_: ActivityNotFoundException) {
            photoResult = null
            result.error("invalidPhoto", "The device has no photo picker.", null)
        }
    }

    @Deprecated("Required by FlutterActivity for the system document picker result")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (::backups.isInitialized && backups.activityResult(requestCode, resultCode, data)) return
        if (::chatMedia.isInitialized && chatMedia.activityResult(requestCode, resultCode, data?.data)) return
        if (requestCode != PICK_PHOTO) return
        val result = photoResult ?: return
        photoResult = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        photoExecutor.execute {
            val thumbnail = runCatching { makeThumbnail(uri) }.getOrNull()
            runOnUiThread {
                if (isDestroyed) return@runOnUiThread
                if (thumbnail == null) result.error("invalidPhoto", "Could not decode the photo.", null)
                else result.success(thumbnail)
            }
        }
    }

    private fun makeThumbnail(uri: Uri): ByteArray {
        val source = ImageDecoder.createSource(contentResolver, uri)
        val bitmap = ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
            val scale = minOf(1.0, 512.0 / maxOf(info.size.width, info.size.height))
            decoder.setTargetSize(
                (info.size.width * scale).roundToInt().coerceAtLeast(1),
                (info.size.height * scale).roundToInt().coerceAtLeast(1),
            )
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
        }
        val side = minOf(bitmap.width, bitmap.height)
        val square = Bitmap.createBitmap(bitmap, (bitmap.width - side) / 2, (bitmap.height - side) / 2, side, side)
        val thumbnail = Bitmap.createScaledBitmap(square, 192, 192, true)
        return ByteArrayOutputStream().use { stream ->
            check(thumbnail.compress(Bitmap.CompressFormat.JPEG, 84, stream))
            stream.toByteArray()
        }
    }

    private fun notificationsAllowed(): Boolean {
        return notifications.areNotificationsEnabled() &&
            notifications.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE
    }

    private fun requestMessagePermission(result: MethodChannel.Result) {
        if (notificationsAllowed()) {
            openNotificationSettings()
            result.success(true)
            return
        }
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED &&
            !getSharedPreferences(STATE, MODE_PRIVATE).getBoolean("notificationsRequested", false)
        ) {
            notificationResult = result
            getSharedPreferences(STATE, MODE_PRIVATE).edit()
                .putBoolean("notificationsRequested", true).apply()
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), NOTIFICATIONS_PERMISSION)
        } else {
            openNotificationSettings()
            result.success(false)
        }
    }

    private fun openNotificationSettings() {
        startActivity(Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS)
            .putExtra(Settings.EXTRA_APP_PACKAGE, packageName))
    }

    private fun locationAllowed(): Boolean =
        checkSelfPermission(Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
            checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED

    private fun isDriver(value: Any?): Boolean = value is String && value in drivers

    private fun requestLocationPermission(result: MethodChannel.Result) {
        val allowed = locationAllowed()
        val preferences = getSharedPreferences(STATE, MODE_PRIVATE)
        val asked = preferences.getBoolean("locationRequested", false)
        if (allowed || (asked && !shouldShowRequestPermissionRationale(Manifest.permission.ACCESS_COARSE_LOCATION))) {
            startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                .setData(Uri.fromParts("package", packageName, null)))
            result.success(allowed)
            return
        }
        locationResult = result
        preferences.edit().putBoolean("locationRequested", true).apply()
        requestPermissions(
            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION),
            LOCATION_PERMISSION,
        )
    }

    @Deprecated("Required by FlutterActivity for system permission results")
    override fun onRequestPermissionsResult(code: Int, permissions: Array<out String>, result: IntArray) {
        super.onRequestPermissionsResult(code, permissions, result)
        if (::liveVoice.isInitialized && liveVoice.permissionResult(code)) return
        if (::chatMedia.isInitialized && chatMedia.permissionResult(code)) return
        if (code == NOTIFICATIONS_PERMISSION) {
            notificationResult?.success(notificationsAllowed())
            notificationResult = null
        }
        if (code == LOCATION_PERMISSION) {
            locationResult?.success(locationAllowed())
            locationResult = null
        }
    }

    private fun notifyMessages(profile: String, title: String, message: String, count: Int): Boolean {
        if (!notificationsAllowed() || profile !in profiles || count <= 0) return false
        notifications.createNotificationChannel(NotificationChannel(
            CHANNEL, getString(R.string.management_channel), NotificationManager.IMPORTANCE_DEFAULT,
        ))
        val open = Intent(this, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra(PROFILE_EXTRA, profile)
        val pending = PendingIntent.getActivity(
            this, 0, open, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = Notification.Builder(this, CHANNEL)
            .setSmallIcon(R.drawable.om_notification)
            .setContentTitle(title)
            .setContentText(message)
            .setStyle(Notification.BigTextStyle().bigText(message))
            .setContentIntent(pending)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setNumber(count)
            .build()
        return try {
            notifications.notify(MESSAGE_NOTIFICATION, notification)
            true
        } catch (_: SecurityException) {
            false
        }
    }

    override fun onStop() {
        if (::conferenceDiscovery.isInitialized) conferenceDiscovery.stop()
        if (::liveVoice.isInitialized) liveVoice.stop()
        if (::chatMedia.isInitialized) chatMedia.stopSession()
        super.onStop()
    }

    override fun onDestroy() {
        if (::conferenceDiscovery.isInitialized) conferenceDiscovery.stop()
        photoExecutor.shutdownNow()
        super.onDestroy()
    }

    companion object {
        private val whatsappHosts = setOf(
            "wa.me", "api.whatsapp.com", "chat.whatsapp.com", "www.whatsapp.com", "whatsapp.com", "web.whatsapp.com",
        )
        private const val STATE = "optima-flutter-v1"
        private const val CHANNEL = "management_messages"
        private const val PROFILE_EXTRA = "optima_chat_profile"
        private const val MESSAGE_NOTIFICATION = 200
        private const val PICK_PHOTO = 201
        private const val NOTIFICATIONS_PERMISSION = 202
        private const val LOCATION_PERMISSION = 203
        private val drivers = setOf("driver", "driver2")
        private val profiles = drivers + setOf(
            "supply", "supplyNurkena", "supplyGornyak", "supplyPrishakhtinsk", "supplySaran",
            "logistics", "development", "loader", "loader2", "loader3", "loader4", "loader5", "loader6",
        )
    }
}

class StockReminder : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            ACTION -> post(context)
            Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED -> schedule(context)
        }
    }

    companion object {
        private const val ACTION = "com.blacknode.optima.STOCK_REMINDER"
        private const val CHANNEL = "stock_reminders"
        private const val PREFS = "optima-stock-reminder"
        private const val ID = 204

        private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

        private fun alarmIntent(context: Context, existing: Boolean) = PendingIntent.getBroadcast(
            context, ID, Intent(context, StockReminder::class.java).setAction(ACTION),
            PendingIntent.FLAG_IMMUTABLE or
                if (existing) PendingIntent.FLAG_NO_CREATE else PendingIntent.FLAG_UPDATE_CURRENT,
        )

        fun sync(context: Context, title: String, message: String) {
            val manager = context.getSystemService(NotificationManager::class.java)
            val previous = prefs(context).getString("message", null)
            if (message.isBlank()) {
                prefs(context).edit().clear().apply()
                alarmIntent(context, true)?.let { pending ->
                    context.getSystemService(AlarmManager::class.java).cancel(pending)
                    pending.cancel()
                }
                manager.cancel(ID)
                return
            }
            prefs(context).edit().putString("title", title).putString("message", message).apply()
            if (previous != null && previous != message) manager.cancel(ID)
            if (alarmIntent(context, true) == null) schedule(context)
        }

        private fun schedule(context: Context) {
            if (prefs(context).getString("message", null).isNullOrBlank()) return
            val pending = alarmIntent(context, false) ?: return
            context.getSystemService(AlarmManager::class.java).setInexactRepeating(
                AlarmManager.ELAPSED_REALTIME_WAKEUP,
                SystemClock.elapsedRealtime() + AlarmManager.INTERVAL_HOUR,
                AlarmManager.INTERVAL_HOUR,
                pending,
            )
        }

        private fun post(context: Context) {
            val data = prefs(context)
            val message = data.getString("message", null)?.takeIf { it.isNotBlank() } ?: return
            val title = data.getString("title", "Optima") ?: "Optima"
            val manager = context.getSystemService(NotificationManager::class.java)
            if (!manager.areNotificationsEnabled()) return
            manager.createNotificationChannel(NotificationChannel(CHANNEL, title, NotificationManager.IMPORTANCE_DEFAULT))
            val open = PendingIntent.getActivity(
                context, ID, Intent(context, MainActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            val notice = Notification.Builder(context, CHANNEL)
                .setSmallIcon(R.drawable.om_notification)
                .setContentTitle(title)
                .setContentText(message.lineSequence().first())
                .setStyle(Notification.BigTextStyle().bigText(message))
                .setCategory(Notification.CATEGORY_REMINDER)
                .setVisibility(Notification.VISIBILITY_PRIVATE)
                .setContentIntent(open)
                .setAutoCancel(true)
                .build()
            try { manager.notify(ID, notice) } catch (_: SecurityException) { }
        }
    }
}

