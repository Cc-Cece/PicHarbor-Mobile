package com.cccece.picharbor

import android.content.Context
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.withTimeoutOrNull
import java.net.Inet4Address
import java.util.concurrent.Executors

data class LiveLinkDiscoveryMatch(
    val host: String,
    val port: Int,
    val fingerprint: String,
    val name: String
)

object LiveLinkDiscoveryParser {
    const val SERVICE_TYPE = "_picharbor._tcp."

    fun match(
        txt: Map<String, String>,
        expectedFingerprint: String,
        host: String,
        port: Int
    ): LiveLinkDiscoveryMatch? {
        val expected = expectedFingerprint.trim().lowercase()
        if (expected.length != 64 || !expected.matches(Regex("[0-9a-f]{64}"))) return null
        val fp = txt["fp"]?.trim()?.lowercase().orEmpty()
        if (fp != expected) return null
        val version = txt["v"]?.trim().orEmpty()
        if (version.isNotEmpty() && version != "1") return null
        val cleanedHost = host.trim().substringBefore('%')
        if (!LinkWire.ipv4(cleanedHost) || port !in 1..65535) return null
        val rawName = txt["name"]?.replace('\n', ' ')?.trim().orEmpty()
        val name = if (rawName.isEmpty()) cleanedHost else rawName.take(120)
        return LiveLinkDiscoveryMatch(cleanedHost, port, fp, name)
    }

    fun attributesToMap(attributes: Map<String, ByteArray?>?): Map<String, String> {
        if (attributes.isNullOrEmpty()) return emptyMap()
        val result = LinkedHashMap<String, String>(attributes.size)
        for ((key, value) in attributes) {
            result[key] = value?.toString(Charsets.UTF_8).orEmpty()
        }
        return result
    }
}

/** Discovers a paired PicHarbor desktop over mDNS/NSD (`_picharbor._tcp.`) by certificate fingerprint. */
object LiveLinkNsdDiscovery {
    suspend fun find(
        context: Context,
        expectedFingerprint: String,
        timeoutMs: Long = 4000L
    ): LiveLinkDiscoveryMatch? {
        val expected = expectedFingerprint.trim().lowercase()
        if (expected.length != 64 || !expected.matches(Regex("[0-9a-f]{64}"))) return null
        val nsd = context.applicationContext.getSystemService(Context.NSD_SERVICE) as? NsdManager ?: return null
        val wifi = context.applicationContext.getSystemService(Context.WIFI_SERVICE) as? WifiManager
        val multicastLock = runCatching {
            wifi?.createMulticastLock("picharbor.livelink.nsd")?.apply {
                setReferenceCounted(false)
                acquire()
            }
        }.getOrNull()

        val found = CompletableDeferred<LiveLinkDiscoveryMatch?>()
        val executor = Executors.newSingleThreadExecutor()
        val activeCallbacks = ArrayList<Any>()

        fun handleResolved(info: NsdServiceInfo) {
            val txt = LiveLinkDiscoveryParser.attributesToMap(info.attributes)
            val ipv4 = extractIpv4(info) ?: return
            val match = LiveLinkDiscoveryParser.match(txt, expected, ipv4, info.port) ?: return
            found.complete(match)
        }

        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(regType: String) {}
            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                if (found.isCompleted) return
                if (!serviceInfo.serviceType.contains("_picharbor._tcp", ignoreCase = true)) return
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                    val callback = object : NsdManager.ServiceInfoCallback {
                        override fun onServiceInfoCallbackRegistrationFailed(errorCode: Int) {}
                        override fun onServiceUpdated(resolved: NsdServiceInfo) {
                            handleResolved(resolved)
                        }
                        override fun onServiceLost() {}
                        override fun onServiceInfoCallbackUnregistered() {}
                    }
                    synchronized(activeCallbacks) { activeCallbacks.add(callback) }
                    runCatching { nsd.registerServiceInfoCallback(serviceInfo, executor, callback) }
                } else {
                    @Suppress("DEPRECATION")
                    runCatching {
                        nsd.resolveService(serviceInfo, object : NsdManager.ResolveListener {
                            override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) {}
                            override fun onServiceResolved(resolved: NsdServiceInfo) {
                                handleResolved(resolved)
                            }
                        })
                    }
                }
            }
            override fun onServiceLost(serviceInfo: NsdServiceInfo) {}
            override fun onDiscoveryStopped(serviceType: String) {}
            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) { found.complete(null) }
            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {}
        }

        return try {
            runCatching { nsd.discoverServices(LiveLinkDiscoveryParser.SERVICE_TYPE, NsdManager.PROTOCOL_DNS_SD, listener) }
                .onFailure { return null }
            withTimeoutOrNull(timeoutMs) { found.await() }
        } finally {
            runCatching { nsd.stopServiceDiscovery(listener) }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                synchronized(activeCallbacks) {
                    activeCallbacks.filterIsInstance<NsdManager.ServiceInfoCallback>().forEach { cb ->
                        runCatching { nsd.unregisterServiceInfoCallback(cb) }
                    }
                }
            }
            executor.shutdownNow()
            runCatching { if (multicastLock?.isHeld == true) multicastLock.release() }
        }
    }

    private fun extractIpv4(info: NsdServiceInfo): String? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            val addr = info.hostAddresses.firstOrNull { it is Inet4Address }?.hostAddress
            if (!addr.isNullOrBlank()) return addr
        }
        @Suppress("DEPRECATION")
        val legacy = info.host
        return if (legacy is Inet4Address) legacy.hostAddress else legacy?.hostAddress
    }
}
