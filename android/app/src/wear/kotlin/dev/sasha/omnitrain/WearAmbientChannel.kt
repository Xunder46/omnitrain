package dev.sasha.omnitrain

import android.app.Activity
import androidx.lifecycle.LifecycleOwner
import androidx.wear.ambient.AmbientLifecycleObserver
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Whether the watch is in its always-on (ambient) display (plan 336b, D-33609).
 *
 * The activity stays in the foreground when the wrist goes down; the platform's
 * [AmbientLifecycleObserver] says when the display dims. Dart asks `current` once and is told
 * `changed` with a bool on every enter and exit; the rest screen then shows whole minutes only,
 * as the Apple rest screen does when its luminance is reduced.
 */
class WearAmbientChannel(
    activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val METHODS = "omnitrain/wear_ambient"
    }

    private val channel = MethodChannel(messenger, METHODS)

    private val callback = object : AmbientLifecycleObserver.AmbientLifecycleCallback {
        override fun onEnterAmbient(ambientDetails: AmbientLifecycleObserver.AmbientDetails) {
            channel.invokeMethod("changed", true)
        }

        override fun onExitAmbient() {
            channel.invokeMethod("changed", false)
        }

        override fun onUpdateAmbient() {}
    }

    private val observer = AmbientLifecycleObserver(activity, callback)

    init {
        channel.setMethodCallHandler(this)
        (activity as? LifecycleOwner)?.lifecycle?.addObserver(observer)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "current" -> result.success(observer.isAmbient)
            else -> result.notImplemented()
        }
    }
}
