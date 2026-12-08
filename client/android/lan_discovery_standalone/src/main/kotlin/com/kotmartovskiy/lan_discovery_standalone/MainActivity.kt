package com.kotmartovskiy.lan_discovery_standalone

import android.app.Activity
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import com.kotmartovskiy.lan_discovery_agent.LanDiscoveryAgent

class MainActivity : Activity() {
    private lateinit var details: TextView
    private lateinit var toggle: Button
    private val handler = Handler(Looper.getMainLooper())
    private val refreshTask = object : Runnable {
        override fun run() {
            refreshStatus()
            handler.postDelayed(this, 30_000)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        LanDiscoveryAgent.ensureStarted(this, Build.MODEL, listOf("192.168.3.0/24"))

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(28, 36, 28, 36)
        }
        val title = TextView(this).apply {
            text = "LAN Discovery"
            textSize = 26f
        }
        details = TextView(this).apply {
            textSize = 15f
            setPadding(0, 24, 0, 24)
        }
        toggle = Button(this)
        toggle.setOnClickListener {
            val enabled = LanDiscoveryAgent.status(this)["enabled"] as? Boolean ?: false
            if (enabled) LanDiscoveryAgent.stop(this)
            else LanDiscoveryAgent.start(this, Build.MODEL, listOf("192.168.3.0/24"))
            refreshStatus()
        }
        root.addView(title)
        root.addView(details)
        root.addView(toggle)
        setContentView(root)
        refreshStatus()
    }

    override fun onResume() {
        super.onResume()
        handler.removeCallbacks(refreshTask)
        handler.post(refreshTask)
    }

    override fun onPause() {
        handler.removeCallbacks(refreshTask)
        super.onPause()
    }

    private fun refreshStatus() {
        val state = LanDiscoveryAgent.status(this)
        val enabled = state["enabled"] as? Boolean ?: false
        details.text = buildString {
            append("State: ").append(state["lastStatus"]).append('\n')
            append("UUID: ").append(state["agentUuid"]).append('\n')
            append("LAN IP: ").append(state["lastIp"]).append('\n')
            append("Peers: ").append(state["peerCount"]).append('\n')
            append("Coordinator: ").append(state["coordinatorName"]).append('\n')
            append("Heartbeat: every 15 minutes").append('\n')
            append("Last error: ").append(state["lastError"])
        }
        toggle.text = if (enabled) "Pause monitoring" else "Enable monitoring"
    }
}
