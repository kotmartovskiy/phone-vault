package com.kotmartovskiy.lan_discovery_agent

import android.content.Context
import android.os.Build
import androidx.work.Constraints
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import java.util.UUID
import java.util.concurrent.TimeUnit

object LanDiscoveryAgent {
    const val PREFS_NAME = "lan_discovery_agent"
    const val KEY_ENABLED = "enabled"
    const val KEY_UUID = "agent_uuid"
    const val KEY_NAME = "name"
    const val KEY_ALLOWED_SUBNETS = "allowed_subnets"

    private const val PERIODIC_WORK = "lan_discovery_agent_periodic"
    private const val INITIAL_WORK = "lan_discovery_agent_initial"

    fun ensureStarted(
        context: Context,
        name: String = Build.MODEL,
        allowedSubnets: List<String> = listOf("192.168.3.0/24"),
    ) {
        val prefs = context.applicationContext.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        if (!prefs.contains(KEY_ENABLED)) {
            start(context, name, allowedSubnets)
        } else if (prefs.getBoolean(KEY_ENABLED, false)) {
            schedule(context)
        }
    }

    fun start(
        context: Context,
        name: String = Build.MODEL,
        allowedSubnets: List<String> = listOf("192.168.3.0/24"),
    ): Map<String, Any> {
        val app = context.applicationContext
        val prefs = app.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val uuid = prefs.getString(KEY_UUID, null) ?: UUID.randomUUID().toString()
        prefs.edit()
            .putString(KEY_UUID, uuid)
            .putString(KEY_NAME, name.ifBlank { Build.MODEL })
            .putStringSet(KEY_ALLOWED_SUBNETS, allowedSubnets.toSet())
            .putInt("priority", 40)
            .putBoolean(KEY_ENABLED, true)
            .apply()
        schedule(app)
        return status(app)
    }

    fun stop(context: Context): Map<String, Any> {
        val app = context.applicationContext
        app.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit().putBoolean(KEY_ENABLED, false).apply()
        WorkManager.getInstance(app).cancelUniqueWork(PERIODIC_WORK)
        WorkManager.getInstance(app).cancelUniqueWork(INITIAL_WORK)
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
            "heartbeatIntervalSec" to 900,
        )
    }

    private fun schedule(context: Context) {
        val constraints = Constraints.Builder()
            .setRequiredNetworkType(NetworkType.CONNECTED)
            .build()

        val periodic = PeriodicWorkRequestBuilder<LanDiscoveryHeartbeatWorker>(
            15, TimeUnit.MINUTES
        )
            .setConstraints(constraints)
            .addTag(PERIODIC_WORK)
            .build()

        val initial = OneTimeWorkRequestBuilder<LanDiscoveryHeartbeatWorker>()
            .setConstraints(constraints)
            .setInitialDelay(2, TimeUnit.SECONDS)
            .addTag(INITIAL_WORK)
            .build()

        val manager = WorkManager.getInstance(context)
        manager.enqueueUniquePeriodicWork(
            PERIODIC_WORK,
            ExistingPeriodicWorkPolicy.UPDATE,
            periodic,
        )
        manager.enqueueUniqueWork(INITIAL_WORK, ExistingWorkPolicy.KEEP, initial)
    }
}
