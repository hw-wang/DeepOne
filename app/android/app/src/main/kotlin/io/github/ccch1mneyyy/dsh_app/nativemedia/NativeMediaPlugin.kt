package io.github.ccch1mneyyy.dsh_app.nativemedia

import android.app.Activity
import android.app.Application
import android.content.Context
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Native plugins' v1.2 capabilities (docs/design/native-plugins-protocol.md §11): MethodChannel
 * `dsh/native-media`, EventChannel `dsh/native-media/events`. The Dart side
 * (lib/plugins/native/native_capabilities.dart) decides what may run; this side owns the
 * player and the views, and stops them on its own.
 *
 * One owner at a time — the token, generation and bridge lease Dart sends with `activate`; every
 * other call names it, and calls for any other owner fail with `stale-owner`. Nothing is created
 * before a call asks for it: without a declaring plugin Dart never calls in at all.
 *
 * This side ends an owner by itself — the indicator's 停止, the activity leaving the screen,
 * Dart going away — and reports `owner.revoked`; Dart then tells the plugin. Methods:
 * capabilities, activate, play, pause, resume, stop, showOverlay, updateOverlay, hideOverlay,
 * disposeOwner.
 */
class NativeMediaPlugin :
    FlutterPlugin,
    ActivityAware,
    MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler {

    private class Owner(val token: String, val generation: Int, val lease: String, val pluginTitle: String)

    private lateinit var appContext: Context
    private lateinit var methods: MethodChannel
    private lateinit var events: EventChannel
    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null
    private var binding: ActivityPluginBinding? = null
    private var activity: Activity? = null
    private var stopped = false
    private var owner: Owner? = null

    private var player: ClipPlayer? = null
    private val overlays = MediaOverlays(onStop = { revoke("user") }, onCaptionClosed = { emitCurrent("overlay.closed", "user") })

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        appContext = binding.applicationContext
        methods = MethodChannel(binding.binaryMessenger, "dsh/native-media").also { it.setMethodCallHandler(this) }
        events = EventChannel(binding.binaryMessenger, "dsh/native-media/events").also { it.setStreamHandler(this) }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        revoke("detached")
        sink = null
    }

    // ---- activity ------------------------------------------------------------------------------

    private val lifecycle = object : Application.ActivityLifecycleCallbacks {
        override fun onActivityStarted(a: Activity) {
            if (a === activity) stopped = false
        }

        override fun onActivityStopped(a: Activity) {
            if (a !== activity) return
            stopped = true
            // Off the screen (another app, the lock screen): stop here and now.
            revoke("background")
        }

        override fun onActivityCreated(a: Activity, b: Bundle?) {}
        override fun onActivityResumed(a: Activity) {}
        override fun onActivityPaused(a: Activity) {}
        override fun onActivitySaveInstanceState(a: Activity, b: Bundle) {}
        override fun onActivityDestroyed(a: Activity) {}
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        this.binding = binding
        activity = binding.activity
        stopped = false
        (appContext as? Application)?.registerActivityLifecycleCallbacks(lifecycle)
        overlays.attach(binding.activity)
    }

    override fun onDetachedFromActivityForConfigChanges() = detachActivity(configChange = true)

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) = onAttachedToActivity(binding)

    override fun onDetachedFromActivity() = detachActivity(configChange = false)

    private fun detachActivity(configChange: Boolean) {
        (appContext as? Application)?.unregisterActivityLifecycleCallbacks(lifecycle)
        binding = null
        activity = null
        overlays.attach(null)
        if (!configChange) revoke("detached")
    }

    private fun onScreen() = activity != null && !stopped

    // ---- channel -------------------------------------------------------------------------------

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method == "capabilities") {
            result.success(mapOf("features" to listOf("audio", "overlay")))
            return
        }
        if (call.method == "activate") return activate(call, result)
        val o = owner
        if (o == null || call.argument<String>("owner") != o.token || call.argument<Int>("generation") != o.generation ||
            call.argument<String>("lease") != o.lease
        ) {
            // An owner that is already gone is already disposed.
            if (call.method == "disposeOwner") result.success(null) else result.error("stale-owner", "not the current owner", null)
            return
        }
        when (call.method) {
            "play" -> play(o, call, result)
            "pause" -> {
                val p = player
                val done = p?.pause() == true
                ok(result, done, "audio")
            }
            "resume" -> {
                val p = player
                val done = onScreen() && p?.resume() == true
                ok(result, done, "audio")
            }
            "stop" -> ok(result, player?.release() != false, "close")
            "showOverlay" -> showOverlay(call, result, update = false)
            "updateOverlay" -> showOverlay(call, result, update = true)
            "hideOverlay" -> {
                overlays.hideCaption()
                result.success(null)
            }
            "disposeOwner" -> ok(result, disposeLocal(), "close")
            else -> result.notImplemented()
        }
    }

    private fun ok(result: MethodChannel.Result, done: Boolean, code: String) {
        if (done) result.success(null) else result.error(code, "not done", null)
    }

    private fun activate(call: MethodCall, result: MethodChannel.Result) {
        val token = call.argument<String>("owner")
        val generation = call.argument<Int>("generation")
        val lease = call.argument<String>("lease")
        if (token == null || generation == null || lease == null || lease.length > 256) {
            return result.error("bad-request", "owner, generation and lease are required", null)
        }
        if (!onScreen()) return result.error("not-foreground", "the app is not on screen", null)
        // A new owner replaces the old one, which Dart has disposed (or is disposing) already.
        disposeLocal()
        val title = call.argument<String>("pluginTitle")?.take(MAX_TITLE)?.ifBlank { null } ?: call.argument<String>("pkg") ?: "plugin"
        owner = Owner(token, generation, lease, title)
        call.argument<Double>("top")?.let { overlays.setTop(it.toFloat()) }
        result.success(null)
    }

    private fun play(o: Owner, call: MethodCall, result: MethodChannel.Result) {
        if (!onScreen()) return result.error("not-foreground", "the app is not on screen", null)
        val file = ClipPath.allowed(
            appContext.cacheDir,
            o.token,
            call.argument<String>("privatePath") ?: "",
            call.argument<String>("contentType") ?: "",
        ) ?: return result.error("media-invalid", "not a clip of this owner", null)
        val p = player ?: ClipPlayer(appContext, playerEvents).also { player = it }
        if (!p.play(file)) return result.error("media-invalid", "the clip could not be opened", null)
        result.success(null)
    }

    private val playerEvents = object : ClipPlayer.Listener {
        override fun onStarted() {}

        override fun onEnded() {
            emitCurrent("audio.ended")
        }

        override fun onStopped(reason: String) {
            emitCurrent("audio.stopped", reason)
        }

        override fun onError(reason: String) {
            emitCurrent("audio.error", reason)
        }
    }

    // ---- caption -------------------------------------------------------------------------------

    private fun showOverlay(call: MethodCall, result: MethodChannel.Result, update: Boolean) {
        val text = call.argument<String>("text") ?: ""
        if (text.codePointCount(0, text.length) > MAX_CAPTION_CHARS || text.toByteArray().size > MAX_CAPTION_BYTES) {
            return result.error("bad-request", "caption too long", null)
        }
        val clean = text.replace(Regex("[\\u0000-\\u001f\\u007f]+"), " ").trim()
        if (update) return ok(result, overlays.updateCaption(clean), "unsupported")
        if (!onScreen()) return result.error("not-foreground", "the app is not on screen", null)
        ok(result, overlays.showCaption(clean), "unsupported")
    }

    // ---- ending --------------------------------------------------------------------------------

    /** Frees everything of the current owner; true when the player is closed. */
    private fun disposeLocal(): Boolean {
        owner = null
        val playerClosed = player?.release() != false
        overlays.hideAll()
        return playerClosed
    }

    /** Ends the current owner from this side and tells Dart (`owner.revoked`). */
    private fun revoke(reason: String) {
        val o = owner ?: return
        disposeLocal()
        emit(o, "owner.revoked", reason)
    }

    private fun emitCurrent(kind: String, reason: String? = null) {
        val o = owner ?: return
        emit(o, kind, reason)
    }

    private fun emit(o: Owner, kind: String, reason: String? = null) {
        Log.i(TAG, "event $kind${reason?.let { " ($it)" } ?: ""}")
        sink?.success(
            buildMap {
                put("owner", o.token)
                put("generation", o.generation)
                put("lease", o.lease)
                put("kind", kind)
                if (reason != null) put("reason", reason)
            },
        )
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
        // No one left to hear about it: nothing may keep listening or playing.
        disposeLocal()
    }

    private companion object {
        const val TAG = "DshMedia"
        const val MAX_TITLE = 24
        const val MAX_CAPTION_CHARS = 240
        const val MAX_CAPTION_BYTES = 1024
    }
}
