package dev.sasha.omnitrain

import android.app.Activity
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Whether the watch's screen is round (plan 353a, D-35303).
 *
 * Dart asks `isRound` once at start-up and lays the Start buttons out as a diamond on a round
 * screen; a square screen keeps the grid.
 */
class WearScreenChannel(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val METHODS = "omnitrain/wear_screen"
    }

    init {
        MethodChannel(messenger, METHODS).setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isRound" -> result.success(activity.resources.configuration.isScreenRound)
            else -> result.notImplemented()
        }
    }
}
