// The Wear wrist's step count on its way to Dart: the platform workout's
// cumulative steps, one number per update, on the channel
// `WearSensorSource.stepsName` (`lib/watch/sensors/wear_sensor_source.dart`).
//
// Plan: `docs/plans/2026-11-27-340-wear-small-parity-items-plan/2026-11-27-340-wear-small-parity-items-plan.md`
// (D-34004). The Dart recorder stores each number as a `steps` sample and a
// timed entry sums its own window; nothing here throws into Dart: with nobody
// listening a number is dropped, and the next update replaces it.

package dev.sasha.omnitrain

import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel

class StepsStream(messenger: BinaryMessenger) : EventChannel.StreamHandler {

    companion object {
        const val CHANNEL = "omnitrain/wear_sensors/steps"
    }

    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null

    /** Puts [steps] (cumulative since the workout began) on the stream. */
    fun emit(steps: Double) {
        main.post { sink?.success(steps) }
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
    }

    init {
        EventChannel(messenger, CHANNEL).setStreamHandler(this)
    }
}
