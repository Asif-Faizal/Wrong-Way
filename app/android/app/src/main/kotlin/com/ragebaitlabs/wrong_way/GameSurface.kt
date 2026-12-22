package com.ragebaitlabs.wrong_way

import android.graphics.Color
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import org.godotengine.godot.Godot
import org.godotengine.godot.GodotFragment

/**
 * Owns the single Godot runtime of this process and the two channels to Dart.
 * The fragment is created on the first level and then only shown or hidden.
 */
class GameSurface(private val activity: MainActivity) : EventChannel.StreamHandler {
    private var container: FrameLayout? = null
    private var bridge: BridgePlugin? = null
    private var sink: EventChannel.EventSink? = null
    private val waiting = ArrayDeque<String>()

    fun connect(messenger: BinaryMessenger) {
        EventChannel(messenger, "wrong_way/game_events").setStreamHandler(this)
        MethodChannel(messenger, "wrong_way/game").setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> {
                    show()
                    result.success(null)
                }
                "hide" -> {
                    container?.visibility = View.INVISIBLE
                    result.success(null)
                }
                "send" -> {
                    bridge?.sendCommand(call.arguments as String)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    fun bridge(engine: Godot): BridgePlugin =
        bridge ?: BridgePlugin(engine, ::onRuntimeEvent).also { bridge = it }

    private fun show() {
        container?.let {
            it.visibility = View.VISIBLE
            return
        }
        val frame = FrameLayout(activity).apply {
            id = View.generateViewId()
            setBackgroundColor(Color.BLACK)
        }
        container = frame
        activity.findViewById<ViewGroup>(android.R.id.content).addView(
            frame,
            ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
        )
        activity.supportFragmentManager.beginTransaction().replace(frame.id, GodotFragment()).commitNow()
    }

    /** Called on Godot's thread. */
    private fun onRuntimeEvent(text: String) = activity.runOnUiThread {
        sink?.success(text) ?: waiting.addLast(text)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
        while (waiting.isNotEmpty()) events.success(waiting.removeFirst())
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }
}
