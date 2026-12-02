package dev.sasha.omnitrain

import android.app.Activity
import io.flutter.embedding.engine.FlutterEngine

/** The wrist's sensors and platform workout (plans 298 to 300) over Health Services. */
fun registerSensors(activity: Activity, engine: FlutterEngine): SensorBridge? {
    val messenger = engine.dartExecutor.binaryMessenger
    val sensors = WearSensors(activity, messenger)
    val energy = EnergyStream(messenger)
    val steps = StepsStream(messenger)
    WearWorkout(
        activity,
        messenger,
        holdsBodySensors = { sensors.heartRateGranted() },
        holdsActivity = { sensors.activityRecognitionGranted() },
        energy = energy,
        stepsStream = steps,
    )
    // The rest ping with the wrist down (plan 336).
    WearRestChannel(activity.applicationContext, messenger)
    // The always-on rest screen (plan 336b).
    WearAmbientChannel(activity, messenger)
    // Whether the screen is round, for the Start diamond (plan 353a).
    WearScreenChannel(activity, messenger)
    return sensors
}
