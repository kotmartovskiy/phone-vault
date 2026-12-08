package com.kotmartovskiy.lan_discovery_agent

import android.content.Context
import android.os.BatteryManager
import android.os.Build
import android.os.Environment
import android.os.SystemClock
import android.os.StatFs
import androidx.work.CoroutineWorker
import androidx.work.WorkerParameters
import org.json.JSONObject
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.SocketTimeoutException
import java.net.URL
import java.net.HttpURLConnection
import java.nio.charset.StandardCharsets
import java.util.Collections
import java.util.UUID
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

class LanDiscoveryHeartbeatWorker(
    appContext: Context,
    params: WorkerParameters,
) : CoroutineWorker(appContext, params) {

    override suspend fun doWork(): Result = withContext(Dispatchers.IO) {
        val prefs = applicationContext.getSharedPreferences(
            LanDiscoveryAgent.PREFS_NAME, Context.MODE_PRIVATE
        )
        if (!prefs.getBoolean(LanDiscoveryAgent.KEY_ENABLED, false)) {
            return@withContext Result.success()
        }

        try {
            val uuid = prefs.getString(LanDiscoveryAgent.KEY_UUID, null)
                ?: UUID.randomUUID().toString().also {
                    prefs.edit().putString(LanDiscoveryAgent.KEY_UUID, it).apply()
                }
            val name = prefs.getString(LanDiscoveryAgent.KEY_NAME, Build.MODEL) ?: Build.MODEL
            val subnets = prefs.getStringSet(
                LanDiscoveryAgent.KEY_ALLOWED_SUBNETS, mutableSetOf("192.168.3.0/24")
            )?.toList().orEmpty()
            val localIp = findLocalIpv4(subnets)
            if (localIp.isNullOrBlank()) {
                prefs.edit()
                    .putLong("last_run_epoch", System.currentTimeMillis() / 1000)
                    .putString("last_status", "outside_home_lan")
                    .putString("last_ip", "")
                    .putInt("last_peer_count", 0)
                    .apply()
                return@withContext Result.success()
            }
            val peers = discoverPeers(uuid, name, localIp, subnets).toMutableSet()
            peers.addAll(prefs.getStringSet("known_peers", mutableSetOf()).orEmpty())
            peers.removeAll { !it.startsWith("http://") || !isPeerUrlAllowed(it, subnets) }

            val battery = batteryPercent(applicationContext)
            val freeStorage = freeStoragePercent()
            val warnings = mutableListOf<String>()
            if (battery != null && battery <= 15) warnings.add("battery_low")
            if (freeStorage != null && freeStorage <= 5.0) warnings.add("storage_low")

            val health = if (warnings.isEmpty()) "ok" else "warning"
            val summary = if (warnings.isEmpty()) {
                "Android battery and storage OK"
            } else {
                warnings.joinToString(", ")
            }
            val details = JSONObject()
            if (battery != null) details.put("battery_percent", battery)
            if (freeStorage != null) details.put("free_storage_percent", freeStorage)

            val heartbeat = JSONObject()
                .put("agent_uuid", uuid)
                .put("name", name)
                .put("hostname", Build.DEVICE)
                .put("device_type", "mobile")
                .put("platform", "Android ${Build.VERSION.RELEASE} (${Build.MODEL})")
                .put("agent_version", "0.1.3")
                .put("health_status", health)
                .put("health_summary", summary)
                .put("health_details", details)
                .put("ip", localIp)
                .put("mac", JSONObject.NULL)
                .put("coordinator_capable", false)
                .put("coordinator_priority", 40)
                .put("heartbeat_interval_sec", 900)
                .put("sent_at", System.currentTimeMillis() / 1000)

            var successfulPosts = 0
            var coordinatorName = ""
            for (peer in peers) {
                if (postHeartbeat(peer, heartbeat)) successfulPosts++
                if (coordinatorName.isBlank()) {
                    coordinatorName = readCoordinator(peer).orEmpty()
                }
            }

            val now = System.currentTimeMillis() / 1000
            prefs.edit()
                .putStringSet("known_peers", peers)
                .putLong("last_run_epoch", now)
                .putString("last_status", when {
                    successfulPosts > 0 && health == "warning" -> "warning"
                    successfulPosts > 0 -> "online"
                    else -> "no_peer"
                })
                .putString("last_ip", localIp)
                .putInt("last_peer_count", peers.size)
                .putString("last_coordinator", coordinatorName)
                .putString("last_error", "")
                .apply()
            Result.success()
        } catch (error: Exception) {
            prefs.edit()
                .putLong("last_run_epoch", System.currentTimeMillis() / 1000)
                .putString("last_status", "error")
                .putString("last_error", error.message?.take(240) ?: error.javaClass.simpleName)
                .apply()
            Result.retry()
        }
    }

    private fun discoverPeers(
        uuid: String,
        name: String,
        localIp: String,
        subnets: List<String>,
    ): Set<String> {
        val found = linkedSetOf<String>()
        val socket = DatagramSocket(null)
        try {
            socket.reuseAddress = true
            socket.broadcast = true
            socket.bind(
                if (localIp.isNotBlank()) {
                    InetSocketAddress(InetAddress.getByName(localIp), BEACON_PORT)
                } else {
                    InetSocketAddress(BEACON_PORT)
                }
            )
            socket.soTimeout = 750

            val beacon = JSONObject()
                .put("agent_uuid", uuid)
                .put("name", name)
                .put("port", API_PORT)
                .put("priority", 40)
                .put("coordinator_capable", false)
                .put("timestamp", System.currentTimeMillis() / 1000)
                .toString().toByteArray(StandardCharsets.UTF_8)
            socket.send(
                DatagramPacket(
                    beacon, beacon.size,
                    InetAddress.getByName(BROADCAST_ADDRESS), BEACON_PORT
                )
            )

            val deadline = SystemClock.elapsedRealtime() + DISCOVERY_WINDOW_MS
            while (SystemClock.elapsedRealtime() < deadline) {
                val packet = DatagramPacket(ByteArray(4096), 4096)
                try {
                    socket.receive(packet)
                } catch (_: SocketTimeoutException) {
                    continue
                }
                val sourceIp = packet.address.hostAddress ?: continue
                if (!isAllowedIp(sourceIp, subnets)) continue
                try {
                    val message = JSONObject(
                        String(packet.data, packet.offset, packet.length, StandardCharsets.UTF_8)
                    )
                    val peerUuid = message.optString("agent_uuid")
                    val capable = message.optBoolean("coordinator_capable", true)
                    val port = message.optInt("port", API_PORT)
                    if (peerUuid.isBlank() || peerUuid == uuid || !capable || port !in 1..65535) {
                        continue
                    }
                    found.add("http://$sourceIp:$port")
                } catch (_: Exception) {
                    // Ignore malformed LAN beacons.
                }
            }
        } catch (_: Exception) {
            // Saved peers remain usable if UDP broadcast is unavailable on this Android build.
        } finally {
            socket.close()
        }
        return found
    }

    private fun postHeartbeat(peer: String, payload: JSONObject): Boolean {
        var connection: HttpURLConnection? = null
        return try {
            connection = URL("$peer/v1/heartbeat").openConnection() as HttpURLConnection
            connection.requestMethod = "POST"
            connection.connectTimeout = 2500
            connection.readTimeout = 2500
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json; charset=utf-8")
            connection.setRequestProperty("Accept", "application/json")
            connection.outputStream.use {
                it.write(payload.toString().toByteArray(StandardCharsets.UTF_8))
            }
            connection.responseCode in 200..299
        } catch (_: Exception) {
            false
        } finally {
            connection?.disconnect()
        }
    }

    private fun readCoordinator(peer: String): String? {
        var connection: HttpURLConnection? = null
        return try {
            connection = URL("$peer/v1/health").openConnection() as HttpURLConnection
            connection.connectTimeout = 2000
            connection.readTimeout = 2000
            if (connection.responseCode != 200) return null
            val text = connection.inputStream.bufferedReader().use { it.readText() }
            JSONObject(text).optString("coordinator_name").takeIf { it.isNotBlank() }
        } catch (_: Exception) {
            null
        } finally {
            connection?.disconnect()
        }
    }

    private fun findLocalIpv4(subnets: List<String>): String? {
        return try {
            val interfaces = Collections.list(NetworkInterface.getNetworkInterfaces())
            for (network in interfaces) {
                if (!network.isUp || network.isLoopback || network.isVirtual) continue
                for (address in Collections.list(network.inetAddresses)) {
                    if (address is Inet4Address &&
                        !address.isLoopbackAddress &&
                        !address.isLinkLocalAddress &&
                        isAllowedIp(address.hostAddress ?: "", subnets)
                    ) {
                        return address.hostAddress
                    }
                }
            }
            null
        } catch (_: Exception) {
            null
        }
    }

    private fun isPeerUrlAllowed(url: String, subnets: List<String>): Boolean {
        return try {
            val host = URL(url).host
            isAllowedIp(host, subnets)
        } catch (_: Exception) {
            false
        }
    }

    private fun isAllowedIp(address: String, subnets: List<String>): Boolean {
        val bytes = try { InetAddress.getByName(address).address } catch (_: Exception) { return false }
        if (bytes.size != 4) return false
        val ip = bytes.fold(0L) { acc, byte -> (acc shl 8) or (byte.toLong() and 0xff) }
        return subnets.any { cidr ->
            try {
                val parts = cidr.split("/")
                val networkBytes = InetAddress.getByName(parts[0]).address
                if (networkBytes.size != 4) return@any false
                val prefix = parts.getOrNull(1)?.toIntOrNull() ?: 32
                if (prefix !in 0..32) return@any false
                val network = networkBytes.fold(0L) { acc, byte ->
                    (acc shl 8) or (byte.toLong() and 0xff)
                }
                val mask = if (prefix == 0) 0L else (0xffffffffL shl (32 - prefix)) and 0xffffffffL
                (ip and mask) == (network and mask)
            } catch (_: Exception) {
                false
            }
        }
    }

    private fun batteryPercent(context: Context): Int? {
        return try {
            val manager = context.getSystemService(Context.BATTERY_SERVICE) as BatteryManager
            manager.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY).takeIf { it in 0..100 }
        } catch (_: Exception) {
            null
        }
    }

    private fun freeStoragePercent(): Double? {
        return try {
            val stats = StatFs(Environment.getDataDirectory().absolutePath)
            if (stats.totalBytes <= 0) null
            else stats.availableBytes.toDouble() * 100.0 / stats.totalBytes.toDouble()
        } catch (_: Exception) {
            null
        }
    }

    companion object {
        private const val API_PORT = 8766
        private const val BEACON_PORT = 37654
        private const val BROADCAST_ADDRESS = "255.255.255.255"
        private const val DISCOVERY_WINDOW_MS = 10_000L
    }
}
