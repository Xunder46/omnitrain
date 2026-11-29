package dev.sasha.omnitrain

import android.content.Context
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * The Dart rest alarm's channel (plan 336, D-33601): `arm` with the rest's effective start in
 * epoch milliseconds and the interval in whole seconds, `disarm`, and `fires` for the pings
 * played since the last read. The work is [RestPingScheduler]'s.
 */
class WearRestChannel(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val METHODS = "omnitrain/wear_rest"
    }

    init {
        MethodChannel(messenger, METHODS).setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "arm" -> {
                val startedAtMs = call.argument<Number>("startedAtMs")?.toLong()
                val seconds = call.argument<Number>("intervalSeconds")?.toLong()
                if (startedAtMs == null || seconds == null || seconds <= 0L) {
                    result.success(false)
                } else {
                    result.success(RestPingScheduler.arm(context, startedAtMs, seconds * 1000L))
                }
            }
            "disarm" -> {
                RestPingScheduler.cancel()
                result.success(null)
            }
            "fires" -> result.success(RestPingScheduler.takeFires())
            else -> result.notImplemented()
        }
    }
}
