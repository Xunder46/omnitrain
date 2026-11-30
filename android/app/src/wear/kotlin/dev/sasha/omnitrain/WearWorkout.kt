// The Wear wrist's platform workout: a Health Services exercise behind the
// channel the Dart side (`WearPlatformWorkoutStore`, plan 300) calls.
//
// Plan: `docs/plans/2026-11-22-300-wear-platform-workout-plan/2026-11-22-300-wear-platform-workout-plan.md`
// (D-30003, D-30004). Logging never depends on a platform workout, so nothing
// here throws into Dart: a failure leaves `begin` a no-op and `end` safe.

package dev.sasha.omnitrain

import android.app.Activity
import android.content.Intent
import androidx.health.services.client.ExerciseClient
import androidx.health.services.client.ExerciseUpdateCallback
import androidx.health.services.client.HealthServices
import androidx.health.services.client.data.Availability
import androidx.health.services.client.data.DataType
import androidx.health.services.client.data.ExerciseConfig
import androidx.health.services.client.data.ExerciseLapSummary
import androidx.health.services.client.data.ExerciseTrackedStatus
import androidx.health.services.client.data.ExerciseType
import androidx.health.services.client.data.ExerciseUpdate
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class WearWorkout(
    private val activity: Activity,
    messenger: BinaryMessenger,
    /** Whether the body-sensor permission is held: an exercise needs it. */
    private val holdsBodySensors: () -> Boolean,
    /** Whether the physical-activity permission is held: the calories need it (plan 306). */
    private val holdsActivity: () -> Boolean,
    /** Where the workout's cumulative calories go (plan 306). */
    private val energy: EnergyStream,
    /** Where the workout's cumulative steps go (plan 340). */
    private val stepsStream: StepsStream,
) : MethodChannel.MethodCallHandler {

    companion object {
        const val METHODS = "omnitrain/wear_workout/methods"
    }

    private fun client(): ExerciseClient = HealthServices.getClient(activity).exerciseClient

    /** The callback of the exercise this process started, cleared when it ends. */
    private var updates: ExerciseUpdateCallback? = null

    /** The Health Connect name of the workout being started: the watch-face chip's words (plan 309). */
    private var activityName: String? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "begin" -> begin(call.arguments as? String, result)
            "end" -> end(result)
            "inProgress" -> inProgress(result)
            "adopt" -> adopt(
                call.argument<String>("activity"),
                call.argument<Number>("startedAtMillis")?.toLong(),
                result,
            )
            else -> result.notImplemented()
        }
    }

    private fun begin(name: String?, result: MethodChannel.Result) {
        if (name == null || !holdsBodySensors()) {
            result.success(null)
            return
        }
        val type = exerciseTypeFor(name)
        activityName = name
        val capabilities = try {
            client().getCapabilitiesAsync()
        } catch (error: Exception) {
            start(type, calories = false, steps = false, result)
            return
        }
        capabilities.addListener(
            {
                // Calories and steps ride along only when the permission is held and
                // the type supports them; anything that fails here is a workout
                // without them.
                val supported = try {
                    capabilities.get()
                        .getExerciseTypeCapabilities(type)
                        .supportedDataTypes
                } catch (error: Exception) {
                    emptySet<DataType<*, *>>()
                }
                val held = holdsActivity()
                val calories = held && supported.contains(DataType.CALORIES_TOTAL)
                val steps = held && supported.contains(DataType.STEPS_TOTAL)
                start(type, calories, steps, result)
            },
            activity.mainExecutor,
        )
    }

    private fun start(
        type: ExerciseType,
        calories: Boolean,
        steps: Boolean,
        result: MethodChannel.Result,
    ) {
        val callback = if (calories || steps) metricsCallback() else null
        val future = try {
            val dataTypes = mutableSetOf<DataType<*, *>>(DataType.HEART_RATE_BPM)
            if (calories) dataTypes.add(DataType.CALORIES_TOTAL)
            if (steps) dataTypes.add(DataType.STEPS_TOTAL)
            val config = ExerciseConfig.builder(type)
                .setDataTypes(dataTypes)
                .setIsAutoPauseAndResumeEnabled(false)
                .setIsGpsEnabled(false)
                .build()
            if (callback != null) {
                updates = callback
                client().setUpdateCallback(activity.mainExecutor, callback)
            }
            client().startExerciseAsync(config)
        } catch (error: Exception) {
            clearUpdates()
            // The answer to `begin` (plan 319): `false` is "the exercise did not start",
            // so the wrist can say so; `null` stays "nothing was asked" (no permission).
            result.success(false)
            return
        }
        future.addListener(
            {
                val started = try {
                    future.get()
                    true
                } catch (error: Exception) {
                    false
                }
                if (started) startService() else clearUpdates()
                result.success(started)
            },
            activity.mainExecutor,
        )
    }

    /**
     * Each update's cumulative calories and steps go to the Dart recorder, which owns
     * what is done with them. A metric the exercise does not report is skipped.
     */
    private fun metricsCallback() = object : ExerciseUpdateCallback {
        override fun onExerciseUpdateReceived(update: ExerciseUpdate) {
            val total = update.latestMetrics.getData(DataType.CALORIES_TOTAL)?.total
            if (total != null) energy.emit(total)
            val count = update.latestMetrics.getData(DataType.STEPS_TOTAL)?.total
            if (count != null) stepsStream.emit(count.toDouble())
        }

        override fun onLapSummaryReceived(lapSummary: ExerciseLapSummary) {}

        override fun onRegistered() {}

        override fun onRegistrationFailed(throwable: Throwable) {}

        override fun onAvailabilityChanged(dataType: DataType<*, *>, availability: Availability) {}
    }

    private fun clearUpdates() {
        val callback = updates ?: return
        updates = null
        try {
            client().clearUpdateCallbackAsync(callback)
        } catch (error: Exception) {
            // The platform already dropped it.
        }
    }

    private fun end(result: MethodChannel.Result) {
        val future = try {
            client().endExerciseAsync()
        } catch (error: Exception) {
            clearUpdates()
            stopService()
            result.success(null)
            return
        }
        future.addListener(
            {
                clearUpdates()
                stopService()
                result.success(null)
            },
            activity.mainExecutor,
        )
    }

    private fun inProgress(result: MethodChannel.Result) {
        val future = try {
            client().getCurrentExerciseInfoAsync()
        } catch (error: Exception) {
            result.success(emptyList<String>())
            return
        }
        future.addListener(
            {
                val owned = try {
                    future.get().exerciseTrackedStatus ==
                        ExerciseTrackedStatus.OWNED_EXERCISE_IN_PROGRESS
                } catch (error: Exception) {
                    false
                }
                result.success(if (owned) listOf("exercise_in_progress") else emptyList<String>())
            },
            activity.mainExecutor,
        )
    }

    /**
     * Plan 331: takes over the exercise a killed process left running. `true` only when
     * the platform still holds an exercise OF THIS TYPE that this app owns; the exercise
     * is never ended here and no new one is begun, so the calories and the chip's
     * stopwatch carry on from the real start instead of restarting. Anything else
     * answers `false` and the caller ends the stranded exercise as before.
     */
    private fun adopt(name: String?, startedAtMillis: Long?, result: MethodChannel.Result) {
        if (name == null || !holdsBodySensors()) {
            result.success(false)
            return
        }
        val type = exerciseTypeFor(name)
        val future = try {
            client().getCurrentExerciseInfoAsync()
        } catch (error: Exception) {
            result.success(false)
            return
        }
        future.addListener(
            {
                val matches = try {
                    val info = future.get()
                    info.exerciseTrackedStatus == ExerciseTrackedStatus.OWNED_EXERCISE_IN_PROGRESS &&
                        info.exerciseType == type
                } catch (error: Exception) {
                    false
                }
                if (!matches) {
                    result.success(false)
                } else {
                    activityName = name
                    // Calories and steps ride along when the permission is held: an
                    // exercise that does not report them simply never emits (the
                    // callback skips it).
                    if (holdsActivity()) {
                        val callback = metricsCallback()
                        updates = callback
                        try {
                            client().setUpdateCallback(activity.mainExecutor, callback)
                        } catch (error: Exception) {
                            updates = null
                        }
                    }
                    startService(startedAtMillis)
                    result.success(true)
                }
            },
            activity.mainExecutor,
        )
    }

    /** The service keeps the process alive while the exercise runs. */
    private fun startService(startedAtMillis: Long? = null) {
        try {
            val intent = Intent(activity, WorkoutService::class.java)
                .putExtra(WorkoutService.EXTRA_ACTIVITY, activityName)
            if (startedAtMillis != null) {
                intent.putExtra(WorkoutService.EXTRA_STARTED_AT_MILLIS, startedAtMillis)
            }
            activity.startForegroundService(intent)
        } catch (error: Exception) {
            // The exercise still runs; only the process priority is lost.
        }
    }

    private fun stopService() {
        activity.stopService(Intent(activity, WorkoutService::class.java))
    }

    /** The Health Connect names the Dart table produces; anything else is a generic workout. */
    private fun exerciseTypeFor(name: String): ExerciseType = when (name) {
        "exercise_type_running" -> ExerciseType.RUNNING
        "exercise_type_walking" -> ExerciseType.WALKING
        "exercise_type_biking" -> ExerciseType.BIKING
        "exercise_type_swimming" -> ExerciseType.SWIMMING_POOL
        "exercise_type_rowing" -> ExerciseType.ROWING
        "exercise_type_hiking" -> ExerciseType.HIKING
        "exercise_type_strength_training" -> ExerciseType.STRENGTH_TRAINING
        "exercise_type_calisthenics" -> ExerciseType.CALISTHENICS
        "exercise_type_flexibility", "exercise_type_stretching" -> ExerciseType.STRETCHING
        "exercise_type_yoga" -> ExerciseType.YOGA
        "exercise_type_boxing" -> ExerciseType.BOXING
        "exercise_type_martial_arts" -> ExerciseType.MARTIAL_ARTS
        "exercise_type_tennis" -> ExerciseType.TENNIS
        "exercise_type_badminton" -> ExerciseType.BADMINTON
        "exercise_type_table_tennis" -> ExerciseType.TABLE_TENNIS
        "exercise_type_cricket" -> ExerciseType.CRICKET
        "exercise_type_basketball" -> ExerciseType.BASKETBALL
        "exercise_type_baseball" -> ExerciseType.BASEBALL
        "exercise_type_golf" -> ExerciseType.GOLF
        "exercise_type_volleyball" -> ExerciseType.VOLLEYBALL
        "exercise_type_squash" -> ExerciseType.SQUASH
        "exercise_type_rugby" -> ExerciseType.RUGBY
        "exercise_type_rock_climbing" -> ExerciseType.ROCK_CLIMBING
        else -> ExerciseType.WORKOUT
    }

    init {
        MethodChannel(messenger, METHODS).setMethodCallHandler(this)
    }
}
