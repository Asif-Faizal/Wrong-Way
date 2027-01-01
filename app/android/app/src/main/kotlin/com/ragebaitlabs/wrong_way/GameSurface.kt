package com.ragebaitlabs.wrong_way

import android.content.ActivityNotFoundException
import android.content.Intent
import android.graphics.Color
import android.net.Uri
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.widget.FrameLayout
import io.flutter.FlutterInjector
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import org.godotengine.godot.Godot
import org.godotengine.godot.GodotFragment

/**
 * Owns the single Godot runtime of this process and the two channels to Dart.
 * The fragment is created behind Flutter during the splash, then only shown or
 * hidden. It cannot start while invisible: Godot waits for its surface.
 */
class GameSurface(private val activity: MainActivity) : EventChannel.StreamHandler {
    private var container: FrameLayout? = null
    private var bridge: BridgePlugin? = null
    private var sink: EventChannel.EventSink? = null
    private var channel: MethodChannel? = null
    private val waiting = ArrayDeque<String>()

    fun connect(messenger: BinaryMessenger) {
        EventChannel(messenger, "wrong_way/game_events").setStreamHandler(this)
        channel = MethodChannel(messenger, "wrong_way/game").apply { setMethodCallHandler { call, result ->
            when (call.method) {
                "preload" -> {
                    create()
                    result.success(null)
                }
                "play" -> {
                    play(call.argument<String>("asset")!!, call.argument<Double>("volume")!!.toFloat())
                    result.success(null)
                }
                "share" -> {
                    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, call.arguments as String)
                    activity.startActivity(Intent.createChooser(send, null))
                    result.success(null)
                }
                "open" -> try {
                    activity.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(call.arguments as String)))
                    result.success(null)
                } catch (e: ActivityNotFoundException) {
                    result.error("no_browser", "there is no browser on this phone.", null)
                }
                "show" -> {
                    show()
                    result.success(null)
                }
                "hide" -> {
                    // Never INVISIBLE. That asks for no new layout, and only a layout
                    // tells Android to stop cutting the game's hole in the window.
                    // Flutter would run on behind a black screen.
                    container?.visibility = View.GONE
                    result.success(null)
                }
                "send" -> {
                    bridge?.sendCommand(call.arguments as String)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } }
    }

    fun bridge(engine: Godot): BridgePlugin =
        bridge ?: BridgePlugin(engine, ::onRuntimeEvent).also { bridge = it }

    private fun show() {
        create()
        container?.run {
            bringToFront()
            visibility = View.VISIBLE
        }
    }

    /** Real steps of Godot's start, 0 to 1. Safe from any thread. */
    fun loading(part: Double) = activity.runOnUiThread { channel?.invokeMethod("loading", part) }

    private fun play(asset: String, volume: Float) {
        val key = FlutterInjector.instance().flutterLoader().getLookupKeyForAsset(asset)
        val player = MediaPlayer()
        try {
            player.setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_GAME).build())
            activity.assets.openFd(key).use { player.setDataSource(it.fileDescriptor, it.startOffset, it.length) }
            player.setVolume(volume, volume)
            player.setOnCompletionListener { it.release() }
            player.prepare()
            player.start()
        } catch (e: IOException) {
            player.release()
            Log.w("wrong_way", "could not play $asset", e)
        }
    }

    /** Behind Flutter, where it can start without being seen. */
    private fun create() {
        if (container != null) return
        val frame = FrameLayout(activity).apply {
            id = View.generateViewId()
            setBackgroundColor(Color.BLACK)
        }
        val root = activity.findViewById<ViewGroup>(android.R.id.content)
        root.addView(
            frame,
            0,
            ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT),
        )
        try {
            activity.supportFragmentManager.beginTransaction().replace(frame.id, GodotFragment()).commitNow()
        } catch (e: IllegalStateException) {
            // The app was on its way to the background. The next level tries again.
            root.removeView(frame)
            throw e
        }
        container = frame
        loading(0.3)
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
