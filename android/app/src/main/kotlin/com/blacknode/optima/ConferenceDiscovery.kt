package com.blacknode.optima

import android.app.Activity
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address

@Suppress("DEPRECATION")
internal class ConferenceDiscovery(
    private val activity: Activity,
    private val channel: MethodChannel,
) {
    private val manager = activity.getSystemService(NsdManager::class.java)
    private var browser: NsdManager.DiscoveryListener? = null
    private var publisher: NsdManager.RegistrationListener? = null
    private var resolving = false
    private val pending = LinkedHashMap<String, NsdServiceInfo>()
    private val visible = mutableSetOf<String>()
    private var publishedName: String? = null

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "browse" -> browse()
                "stopBrowsing" -> stopBrowsing()
                "advertise" -> {
                    val name = call.argument<String>("name")
                    val port = call.argument<Int>("port")
                    require(name != null && name.startsWith(PREFIX) && port != null && port in 1..65535)
                    advertise(name, port)
                }
                "stopAdvertising" -> stopAdvertising()
                else -> { result.notImplemented(); return }
            }
            result.success(null)
        } catch (_: RuntimeException) {
            result.error("conferenceUnavailable", "Local conference discovery is unavailable.", null)
        }
    }

    private fun browse() {
        if (browser != null) return
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(serviceType: String) = Unit
            override fun onDiscoveryStopped(serviceType: String) = Unit
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) = activity.runOnUiThread {
                if (browser !== this) return@runOnUiThread
                stopBrowsing()
                channel.invokeMethod("discoveryFailed", "browse")
            }
            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) = Unit
            override fun onServiceFound(service: NsdServiceInfo) = activity.runOnUiThread {
                val name = service.serviceName
                if (browser !== this || !name.startsWith(PREFIX) || name == publishedName) return@runOnUiThread
                visible.add(name)
                pending[name] = service
                resolveNext()
            }
            override fun onServiceLost(service: NsdServiceInfo) = activity.runOnUiThread {
                if (browser !== this || !visible.remove(service.serviceName)) return@runOnUiThread
                pending.remove(service.serviceName)
                channel.invokeMethod("lost", service.serviceName)
            }
        }
        browser = listener
        try {
            manager.discoverServices(TYPE, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (error: RuntimeException) {
            browser = null
            throw error
        }
    }

    private fun resolveNext() {
        val owner = browser ?: return
        if (resolving) return
        val service = pending.entries.firstOrNull() ?: return
        val name = service.key
        pending.remove(name)
        resolving = true
        val listener = object : NsdManager.ResolveListener {
            override fun onResolveFailed(serviceInfo: NsdServiceInfo, errorCode: Int) = finish(null)

            override fun onServiceResolved(serviceInfo: NsdServiceInfo) = finish(serviceInfo)

            private fun finish(info: NsdServiceInfo?) = activity.runOnUiThread {
                resolving = false
                if (browser === owner && name in visible && info != null) {
                    val host = if (Build.VERSION.SDK_INT >= 34) {
                        info.hostAddresses.filterIsInstance<Inet4Address>().firstOrNull()
                    } else {
                        info.host as? Inet4Address
                    }
                    if (host != null) channel.invokeMethod("found", mapOf(
                        "name" to name, "host" to host.hostAddress, "port" to info.port,
                    ))
                }
                resolveNext()
            }
        }
        try {
            manager.resolveService(service.value, listener)
        } catch (_: RuntimeException) {
            resolving = false
            resolveNext()
        }
    }

    private fun advertise(name: String, port: Int) {
        stopAdvertising()
        val listener = object : NsdManager.RegistrationListener {
            override fun onRegistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) = activity.runOnUiThread {
                if (publisher !== this) return@runOnUiThread
                publisher = null
                publishedName = null
                channel.invokeMethod("discoveryFailed", "advertise")
            }
            override fun onUnregistrationFailed(serviceInfo: NsdServiceInfo, errorCode: Int) = Unit
            override fun onServiceRegistered(serviceInfo: NsdServiceInfo) = activity.runOnUiThread {
                if (publisher !== this) runCatching { manager.unregisterService(this) }
                else if (serviceInfo.serviceName != name) {
                    stopAdvertising()
                    channel.invokeMethod("discoveryFailed", "advertise")
                }
            }
            override fun onServiceUnregistered(serviceInfo: NsdServiceInfo) = Unit
        }
        publisher = listener
        publishedName = name
        val service = NsdServiceInfo().apply { serviceName = name; serviceType = TYPE; setPort(port) }
        try {
            manager.registerService(service, NsdManager.PROTOCOL_DNS_SD, listener)
        } catch (error: RuntimeException) {
            publisher = null
            publishedName = null
            throw error
        }
    }

    private fun stopBrowsing() {
        val listener = browser
        browser = null
        pending.clear()
        visible.clear()
        if (listener != null) runCatching { manager.stopServiceDiscovery(listener) }
    }

    private fun stopAdvertising() {
        val listener = publisher
        publisher = null
        publishedName = null
        if (listener != null) runCatching { manager.unregisterService(listener) }
    }

    fun stop() {
        stopAdvertising()
        stopBrowsing()
    }

    companion object {
        private const val TYPE = "_optimavoice._tcp."
        private const val PREFIX = "optima-"
    }
}
