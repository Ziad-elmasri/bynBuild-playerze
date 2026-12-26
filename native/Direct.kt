package com.ziadelmasri.playerze

import android.Manifest
import android.app.Activity
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiNetworkSpecifier
import android.net.wifi.p2p.WifiP2pManager
import android.os.Build
import android.os.Looper

/** Wi-Fi Direct: one phone makes a private network, the other joins it. No router, hotspot or internet needed. */
object Direct {
    private var manager: WifiP2pManager? = null
    private var channel: WifiP2pManager.Channel? = null
    private var callback: ConnectivityManager.NetworkCallback? = null

    fun permissions(): Array<String> =
        if (Build.VERSION.SDK_INT >= 33) arrayOf(Manifest.permission.NEARBY_WIFI_DEVICES, Manifest.permission.ACCESS_FINE_LOCATION)
        else arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)

    /** True when everything is allowed; otherwise asks and returns false. */
    fun allowed(activity: Activity): Boolean {
        val missing = permissions().filter { activity.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        if (missing.isEmpty()) return true
        activity.requestPermissions(missing.toTypedArray(), 77)
        return false
    }

    /** Makes the group and hands back its name and password. Blocks until ready, so call from a worker thread. */
    fun start(context: Context): Map<String, String> {
        stop()
        val m = context.getSystemService(Context.WIFI_P2P_SERVICE) as WifiP2pManager
        val c = m.initialize(context, Looper.getMainLooper(), null)
        manager = m
        channel = c
        val latch = java.util.concurrent.CountDownLatch(1)
        var failure: String? = null
        var ssid = ""
        var pass = ""
        fun finish() = latch.countDown()
        fun read() {
            m.requestGroupInfo(c) { g ->
                if (g != null) {
                    ssid = g.networkName ?: ""
                    pass = g.passphrase ?: ""
                } else failure = "No group"
                finish()
            }
        }
        @Suppress("MissingPermission")
        m.removeGroup(c, object : WifiP2pManager.ActionListener {
            override fun onSuccess() = create()
            override fun onFailure(reason: Int) = create()
            @Suppress("MissingPermission")
            fun create() {
                m.createGroup(c, object : WifiP2pManager.ActionListener {
                    override fun onSuccess() = read()
                    override fun onFailure(reason: Int) {
                        // Busy usually means a group already exists: read it.
                        if (reason == WifiP2pManager.BUSY) read() else { failure = "Wi-Fi Direct failed ($reason)"; finish() }
                    }
                })
            }
        })
        if (!latch.await(15, java.util.concurrent.TimeUnit.SECONDS)) throw IllegalStateException("Wi-Fi Direct timed out")
        failure?.let { throw IllegalStateException(it) }
        if (ssid.isEmpty() || pass.isEmpty()) throw IllegalStateException("Could not read the Wi-Fi Direct password")
        return mapOf("ssid" to ssid, "pass" to pass)
    }

    fun stop() {
        try {
            val m = manager
            val c = channel
            if (m != null && c != null) m.removeGroup(c, null)
        } catch (e: Exception) {
            // Nothing to remove.
        }
        manager = null
        channel = null
    }

    /** Joins the other phone's group and sends this app's traffic through it. Blocks until connected. */
    fun join(context: Context, ssid: String, pass: String): Boolean {
        leave(context)
        if (Build.VERSION.SDK_INT < 29) return false
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val spec = WifiNetworkSpecifier.Builder().setSsid(ssid).setWpa2Passphrase(pass).build()
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .setNetworkSpecifier(spec)
            .build()
        val latch = java.util.concurrent.CountDownLatch(1)
        var ok = false
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                cm.bindProcessToNetwork(network)
                ok = true
                latch.countDown()
            }

            override fun onUnavailable() = latch.countDown()
        }
        callback = cb
        cm.requestNetwork(request, cb, 30_000)
        latch.await(32, java.util.concurrent.TimeUnit.SECONDS)
        if (!ok) leave(context)
        return ok
    }

    fun leave(context: Context) {
        try {
            val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            cm.bindProcessToNetwork(null)
            callback?.let { cm.unregisterNetworkCallback(it) }
        } catch (e: Exception) {
            // Already left.
        }
        callback = null
    }
}
