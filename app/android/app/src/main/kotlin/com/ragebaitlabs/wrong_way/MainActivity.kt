package com.ragebaitlabs.wrong_way

import android.app.Activity
import android.os.Bundle
import android.os.Process
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.android.RenderMode
import io.flutter.embedding.engine.FlutterEngine
import org.godotengine.godot.Godot
import org.godotengine.godot.GodotHost
import org.godotengine.godot.plugin.GodotPlugin

/** One activity, two surfaces: Flutter underneath, Godot laid over it during a level. */
class MainActivity : FlutterFragmentActivity(), GodotHost {
    private val surface by lazy { GameSurface(this) }

    // Flutter and Godot both start over with a new activity, so nothing from the
    // last one may come back: a restored GodotFragment would fight the new one
    // for Godot's only view. Progress is in the store, not in here.
    override fun onCreate(savedInstanceState: Bundle?) = super.onCreate(null)

    // Godot shuts down with its activity and cannot start twice in one process.
    // Android often keeps the process, and the next start would then get a dead
    // engine: a black screen. Ending the process makes that a normal cold start.
    // stateNotNeeded in the manifest lets Android reopen the app by itself when
    // it was only rebuilding the activity.
    override fun onDestroy() {
        super.onDestroy()
        Process.killProcess(Process.myPid())
    }

    // Back on the first screen, before Android 12. Newer versions already keep
    // the app this way. Ending it would throw a running Godot away.
    override fun finishAfterTransition() {
        if (!moveTaskToBack(true)) super.finishAfterTransition()
    }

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
