package com.kotmartovskiy.lan_discovery_agent

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class LanDiscoveryBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent?) {
        val action = intent?.action ?: return
        if (action == Intent.ACTION_BOOT_COMPLETED || action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            val prefs = context.getSharedPreferences(LanDiscoveryAgent.PREFS_NAME, Context.MODE_PRIVATE)
            if (prefs.getBoolean(LanDiscoveryAgent.KEY_ENABLED, false)) {
                LanDiscoveryAgent.ensureStarted(context)
            }
        }
    }
}
