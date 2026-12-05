package dev.sasha.omnitrain

import android.content.Context
import android.media.AudioAttributes
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator

/**
 * The rest ping with the wrist down (plan 336, D-33601 to D-33605).
 *
 * The rest screen's own tick stops when the screen turns off, so the ping cannot depend on
 * it. While a workout runs ([WorkoutService.running]) the Dart shell tells this object the
 * rest's effective start and the phone's Rest Ping interval, and it vibrates at each
 * multiple of the interval, whatever the screen is doing. A partial wake lock (capped at
 * [MAX_HOLD_MS]) keeps the CPU awake for the rest so the timer fires on time; an exact-alarm
 * permission is not used.
 *
 * Everything runs on the main thread: the Flutter method channel and the [Handler] are
 * both there, so nothing here is locked. A late wake pings once, for the multiple the rest
 * has reached, and never for the multiples it skipped (the Dart rule). Each fire is kept
 * for the Dart half to read through [takeFires], so the diagnostics log can show it.
 */
object RestPingScheduler {

    private const val WAKE_LOCK_TAG = "OmniTrain:restPing"

    /**
     * The longest the CPU is held for one arming: a rest left running does not drain the battery.
     * After it the timer may not fire with the screen off, so a wrist-down rest longer than this
     * loses its taps until the next arming.
     */
    private const val MAX_HOLD_MS = 30 * 60 * 1000L

    /**
     * No tap is played once the rest has run this long (plan 336, D-33607), as on the Apple watch:
     * the last ping is the last multiple of the interval before it, and a multiple that is
     * exactly this long is not pinged. Counted from the rest's effective start, so a re-arming
     * does not restart it.
     */
    private const val MAX_PING_MS = 30 * 60 * 1000L

    /** The burst: seven light taps 100 ms apart, as `SystemWatchHaptics.restPingTaps` plays on screen. */
    private const val TAP_COUNT = 7
    private const val TAP_ON_MS = 25L
    private const val TAP_GAP_MS = 75L
    private const val TAP_AMPLITUDE = 90

    /** Fires kept for the Dart half; the oldest go first. */
    private const val MAX_KEPT_FIRES = 50

    private val main = Handler(Looper.getMainLooper())

    private val kept = mutableListOf<Map<String, Long>>()

    private var appContext: Context? = null
    private var startedAtMs = 0L
    private var intervalMs = 0L
    private var wakeLock: PowerManager.WakeLock? = null
    private var pending: Runnable? = null

    /** Off, 25 ms on, then 75 ms off and 25 ms on again, seven times. */
    private val timings = LongArray(TAP_COUNT * 2) { index ->
        when {
            index == 0 -> 0L
            index % 2 == 0 -> TAP_GAP_MS
            else -> TAP_ON_MS
        }
    }

    private val amplitudes = IntArray(TAP_COUNT * 2) { index ->
        if (index % 2 == 0) 0 else TAP_AMPLITUDE
    }

    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_NOTIFICATION)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
        .build()

    /**
     * The first multiple of [intervalMs] after [nowMs], counted from [startedAtMs]. A start in
     * the future counts as no time elapsed, so the answer is never before [nowMs].
     */
    fun nextDueAt(startedAtMs: Long, intervalMs: Long, nowMs: Long): Long {
        val elapsed = (nowMs - startedAtMs).coerceAtLeast(0L)
        return startedAtMs + (elapsed / intervalMs + 1) * intervalMs
    }

    /**
     * Arms the schedule (a second call replaces the first). Answers true only while the workout
     * service is running; otherwise nothing is armed and the screen keeps its own ping.
     */
    fun arm(context: Context, startedAtMs: Long, intervalMs: Long): Boolean {
        cancel()
        if (!WorkoutService.running || intervalMs <= 0L) return false
        appContext = context.applicationContext
        this.startedAtMs = startedAtMs
        this.intervalMs = intervalMs
        holdAwake(context.applicationContext)
        scheduleNext()
        return true
    }

    /** Stops the schedule and lets the CPU sleep. Kept fires stay for [takeFires]. */
    fun cancel() {
        pending?.let { main.removeCallbacks(it) }
        pending = null
        wakeLock?.let { lock -> if (lock.isHeld) lock.release() }
    }

    /** The fires since the last call, oldest first: `boundarySeconds` and `lateMs` each. */
    fun takeFires(): List<Map<String, Long>> {
        val out = kept.toList()
        kept.clear()
        return out
    }

    private fun holdAwake(context: Context) {
        val power = context.getSystemService(PowerManager::class.java) ?: return
        val lock = wakeLock ?: power.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, WAKE_LOCK_TAG)
            .also {
                it.setReferenceCounted(false)
                wakeLock = it
            }
        lock.acquire(MAX_HOLD_MS)
    }

    private fun scheduleNext() {
        val dueAt = nextDueAt(startedAtMs, intervalMs, System.currentTimeMillis())
        if (dueAt - startedAtMs >= MAX_PING_MS) {
            cancel()
            return
        }
        val runnable = Runnable { fire(dueAt) }
        pending = runnable
        main.postDelayed(runnable, (dueAt - System.currentTimeMillis()).coerceAtLeast(0L))
    }

    private fun fire(dueAt: Long) {
        val now = System.currentTimeMillis()
        // The timer can wake a hair early; waiting out the rest of the time keeps one ping per multiple.
        if (now < dueAt) {
            val runnable = Runnable { fire(dueAt) }
            pending = runnable
            main.postDelayed(runnable, dueAt - now)
            return
        }
        // The multiple the rest has reached: after a late wake that may be past dueAt.
        val reachedMs = startedAtMs + ((now - startedAtMs) / intervalMs) * intervalMs
        if (reachedMs - startedAtMs >= MAX_PING_MS) {
            cancel()
            return
        }
        kept.add(
            mapOf(
                "boundarySeconds" to (reachedMs - startedAtMs) / 1000L,
                "lateMs" to (now - reachedMs).coerceAtLeast(0L),
            ),
        )
        if (kept.size > MAX_KEPT_FIRES) kept.removeAt(0)
        vibrate()
        scheduleNext()
    }

    private fun vibrate() {
        val vibrator = appContext?.getSystemService(Vibrator::class.java) ?: return
        if (!vibrator.hasVibrator()) return
        vibrator.vibrate(VibrationEffect.createWaveform(timings, amplitudes, -1), attributes)
    }
}
