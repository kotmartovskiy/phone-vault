package com.kotmartovskiy.lan_discovery_agent

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.LinkProperties
import android.os.BatteryManager
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.os.StatFs
import java.net.HttpURLConnection
import java.net.Inet4Address
import java.net.URL
import org.json.JSONObject

class LanDiscoveryForegroundService : Service() {
    private lateinit var thread: HandlerThread
    private lateinit var handler: Handler
    private val intervalMs = 30_000L
    private var busy = false

    override fun onCreate() {
        super.onCreate()
        thread = HandlerThread("LanDiscoveryHeartbeat").also { it.start() }
        handler = Handler(thread.looper)
        createChannel()
        startForeground(NOTIFICATION_ID, buildNotification())
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        handler.removeCallbacks(tick)
        handler.post(tick)
        return START_STICKY
    }

    private val tick = object : Runnable {
        override fun run() {
            if (!getSharedPreferences(LanDiscoveryAgent.PREFS_NAME, MODE_PRIVATE)
                    .getBoolean(LanDiscoveryAgent.KEY_ENABLED, false)) {
                stopSelf()
                return
            }
            if (!busy) {
                busy = true
                Thread {
                    try { sendHeartbeat() }
                    finally {
                        busy = false
                        handler.postDelayed(this, intervalMs)
                    }
                }.start()
            } else handler.postDelayed(this, 5_000)
        }
    }

    private fun sendHeartbeat() {
        val prefs = getSharedPreferences(LanDiscoveryAgent.PREFS_NAME, MODE_PRIVATE)
        try {
            val subnets = prefs.getStringSet(LanDiscoveryAgent.KEY_ALLOWED_SUBNETS, setOf("192.168.3.0/24")) ?: emptySet()
            val cm = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
            val lan = findLanNetwork(cm, subnets)
            if (lan == null) {
                updateState("no_lan_network", "", 0, "No Wi-Fi route inside allowed LAN; VPN/default route not used")
                return
            }
            val localIp = lan.second
            val uuid = prefs.getString(LanDiscoveryAgent.KEY_UUID, "") ?: ""
            val name = prefs.getString(LanDiscoveryAgent.KEY_NAME, Build.MODEL) ?: Build.MODEL
            val battery = (getSystemService(Context.BATTERY_SERVICE) as BatteryManager)
                .getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY).takeIf { it in 0..100 }
            val stats = StatFs(Environment.getDataDirectory().absolutePath)
            val free = if (stats.totalBytes > 0) stats.availableBytes.toDouble() * 100.0 / stats.totalBytes else null
            val warnings = mutableListOf<String>()
            if (battery != null && battery <= 15) warnings.add("battery_low")
            if (free != null && free <= 5.0) warnings.add("storage_low")
            val details = JSONObject()
            if (battery != null) details.put("battery_percent", battery)
            if (free != null) details.put("free_storage_percent", free)
            val payload = JSONObject()
                .put("agent_uuid", uuid).put("name", name).put("hostname", Build.DEVICE)
                .put("device_type", "mobile").put("platform", "Android ${Build.VERSION.RELEASE} (${Build.MODEL})")
                .put("agent_version", "0.2.0")
                .put("health_status", if (warnings.isEmpty()) "ok" else "warning")
                .put("health_summary", if (warnings.isEmpty()) "Android battery and storage OK" else warnings.joinToString(", "))
                .put("health_details", details).put("ip", localIp).put("mac", JSONObject.NULL)
                .put("coordinator_capable", false).put("coordinator_priority", 40)
                .put("heartbeat_interval_sec", 30).put("sent_at", System.currentTimeMillis() / 1000)
            val peers = prefs.getStringSet("known_peers", emptySet()) ?: emptySet()
            var ok = 0
            var coordinator = ""
            for (peer in peers) {
                val connection = lan.first.openConnection(URL("$peer/v1/heartbeat")) as HttpURLConnection
                try {
                    connection.requestMethod = "POST"
                    connection.connectTimeout = 2500
                    connection.readTimeout = 2500
                    connection.doOutput = true
                    connection.setRequestProperty("Content-Type", "application/json; charset=utf-8")
                    connection.outputStream.use { it.write(payload.toString().toByteArray(Charsets.UTF_8)) }
                    if (connection.responseCode in 200..299) {
                        ok++
                        if (coordinator.isBlank()) {
                            val health = lan.first.openConnection(URL("$peer/v1/health")) as HttpURLConnection
                            try {
                                if (health.responseCode == 200) coordinator =
                                    JSONObject(health.inputStream.bufferedReader().use { it.readText() })
                                        .optString("coordinator_name")
                            } finally { health.disconnect() }
                        }
                    }
                } finally { connection.disconnect() }
            }
            updateState(if (ok > 0 && warnings.isNotEmpty()) "warning" else if (ok > 0) "online" else "no_peer",
                localIp, peers.size, if (ok > 0) "" else "No configured LAN coordinator accepted heartbeat", coordinator)
        } catch (e: Exception) {
            updateState("error", "", 0, e.message ?: e.javaClass.simpleName)
        }
    }

    private fun findLanNetwork(cm: ConnectivityManager, subnets: Set<String>): Pair<Network, String>? {
        for (network in cm.allNetworks) {
            val caps = cm.getNetworkCapabilities(network) ?: continue
            if (!caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) continue
            val links: LinkProperties = cm.getLinkProperties(network) ?: continue
            for (link in links.linkAddresses) {
                val address = link.address
                if (address is Inet4Address && !address.isLoopbackAddress) {
                    val ip = address.hostAddress ?: continue
                    if (isAllowed(ip, subnets)) return Pair(network, ip)
                }
            }
        }
        return null
    }

    private fun isAllowed(address: String, subnets: Set<String>): Boolean {
        val bytes = try { java.net.InetAddress.getByName(address).address } catch (_: Exception) { return false }
        if (bytes.size != 4) return false
        val ip = bytes.fold(0L) { a, b -> (a shl 8) or (b.toLong() and 255) }
        return subnets.any { cidr ->
            try {
                val p = cidr.split("/")
                val n = java.net.InetAddress.getByName(p[0]).address
                val prefix = p.getOrNull(1)?.toIntOrNull() ?: 32
                if (n.size != 4 || prefix !in 0..32) false else {
                    val net = n.fold(0L) { a, b -> (a shl 8) or (b.toLong() and 255) }
                    val mask = if (prefix == 0) 0L else (0xffffffffL shl (32-prefix)) and 0xffffffffL
                    (ip and mask) == (net and mask)
                }
            } catch (_: Exception) { false }
        }
    }

    private fun updateState(status: String, ip: String, peerCount: Int, error: String, coordinator: String = "") {
        getSharedPreferences(LanDiscoveryAgent.PREFS_NAME, MODE_PRIVATE).edit()
            .putLong("last_run_epoch", System.currentTimeMillis() / 1000)
            .putString("last_status", status).putString("last_ip", ip)
            .putInt("last_peer_count", peerCount).putString("last_coordinator", coordinator)
            .putString("last_error", error.take(240)).apply()
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT >= 26) {
            val channel = NotificationChannel(CHANNEL_ID, "LAN Discovery monitoring",
                NotificationManager.IMPORTANCE_MIN)
            (getSystemService(NOTIFICATION_SERVICE) as NotificationManager).createNotificationChannel(channel)
        }
    }

    private fun buildNotification(): Notification {
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, CHANNEL_ID)
            else Notification.Builder(this)
        return builder.setContentTitle("LAN Discovery")
            .setContentText("Local network monitoring is active")
            .setSmallIcon(android.R.drawable.stat_notify_sync_noanim)
            .setOngoing(true).build()
    }

    override fun onDestroy() {
        handler.removeCallbacksAndMessages(null)
        thread.quitSafely()
        super.onDestroy()
    }
    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        private const val CHANNEL_ID = "lan_discovery_agent"
        private const val NOTIFICATION_ID = 37654
    }
}
