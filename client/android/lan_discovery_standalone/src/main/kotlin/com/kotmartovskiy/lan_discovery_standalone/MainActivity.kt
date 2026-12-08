package com.kotmartovskiy.lan_discovery_standalone

import android.app.Activity
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import com.kotmartovskiy.lan_discovery_agent.LanDiscoveryAgent

class MainActivity : Activity() {
    private lateinit var details: TextView
    private lateinit var peerInput: EditText
    private lateinit var toggle: Button
    private val handler = Handler(Looper.getMainLooper())
    private val refreshTask = object : Runnable {
        override fun run() {
            refreshStatus()
            handler.postDelayed(this, 5_000)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        LanDiscoveryAgent.ensureStarted(this, Build.MODEL, listOf("192.168.3.0/24"))
        runCatching { LanDiscoveryAgent.addPeer(this, "http://192.168.3.235:8766") }

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER_VERTICAL
            setPadding(28, 36, 28, 36)
        }
        root.addView(TextView(this).apply {
            text = "LAN Discovery — debug"
            textSize = 23f
        })
        details = TextView(this).apply {
            textSize = 14f
            setPadding(0, 18, 0, 18)
        }
        peerInput = EditText(this).apply {
            hint = "http://192.168.3.235:8766"
            setSingleLine(true)
            setText("http://192.168.3.235:8766")
        }
        val addPeer = Button(this).apply {
            text = "Add coordinator"
            setOnClickListener {
                try {
                    LanDiscoveryAgent.addPeer(this@MainActivity, peerInput.text.toString())
                    Toast.makeText(this@MainActivity, "LAN peer saved", Toast.LENGTH_SHORT).show()
                    refreshStatus()
                } catch (e: Exception) {
                    Toast.makeText(this@MainActivity, e.message ?: "Invalid peer", Toast.LENGTH_LONG).show()
                }
            }
        }
        toggle = Button(this).apply {
            setOnClickListener {
                val enabled = LanDiscoveryAgent.status(this@MainActivity)["enabled"] as? Boolean ?: false
                if (enabled) LanDiscoveryAgent.stop(this@MainActivity)
                else LanDiscoveryAgent.start(this@MainActivity, Build.MODEL, listOf("192.168.3.0/24"))
                refreshStatus()
            }
        }
        root.addView(details)
        root.addView(peerInput)
        root.addView(addPeer)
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
            append("Known peers: ").append(state["knownPeers"]).append('\n')
            append("Coordinator: ").append(state["coordinatorName"]).append('\n')
            append("Heartbeat: every 30 seconds").append('\n')
            append("Last run: ").append(state["lastRunEpoch"]).append('\n')
            append("Last error: ").append(state["lastError"])
        }
        toggle.text = if (enabled) "Pause monitoring" else "Enable monitoring"
    }
}
