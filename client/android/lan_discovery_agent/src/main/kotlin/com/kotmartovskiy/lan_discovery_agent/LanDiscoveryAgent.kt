package com.kotmartovskiy.lan_discovery_agent

import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.work.WorkManager
import java.net.URL
import java.util.UUID

object LanDiscoveryAgent {
    const val PREFS_NAME = "lan_discovery_agent"
    const val KEY_ENABLED = "enabled"
    const val KEY_UUID = "agent_uuid"
    const val KEY_NAME = "name"
    const val KEY_ALLOWED_SUBNETS = "allowed_subnets"

    private const val PERIODIC_WORK = "lan_discovery_agent_periodic"
    private const val INITIAL_WORK = "lan_discovery_agent_initial"

    fun ensureStarted(context: Context, name: String = Build.MODEL,
                      allowedSubnets: List<String> = listOf("192.168.3.0/24")) {
        val app = context.applicationContext
        val prefs = app.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.contains(KEY_ENABLED)) start(app, name, allowedSubnets)
        else if (prefs.getBoolean(KEY_ENABLED, false)) startService(app)
    }

    fun start(context: Context, name: String = Build.MODEL,
              allowedSubnets: List<String> = listOf("192.168.3.0/24")): Map<String, Any> {
        val app = context.applicationContext
        val prefs = app.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val uuid = prefs.getString(KEY_UUID, null) ?: UUID.randomUUID().toString()
        prefs.edit().putString(KEY_UUID, uuid)
            .putString(KEY_NAME, name.ifBlank { Build.MODEL })
            .putStringSet(KEY_ALLOWED_SUBNETS, allowedSubnets.toSet())
            .putInt("priority", 40).putBoolean(KEY_ENABLED, true).apply()
        startService(app)
        return status(app)
    }

    fun addPeer(context: Context, peerUrl: String): Map<String, Any> {
        val app = context.applicationContext
        val prefs = app.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val normalized = peerUrl.trim().trimEnd('/')
        require(normalized.startsWith("http://")) { "Only plain HTTP LAN peers are supported" }
        val host = URL(normalized).host
        require(isAllowedHost(host, prefs.getStringSet(KEY_ALLOWED_SUBNETS, setOf("192.168.3.0/24")) ?: emptySet())) {
            "Peer is outside the configured LAN subnet"
        }
        val peers = prefs.getStringSet("known_peers", emptySet())?.toMutableSet() ?: mutableSetOf()
        peers.add(normalized)
        prefs.edit().putStringSet("known_peers", peers).apply()
        if (prefs.getBoolean(KEY_ENABLED, false)) startService(app)
        return status(app)
    }

    fun stop(context: Context): Map<String, Any> {
        val app = context.applicationContext
        app.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit().putBoolean(KEY_ENABLED, false).apply()
        cancelLegacyWork(app)
        app.stopService(Intent(app, LanDiscoveryForegroundService::class.java))
        return status(app)
    }

    fun status(context: Context): Map<String, Any> {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        return mapOf(
            "enabled" to prefs.getBoolean(KEY_ENABLED, false),
            "agentUuid" to (prefs.getString(KEY_UUID, "") ?: ""),
            "name" to (prefs.getString(KEY_NAME, Build.MODEL) ?: Build.MODEL),
            "lastStatus" to (prefs.getString("last_status", "not_run") ?: "not_run"),
            "lastRunEpoch" to prefs.getLong("last_run_epoch", 0L),
            "lastIp" to (prefs.getString("last_ip", "") ?: ""),
            "peerCount" to prefs.getInt("last_peer_count", 0),
            "coordinatorName" to (prefs.getString("last_coordinator", "") ?: ""),
            "lastError" to (prefs.getString("last_error", "") ?: ""),
            "coordinatorCapable" to false,
            "heartbeatIntervalSec" to 30,
            "knownPeers" to (prefs.getStringSet("known_peers", emptySet())?.toList() ?: emptyList<String>())
        )
    }

    private fun startService(context: Context) {
        cancelLegacyWork(context)
        val intent = Intent(context, LanDiscoveryForegroundService::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(intent)
        else context.startService(intent)
    }

    private fun cancelLegacyWork(context: Context) {
        val manager = WorkManager.getInstance(context)
        manager.cancelUniqueWork(PERIODIC_WORK)
        manager.cancelUniqueWork(INITIAL_WORK)
    }

    private fun isAllowedHost(host: String, subnets: Set<String>): Boolean {
        return try {
            val ip = java.net.InetAddress.getByName(host).address
            if (ip.size != 4) return false
            val value = ip.fold(0L) { a, b -> (a shl 8) or (b.toLong() and 255) }
            subnets.any { cidr ->
                val p = cidr.split("/")
                val n = java.net.InetAddress.getByName(p[0]).address
                val prefix = p.getOrNull(1)?.toIntOrNull() ?: 32
                if (n.size != 4 || prefix !in 0..32) false else {
                    val net = n.fold(0L) { a, b -> (a shl 8) or (b.toLong() and 255) }
                    val mask = if (prefix == 0) 0L else (0xffffffffL shl (32-prefix)) and 0xffffffffL
                    (value and mask) == (net and mask)
                }
            }
        } catch (_: Exception) { false }
    }
}
