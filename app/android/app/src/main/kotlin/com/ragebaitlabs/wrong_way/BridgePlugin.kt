package com.ragebaitlabs.wrong_way

import org.godotengine.godot.Godot
import org.godotengine.godot.plugin.GodotPlugin
import org.godotengine.godot.plugin.SignalInfo
import org.godotengine.godot.plugin.UsedByGodot

/** The native end of game/bridge/bridge.gd. Passes protocol text, never reads it. */
class BridgePlugin(godot: Godot, private val onEvent: (String) -> Unit) : GodotPlugin(godot) {
    override fun getPluginName() = "WrongWayBridge"

    override fun getPluginSignals() = setOf(COMMAND)

    /** Emitted on Godot's render thread by the base class. */
    fun sendCommand(text: String) = emitSignal(COMMAND, text)

    @UsedByGodot
    fun emitEvent(text: String) = onEvent(text)

    private companion object {
        val COMMAND = SignalInfo("command", String::class.java)
    }
}
