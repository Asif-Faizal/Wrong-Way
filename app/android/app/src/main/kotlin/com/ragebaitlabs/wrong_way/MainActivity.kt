package com.ragebaitlabs.wrong_way

import android.app.Activity
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.engine.FlutterEngine
import org.godotengine.godot.Godot
import org.godotengine.godot.GodotHost
import org.godotengine.godot.plugin.GodotPlugin

/** One activity, two surfaces: Flutter underneath, Godot laid over it during a level. */
class MainActivity : FlutterFragmentActivity(), GodotHost {
    private val surface by lazy { GameSurface(this) }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        surface.connect(flutterEngine.dartExecutor.binaryMessenger)
    }

    // Godot draws into a SurfaceView. Flutter must not use one as well, or the
    // two would compete for the same layer.
    override fun getRenderMode() = RenderMode.texture

    override fun onGodotSetupCompleted() = surface.loading(0.7)

    override fun onGodotMainLoopStarted() = surface.loading(0.9)

    override fun getActivity(): Activity = this

    override fun getGodot(): Godot = Godot.getInstance(applicationContext)

    override fun getHostPlugins(engine: Godot): Set<GodotPlugin> = setOf(surface.bridge(engine))
}
