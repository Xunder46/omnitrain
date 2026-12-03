//
//  WatchLoggingState.swift
//  WatchSessionEngine
//
//  The value screen's state: the effort the session is on, the values the user
//  has dialled in, and the observation that comes out of confirming them.
//  Mirrors `lib/watch/logging/watch_logging_state.dart` behaviour for
//  behaviour, so both watch clients log the same event from the same taps.
//
//  Everything the view shows is derived — from the slot the engine is on, the
//  observations already logged against it, and the timers it is running. The
//  only thing held in memory is an edit the user has made but not yet
//  confirmed, which is not data yet: a kill mid-turn costs a turn, never an
//  entry. The event this builds is the protocol's `observations_up` event
//  verbatim, so confirming goes straight to the engine's `appendObservation`
//  with nothing translated in between.
//

import Foundation

/// What the views fall back on before the phone's prescription arrives.
public enum WatchLoggingDefaults {
    /// Mirrors `WorkoutConstants.defaultRoundDurationSecs`.
    public static let roundDurationSeconds = 180
}

/// What the rest screen's own chrome says (D-3401).
///
/// The caption lives here rather than on `WatchRestView`, which compiles only
/// into a watch target: this is the half the suite can read.
public enum WatchRestSurfaceCopy {
    public static let restCaption = "Rest"
}

/// The effort kinds a value screen can be, in the protocol's vocabulary. A hold
/// is a `drill` to the data layer and a `hold` on the wire.
public enum WatchEffortKind {
    public static let set = "set"
    public static let timed = "timed"
    public static let round = "round"
    public static let drill = "drill"

    /// Every kind a slot may declare, so a value that is not one of them is not
    /// mistaken for the routine's intent.
    public static let declared = [set, timed, round, drill]

    /// The `observations_up` event a surface of this kind emits.
    public static func eventKind(_ effortKind: String) -> String {
        effortKind == drill ? "hold" : effortKind
    }

    /// Which capability decides the effort kind, in the order that matters: an
    /// isometric exercise usually carries `time` as well, and it is still a
    /// hold. Mirrors `ModalityConfig.effortKindFromMetric`.
    public static let precedence = ["hold", "rounds", "reps", "sets", "load", "time", "distance"]

    /// The kind `capabilities` resolve to, or nil when none of them is decisive.
    ///
    /// One resolver, two callers: the logging surface renders a slot with it and
    /// the catalog's `toSlot` decides with it whether the slot may carry a
    /// length, so a slot can never resolve to one kind for display and another
    /// for the number it holds (D-1412).
    public static func resolved(_ capabilities: [String]) -> String? {
        for capability in precedence where capabilities.contains(capability) {
            return fromMetric(capability)
        }
        return nil
    }

    /// Mirrors `ModalityConfig.effortKindFromMetric`.
    public static func fromMetric(_ metric: String) -> String {
        switch metric {
        case "time", "distance": return timed
        case "hold": return drill
        case "rounds": return round
        default: return set
        }
    }

    /// The kind a session's modality logs as — the phone's own table
    /// (`ModalityConfig.effortKind`): nil for no modality or a key the table does
    /// not name, so such a slot resolves from its capabilities as before
    /// (plan 206, D-20601).
    public static func forModality(_ modality: String?) -> String? {
        switch modality {
        case "cardio_endurance": return timed
        case "resistance_lifting": return set
        case "isometric_stretching": return drill
        case "sports": return round
        default: return nil
        }
    }
}

/// One adjustable value on a logging surface. `value` is canonical — the unit
/// the protocol and the store speak — while `displayValue` is what the wrist
/// prints, already converted through the mirrored `UnitFormatter` constants.
public struct WatchMetricField: Equatable {
    public let metricKey: String

    /// The phone's word for it, so the wrist never invents a synonym.
    public let label: String

    public let value: Double
    public let displayValue: String

    /// Canonical change per rotary detent.
    public let step: Double

    /// Canonical change per Crown click: finer than `step`, which is the − / +
    /// buttons' quick step (plan 52 D-2).
    public let fineStep: Double

    public let unitLabel: String

    /// Whether a sensor is keeping this value, rather than the user.
    ///
    /// A measured value is not dial-able: the row shows what the sensor read,
    /// and the view leaves its controls inert so a stray turn cannot replace a
    /// measurement with a guess (S-002).
    public let isMeasured: Bool

    public init(
        metricKey: String,
        label: String,
        value: Double,
        displayValue: String,
        step: Double,
        unitLabel: String,
        isMeasured: Bool = false,
        fineStep: Double? = nil
    ) {
        self.metricKey = metricKey
        self.label = label
        self.value = value
        self.displayValue = displayValue
        self.step = step
        self.fineStep = fineStep ?? step
        self.unitLabel = unitLabel
        self.isMeasured = isMeasured
    }
}

/// The pace floor: below this, a first fix a few metres from the start would
/// print a number that is not a pace at all.
///
/// The value is not the wrist's to choose — `watch/contract/watch_sensor_contract.json`
/// carries it and both clients' suites assert against it, so the two cannot
/// disagree about when a pace appears.
public enum WatchSensorPace {
    public static let minDistanceMeters = 50.0

    /// The ceiling: a pace at or past an hour per display unit is not a pace at
    /// all, it is a watch left running while its owner stood still (plan 150,
    /// D-15008). Exclusive, so the label's minutes part is always below sixty
    /// and a pace can never grow an hours field; S-15010 holds the boundary and
    /// S-15008 the standing-still case.
    public static let maxSecondsPerUnit = 60 * 60
}

/// How long the "New PR" banner stays up (plan 87b D-7), read by the view and
/// the tests from one number rather than two.
public enum WatchPersonalRecordCopy {
    /// About four seconds: long enough to read on a wrist, short enough not to
    /// cover the next set's rows. A second record restarts the window.
    public static let bannerSeconds: TimeInterval = 4.0
}

/// What the sensors are reading, as the wrist prints it: the beat, the distance
/// in the saved unit, the pace it is being covered at, and the energy burned.
///
/// Strings ready to render, not measurements — the raw values are
/// `WatchSensorReadings`, which the sensors layer owns.
public struct WatchSensorLabels {
    /// Nothing to show — what a session with no sensors stays at.
    public static let none = WatchSensorLabels()

    /// Beats per minute, without a unit: the label beside it says what it is.
    public let heartRate: String?

    /// Distance in the saved display unit.
    public let distance: String?

    /// Minutes per display unit of distance.
    public let pace: String?

    /// The workout's active-energy running total, or nil when nothing has been
    /// measured (plan 134e D-13481).
    public let activeEnergy: String?

    public init(
        heartRate: String? = nil,
        distance: String? = nil,
        pace: String? = nil,
        activeEnergy: String? = nil
    ) {
        self.heartRate = heartRate
        self.distance = distance
        self.pace = pace
        self.activeEnergy = activeEnergy
    }
}

/// The value screen for the effort the session is currently on.
public final class WatchLoggingState {
    public let engine: WatchSessionEngine

    /// The unit preferences the wrist reads in, read at every use: the phone's
    /// settings arrive at a sync, which can land while the state is alive.
    public var units: WatchUnitPreferences { unitsSource() }

    private let unitsSource: () -> WatchUnitPreferences

    /// The session's live sensors, when the view is wired to them. A view with
    /// none behaves exactly as before: every value is the user's to dial.
    public let sensors: WatchSensorRecorder?

    /// Whether the Health workout failed to start (plan 82, D-5), read by the
    /// host so the notice line follows the coordinator without the state
    /// holding it.
    private let workoutNotice: () -> Bool

    private let clock: () -> Date
    private let newId: () -> String

    /// The phone's standing bests, when the host wired one in. A watch without
    /// a holder gives no verdict at all: its sets are logged and nothing more
    /// (plan 87b D-3).
    private let personalBests: WatchPersonalBests?

    /// Whether the set this state last logged was a record (plan 87b D-1).
    /// Assigned on every log, so a non-record log clears it; false when no
    /// holder is wired or no frame is held.
    public private(set) var lastLogWasPersonalRecord = false

    /// The instant the "New PR" banner stops showing, or nil when none has
    /// shown since the app launched. A second record simply overwrites it,
    /// which restarts the window; a non-record log leaves it alone — the banner
    /// only ever expires by time (plan 87b D-7).
    public private(set) var personalRecordBannerUntil: Date?

    /// The stamp `takePersonalRecordAnnouncement()` last handed out (plan 88
    /// D-3). The window itself is time-limited; the announcement is not, so the
    /// two are remembered apart.
    private var announcedPersonalRecordUntil: Date?

    /// The pace window last computed, and the stored `gps` row state it was
    /// computed from: the session, its newest `gps` sequence and its `gps` row
    /// count. The readout is rebuilt every second, so without this the filter
    /// and sort of every fix in the session ran on every tick (plan 156
    /// D-15605). A miss recomputes exactly as before.
    private var paceWindowCache: (
        sessionId: String, newestSequence: Int, count: Int, start: Date?
    )?

    /// How many times the pace window's filter and sort have run, for the test
    /// that pins the cache (S-15606). No production behaviour reads it.
    private(set) var paceWindowComputationsForTesting = 0

    /// Values the user has dialled in but not confirmed, by exercise slot and
    /// then metric key. Cleared on confirm, at which point the values come back
    /// from the logged observation (for a set) or start fresh (for measured
    /// work) — and only for the slot the user confirmed.
    private var dialled: [String: [String: Double]] = [:]

    /// The period length this wrist falls back to when the phone's number is
    /// not in the slot: a caller's preset (the plan-21 seam), else the shared
    /// default (D-1303).
    private let presetRoundMs: Int

    /// The period lengths the user has dialled on this wrist, by
    /// `sessionExerciseId`, in whole seconds.
    ///
    /// A period's length is the user's while it has not started, and the row
    /// that sets it is gone once it has — so the dialled length cannot live in
    /// `dialled`, which a Log clears. Kept per slot, so a length carries to the
    /// next period of the same slot and never to another (D-3404).
    private var roundLengthOverrideSecs: [String: Int] = [:]

    /// The metrics each effort kind calls for, in the order the wrist reads
    /// them. Mirrors `EffortDefaults`' primary and secondary metrics.
    ///
    /// A timed effort's length is its own clock, not a number the user dials,
    /// so it has no length row (D-1305); its one row is a read-only distance,
    /// shown on an exercise that counts distance only while GPS has measured
    /// movement in the running effort's own window (plan 93 D-1; `metricKeys`
    /// drops it otherwise, so nothing is ever dialled). A period's one row is
    /// its length, and `fields` drops it once the period runs (D-3404). A
    /// drill keeps only its extra load, which is assistance rather than load.
    private static let metricKeysByKind: [String: [String]] = [
        WatchEffortKind.set: [WatchMetricKey.reps, WatchMetricKey.weight],
        WatchEffortKind.timed: [WatchMetricKey.distance],
        WatchEffortKind.round: [WatchMetricKey.roundDuration],
        WatchEffortKind.drill: [WatchMetricKey.extraWeight],
    ]

    /// The starting values `EffortDefaults.getDefaultTargets` prescribes.
    private static let targetsByKind: [String: [String: Double]] = [
        WatchEffortKind.set: [WatchMetricKey.reps: 10, WatchMetricKey.weight: 0],
        WatchEffortKind.timed: [:],
        WatchEffortKind.round: [:],
        WatchEffortKind.drill: [WatchMetricKey.extraWeight: 0],
    ]

    public init(
        engine: WatchSessionEngine,
        clock: @escaping () -> Date = { Date() },
        idFactory: @escaping () -> String = { UUID().uuidString },
        units: WatchUnitPreferences = WatchUnitPreferences(),
        sensors: WatchSensorRecorder? = nil,
        roundPresetMs: Int? = nil,
        unitsSource: (() -> WatchUnitPreferences)? = nil,
        workoutNotice: @escaping () -> Bool = { false },
        personalBests: WatchPersonalBests? = nil
    ) {
        self.engine = engine
        self.clock = clock
        self.newId = idFactory
        self.unitsSource = unitsSource ?? { units }
        self.sensors = sensors
        self.workoutNotice = workoutNotice
        self.personalBests = personalBests
        self.presetRoundMs = roundPresetMs
            ?? WatchLoggingDefaults.roundDurationSeconds * 1000
    }

    /// How long the current period is prescribed to run, in milliseconds: the
    /// length the user dialled for this slot, else the phone's number when the
    /// slot carries one, this wrist's preset otherwise (D-1314, D-1402, D-3404).
    /// A wrist slot's number is never smaller than a second — `toSlot` floors it
    /// there — so anything under that is a value the wrist did not write and
    /// does not read.
    private var plannedRoundMs: Int {
        if let slotId = slot?["sessionExerciseId"] as? String,
           let dialled = roundLengthOverrideSecs[slotId] {
            return dialled * 1000
        }
        if let seconds = WatchCatalogExercise.roundSeconds(
            slot?[WatchCatalogExercise.roundDurationKey]
        ) {
            return seconds * 1000
        }
        return presetRoundMs
    }

    // MARK: - What the view is showing

    /// Whether there is an exercise in progress to log against.
    ///
    /// An ended session is not a surface to log into (D-23): the engine keeps
    /// accepting rows for a finished session — a `session_end` and an
    /// `effort_rating` are appended after the finish — so the guard lives here,
    /// where the logging surface asks.
    public var canLog: Bool {
        engine.session?.status == WatchSessionStatus.active && slot != nil
    }

    /// The name of the exercise being logged, when there is one.
    public var exerciseName: String? { slot?["name"] as? String }

    /// The header's "Set k of N" line, for an effort the phone planned the sets
    /// of, or nil for every other effort — a free workout, a timed effort, a
    /// hold, a period, or a slot the phone sent no rows for (A3).
    ///
    /// k is the set about to be logged and N the sets the slot holds: the
    /// planned rows, or k itself once the user is past them, so an extra set
    /// reads as its own last number rather than a set that does not exist.
    public var setCaption: String? {
        guard let planned = plannedSets else { return nil }
        return "Set \(setsHeld + 1) of \(max(planned.count, setsHeld + 1))"
    }

    /// The current instant, read through this state's clock, so the view and
    /// the events it logs agree on the time.
    public func now() -> Date { clock() }

    /// Whether the "New PR" banner is still up at `now` (plan 87b D-7).
    ///
    /// Strictly before the expiry: visible a tenth of a second short of the
    /// window, gone exactly at its end. The view reads this off the injected
    /// clock on the logging screen's existing tick, so the banner needs no
    /// timer of its own (D-9).
    public func isPersonalRecordBannerVisible(at now: Date) -> Bool {
        guard let until = personalRecordBannerUntil else { return false }
        return now < until
    }

    /// Hands out the one announcement a record gets (plan 88 D-3): true for
    /// each stamp of `personalRecordBannerUntil` exactly once, false with no
    /// stamp and false for a stamp already handed out.
    ///
    /// Both wrist surfaces ask — the logging surface when the stamp changes, the
    /// rest surface when it appears and when the stamp changes — so a record is
    /// announced once whichever screen is up when it is due. The answer is not
    /// time-limited: a rest surface that appears after the four-second window
    /// has run out still hears it once.
    public func takePersonalRecordAnnouncement() -> Bool {
        guard let until = personalRecordBannerUntil else { return false }
        guard until != announcedPersonalRecordUntil else { return false }
        announcedPersonalRecordUntil = until
        return true
    }

    // MARK: - Live sensors

    /// Whether the location subscription is running, so GPS can measure the
    /// distance.
    public var isMeasuringDistance: Bool { sensors?.isMeasuringDistance ?? false }

    /// What the sensors are reading, resolved once so the whole readout costs
    /// one pass over the session's stored rows.
    public var readings: WatchSensorReadings { sensors?.readings ?? .none }

    /// The readout as the wrist prints it, resolved once — one pass
    /// over the stored rows for the beat, the distance, the pace and the
    /// energy together.
    public var sensorLabels: WatchSensorLabels {
        let readings = self.readings
        let window = distanceWindow(for: readings.distanceMeters)
        return WatchSensorLabels(
            heartRate: heartRateText(for: readings),
            distance: distanceLabel(for: window?.metres),
            pace: paceLabel(for: window),
            activeEnergy: activeEnergyLabel(for: readings.activeEnergyKcal)
        )
    }

    /// The beat as the wrist prints it: "--" once it is older than
    /// `WatchSensorReadings.heartRateFreshSeconds`, nil when none was stored
    /// (plan 355 D-35501, D-35505). Hand-built readings without a stamp, and a
    /// stamp in the future, count as fresh.
    private func heartRateText(for readings: WatchSensorReadings) -> String? {
        guard let beats = readings.heartRate else { return nil }
        if let stored = readings.heartRateAt,
           clock().timeIntervalSince(stored) > WatchSensorReadings.heartRateFreshSeconds {
            return "--"
        }
        return String(Int(beats.rounded()))
    }

    /// The lines that say why a sensor is silent (plan 59, D-2; plan 70, D-1;
    /// plan 82, D-5): the workout-start failure first, so it shows even while
    /// no sensor recorder is attached, then distance only while the exercise
    /// the user is on can cover it. Heart-rate refusal is said on the Start
    /// screen and the workout summary, not on an exercise page. A permission
    /// the platform never asked about, or one the hardware cannot give, says
    /// nothing.
    public var sensorNotices: [String] {
        var notices: [String] = []
        if workoutNotice() {
            notices.append(WatchSensorNoticeCopy.noWorkout)
        }
        guard let sensors else { return notices }
        if sensors.locationAccess == .denied,
           WatchGpsPolicy.coversDistance(capabilities) {
            notices.append(WatchSensorNoticeCopy.noDistance)
        }
        return notices
    }

    /// The heart rate as the wrist prints it, without a unit: the label beside
    /// it says what the number is.
    public var heartRateLabel: String? { sensorLabels.heartRate }

    /// The calories burned so far, as the wrist prints it, or nil until the
    /// workout has measured at least half a kilocalorie (plan 134e D-13481).
    public var activeEnergyLabel: String? { sensorLabels.activeEnergy }

    /// The measured distance in the saved unit, or nil when nothing has been
    /// measured.
    public var liveDistanceLabel: String? { sensorLabels.distance }

    /// Minutes per display unit of distance, or nil when there is not yet a
    /// distance to divide, no window to divide it over, or a pace slower than
    /// standing still — the absence an unavailable reading always takes.
    ///
    /// Pace is derived on read rather than stored: it is a ratio of two things
    /// the watch already keeps — the distance measured and the clock over the
    /// window that distance belongs to — and a stored pace would be wrong the
    /// moment either moved.
    public var paceLabel: String? { sensorLabels.pace }

    /// The distance in the saved unit, as the wrist prints it.
    private func distanceLabel(for metres: Double?) -> String? {
        guard let metres else { return nil }
        let converted = metres / WatchMetricStepping.metresPerUnit(units.distanceUnit)
        return String(format: "%.1f", converted)
    }

    /// The distance the header prints and the pace divides, with the instant
    /// its window began (plan 150, D-15011).
    ///
    /// The Distance field's own figure wherever the surface has one — the
    /// effort's window distance over the effort window's start (D-2205) — so
    /// the header and the row beneath it are one number rather than two runs of
    /// the platform counter (S-15011). Everywhere else Task D's pairing stands:
    /// the newest stored `gps` total, timed from the first fix of its own run
    /// (D-15007, S-15013). Nil when there is no distance at all.
    private func distanceWindow(
        for sessionMetres: Double?
    ) -> (metres: Double, startedAt: Date?)? {
        if isMeasured(WatchMetricKey.distance), let timer = workTimer {
            return (windowDistanceMeters(), timer.startedAt)
        }
        guard let sessionMetres else { return nil }
        return (sessionMetres, paceWindowStart())
    }

    /// The burned total, as the wrist prints it, and only once at least half a
    /// kilocalorie has been measured (plan 134e D-13481).
    private func activeEnergyLabel(for kilocalories: Double?) -> String? {
        guard let kilocalories, kilocalories >= 0.5 else { return nil }
        return "\(Int(kilocalories.rounded())) kcal burned"
    }

    /// The pace `window` has been covered at, or nil when there is not yet a
    /// distance worth dividing, no window to divide it over, or a pace slower
    /// than standing still.
    ///
    /// The time and the distance describe ONE window (plan 150, D-15007,
    /// D-15011): on a distance effort it is the effort's own, the very window
    /// the Distance field prints (S-15012); without one it is the counter-run
    /// pairing Task D set. A relaunch restarts the platform's cumulative total
    /// under the same session, so the whole session's clock divided by the new
    /// run's metres read a short walk as hours a mile (S-15007). Past the
    /// ceiling there is no pace to show and the line is absent, as it is below
    /// the floor (S-15008); the format is minutes and seconds only, so it can
    /// never print hours (S-15010).
    private func paceLabel(
        for window: (metres: Double, startedAt: Date?)?
    ) -> String? {
        guard let window, window.metres >= WatchSensorPace.minDistanceMeters,
              let windowStart = window.startedAt
        else { return nil }

        let elapsed = clock().timeIntervalSince(windowStart)
        guard elapsed > 0 else { return nil }

        let unitsCovered = window.metres / WatchMetricStepping.metresPerUnit(units.distanceUnit)
        let secondsPerUnit = Int((elapsed / unitsCovered).rounded())
        guard secondsPerUnit < WatchSensorPace.maxSecondsPerUnit else { return nil }
        assert(secondsPerUnit / 60 < 60, "a pace's minutes part is below sixty")

        let unit = units.isMiles ? "mi" : "km"
        return "\(secondsPerUnit / 60):\(String(format: "%02d", secondsPerUnit % 60)) /\(unit)"
    }

    /// The instant the counter the live distance reading belongs to began: the
    /// first fix of the newest run of stored `gps` samples. A total smaller than
    /// the one before it means the platform's cumulative counter restarted — the
    /// steps rule (D-125) — so the run after the last such drop is the one the
    /// newest reading belongs to. Nil with no fix: there is no window to time.
    ///
    /// The answer is cached against the session's newest `gps` row and its row
    /// count (S-15606), so the filter and sort run once per fix, not once per
    /// one-second redraw.
    private func paceWindowStart() -> Date? {
        guard let sessionId = engine.session?.sessionId else { return nil }
        let newestSequence = engine.newestSensorSamples()[WatchSensorKind.gps]?.sequence ?? 0
        let count = engine.sensorSampleCount(forSession: sessionId, kind: WatchSensorKind.gps)
        if let cache = paceWindowCache,
           cache.sessionId == sessionId,
           cache.newestSequence == newestSequence,
           cache.count == count {
            return cache.start
        }

        let start = computePaceWindowStart()
        paceWindowComputationsForTesting += 1
        paceWindowCache = (sessionId, newestSequence, count, start)
        return start
    }

    private func computePaceWindowStart() -> Date? {
        let fixes = engine.sensorSamples
            .filter { $0.kind == WatchSensorKind.gps && $0.value.isFinite }
            .sorted { ($0.recordedAt, $0.sequence) < ($1.recordedAt, $1.sequence) }
        guard let first = fixes.first else { return nil }

        var start = first
        var previous = first.value
        for fix in fixes.dropFirst() {
            if fix.value < previous { start = fix }
            previous = fix.value
        }
        return start.recordedAt
    }

    /// The newest timer of `kind`, which is the one that applies.
    public func timer(for kind: String) -> WatchTimerRecord? { engine.timerFor(kind) }

    /// D-161: a rest is running and the workout is live — the watch shows its
    /// rest screen.
    public var isResting: Bool {
        guard let session = engine.session, session.status == WatchSessionStatus.active,
              let rest = engine.timerFor(WatchTimerKind.rest) else { return false }
        return rest.state != WatchTimerState.stopped
    }

    /// Ends the running rest at this instant (the rest screen's Next, D-161).
    ///
    /// `at` is the ending instant the caller already has (D-223) — the instant
    /// of the frame it is about to send — and defaults to the engine's clock.
    public func endRest(at instant: Date? = nil) async {
        _ = await engine.stopTimer(kind: WatchTimerKind.rest, at: instant)
    }

    /// The rest screen's Next: ends the rest and, when the next line names an
    /// exercise, moves the session there through `advance` (the menu's jump).
    /// Returns the slot id the session was moved to, or nil when it stayed.
    ///
    /// The session moves first and the rest ends after it: the shell swaps the
    /// rest screen for the logger the instant the rest is over, and a logger
    /// built in the gap between the two is built on the exercise the user just
    /// left while the next Log writes to the one the session then moves to.
    ///
    /// Kept here rather than in the watch-only view so the order is one the
    /// desktop suite can hold.
    @discardableResult
    public func leaveRest(advance: (String) async -> Bool) async -> String? {
        let target = restLabels.nextSlotId
        var moved: String?
        if let target, await advance(target) { moved = target }
        await endRest()
        return moved
    }

    /// The running rest's elapsed time in whole seconds as of `now`, or nil when
    /// none is running.
    public func restElapsedSeconds() -> Int? {
        guard isResting, let rest = engine.timerFor(WatchTimerKind.rest) else { return nil }
        return activeElapsedMs(rest, now: clock()) / 1000
    }

    /// The running rest's elapsed time in milliseconds as of `now`, or nil when
    /// none is running — the precision the ping scheduler wakes on (plan 61,
    /// D-2).
    public func restElapsedMilliseconds() -> Int? {
        guard isResting, let rest = engine.timerFor(WatchTimerKind.rest) else { return nil }
        return activeElapsedMs(rest, now: clock())
    }

    /// When the running rest started, or nil when none is running — the anchor
    /// the dimmed rest screen's minute timeline is scheduled on (plan 61, D-2).
    public var restStartedAt: Date? {
        guard isResting else { return nil }
        return engine.timerFor(WatchTimerKind.rest)?.startedAt
    }

    /// What the dimmed (always-on) rest screen shows instead of the m:ss clock:
    /// whole minutes only, so a dimmed redraw once a minute is enough (plan 61,
    /// D-2).
    public static func dimmedRestClock(seconds: Int) -> String {
        "\(max(0, seconds) / 60) min"
    }

    /// What the rest screen says besides the count-up: the effort just done and
    /// what is next (plan 51b). Derived on every read from the ladder and the
    /// entries, so a set the phone logged during the rest is counted.
    public var restLabels: WatchRestLabels {
        guard let session = engine.session else {
            return WatchRestLabels(
                now: exerciseName ?? WatchRestLabelCopy.noExercise,
                next: WatchRestLabelCopy.nothingNext
            )
        }
        let kind = effortKind
        let singular = roundsLabel.hasSuffix("s") ? String(roundsLabel.dropLast()) : roundsLabel
        return deriveRestLabels(
            sessionExercises: session.exercises,
            entries: engine.entries,
            currentIndex: session.currentExerciseIndex,
            effortKind: kind,
            // D-14912: `nextRound` means "an unplanned round stays". A planned
            // round is counted by the pure rule and moves on when its plan is
            // met, so the unbounded line is only ever built for a planless one.
            nextRound: kind == WatchEffortKind.round && plannedEfforts == nil
                ? "\(singular) \(nextRoundNumber)"
                : nil,
            roundNoun: singular
        )
    }

    // MARK: - The work clock

    /// Whether the current effort is timed work rather than a set: the kinds
    /// whose work is a clock rather than a row of values (D-1300).
    public var isTimedWork: Bool { effortKind != WatchEffortKind.set }

    /// The stored timer kind the current effort's clock is, or nil for a set,
    /// which has none (D-1301).
    public var workTimerKind: String? {
        switch effortKind {
        case WatchEffortKind.timed: return WatchTimerKind.elapsed
        case WatchEffortKind.drill: return WatchTimerKind.hold
        case WatchEffortKind.round: return WatchTimerKind.round
        default: return nil
        }
    }

    /// The running work clock, or nil when none is running, a message put it on
    /// another slot, or the session is no longer one to log into (D-1302, D-3).
    ///
    /// Only a timer that came from a message is hidden by its slot: the phone's
    /// clock for another exercise is not this exercise's clock, but a clock the
    /// wrist started stays the running one across a jump (S-1403, S-6004).
    ///
    /// Derived from storage rather than counted here, so a state built after a
    /// relaunch reads the same clock the screen that started it did (S-1306,
    /// S-1312).
    ///
    /// Known limit: the wire holds one timer per kind, so a newer timer of a
    /// kind for another slot supersedes the older one in `newestTimer`, whoever
    /// started either.
    public var workTimer: WatchTimerRecord? {
        guard canLog, let kind = workTimerKind,
              let timer = engine.timerFor(kind),
              timer.state != WatchTimerState.stopped
        else { return nil }
        if engine.isTimerFromMessage(timer),
           let slotId = timer.sessionExerciseId,
           slotId != (slot?["sessionExerciseId"] as? String) {
            return nil
        }
        return timer
    }

    /// Whether the effort's clock is running: exactly when the one button says
    /// Log rather than Start (D-1307).
    public var isWorkRunning: Bool { workTimer != nil }

    /// How long the effort has been running as of `now`.
    public func workElapsedSeconds(now instant: Date? = nil) -> Int {
        guard let timer = workTimer else { return 0 }
        return activeElapsedMs(timer, now: instant ?? clock()) / 1000
    }

    /// What is left of a period's countdown as of `now` — its preset before it
    /// has been started — or nil for the kinds that count up (D-1302).
    public func workRemainingSeconds(now instant: Date? = nil) -> Int? {
        guard effortKind == WatchEffortKind.round else { return nil }
        guard let timer = workTimer else { return plannedRoundMs / 1000 }
        guard let remaining = remainingMs(timer, now: instant ?? clock()) else { return nil }
        return remaining / 1000
    }

    /// Starts the effort's clock: the only way timed work begins, and — like Log
    /// — the way a running rest is left (D-1311).
    ///
    /// One clock read serves both the rest's ending instant and the clock's
    /// start, so a rest can never end after the effort that followed it began.
    /// A no-op for a set, and for a Start while one already runs (D-1302).
    public func startWork() async {
        guard canLog, isTimedWork, let kind = workTimerKind, !isWorkRunning,
              !isFocusAheadOfEngine
        else { return }

        let startedAt = clock()
        if isResting { await endRest(at: startedAt) }
        _ = try? await engine.startTimer(
            kind,
            plannedDurationMs: kind == WatchTimerKind.round ? plannedRoundMs : nil,
            sessionExerciseId: slot?["sessionExerciseId"] as? String
        )
    }

    /// The effort kind the current exercise is.
    ///
    /// A slot the routine produced says so itself: the routine's declared kind
    /// is what the user set up on the phone, and re-deriving it from capabilities
    /// would render a Plank in an isometric routine as something the routine
    /// never asked for. Only a slot with no declared kind — a free workout, or one
    /// the phone pushed — is resolved from its capabilities, the same way the
    /// phone decides, so the two agree without being told.
    public var effortKind: String {
        if let declared = slot?["effortKind"] as? String,
           WatchEffortKind.declared.contains(declared) {
            return declared
        }
        return WatchEffortKind.resolved(capabilities) ?? WatchEffortKind.set
    }

    /// The word this modality uses for a round, exactly as the phone says it
    /// (S-008). Mirrors `ModalityDisplay.getRoundsLabel`.
    public var roundsLabel: String {
        switch engine.session?.modality {
        case "sports": return "Periods"
        case "cardio_endurance": return "Intervals"
        default: return "Rounds"
        }
    }

    /// The number the next round will carry.
    public var nextRoundNumber: Int {
        var highest = 0
        for observation in observations where observation.payload["kind"] as? String == "round" {
            if let number = observation.payload["roundNumber"] as? Int, number > highest {
                highest = number
            }
        }
        return highest + 1
    }

    /// The adjustable values for the current effort, in the order the wrist
    /// reads them. Empty when there is no exercise to log against.
    public var fields: [WatchMetricField] {
        guard canLog else { return [] }
        // A period's length row exists only before its countdown runs: once
        // Start is tapped the length is what the clock is already counting, so
        // there is nothing left to change and no row to change it with (D-3404).
        if effortKind == WatchEffortKind.round, isWorkRunning { return [] }
        return metricKeys.map(field(for:))
    }

    /// The current session's entries for the exercise being shown, with the
    /// phone's corrections folded in — what the wrist shows is the engine's
    /// projection, not the raw log.
    private var observations: [WatchObservationRecord] {
        guard let slotId = slot?["sessionExerciseId"] as? String else { return [] }
        return engine.entries.filter {
            $0.payload["sessionExerciseId"] as? String == slotId
        }
    }

    /// The set rows the phone planned for the current slot, in set order — nil
    /// unless the effort is a set and the slot carries rows at all.
    ///
    /// The kind gate sits before every read of this: a slot that declares
    /// another kind keeps the key unread, so a routine's timed or held effort
    /// never starts from a numbered set's values (I-5).
    private var plannedSets: [[String: Any]]? {
        guard effortKind == WatchEffortKind.set,
              let planned = slot?["plannedSets"] as? [[String: Any]],
              !planned.isEmpty
        else { return nil }
        return planned
    }

    /// The efforts the phone planned for the current slot, or nil unless the
    /// effort is a non-set kind and the slot plans at least one — the mirror of
    /// `plannedSets`, which a non-set slot never reads (plan 149 PR 2, D-14910).
    /// Anything but an integer of one or more is the key's absence (D-14913).
    private var plannedEfforts: Int? {
        guard effortKind != WatchEffortKind.set,
              let planned = slot?["plannedEfforts"] as? Int,
              planned >= 1
        else { return nil }
        return planned
    }

    /// How many of this slot's sets are already logged: the phone's entries and
    /// the wrist's own unconfirmed ones alike, which is what makes the next set
    /// the one whose index equals this count (I-4).
    private var setsHeld: Int {
        observations
            .filter { $0.payload["kind"] as? String == WatchObservationKind.set }
            .count
    }

    /// The slot the surface shows while a swipe has settled but the engine has
    /// not yet moved to it (plan 52 D-5): named by the pager when a page settles
    /// and cleared when the session's own position has caught up. Nil shows the
    /// engine's current exercise.
    public var focusSlotId: String?

    /// The exercise the surface is about: the focused slot while one is named
    /// and still on the ladder, else the engine's current exercise.
    private var slot: [String: Any]? {
        if let focusSlotId,
           let focused = engine.session?.exercises.first(where: { entry in
               ((entry["sessionExerciseId"] as? String)
                   ?? WatchCatalogExercise(slot: entry)?.slotId) == focusSlotId
           }) {
            return focused
        }
        return engine.currentExercise
    }

    /// Whether the surface shows an exercise the engine has not reached yet (a
    /// swipe has settled and its select is still landing). A clock must not be
    /// started against it: the landing may still be refused (plan 52 review).
    private var isFocusAheadOfEngine: Bool {
        guard let focusSlotId else { return false }
        let current = engine.currentExercise
        let currentId = (current?["sessionExerciseId"] as? String)
            ?? current.flatMap { WatchCatalogExercise(slot: $0)?.slotId }
        return currentId != focusSlotId
    }

    /// The slot the dialled numbers belong to; a session with no exercise yet
    /// keeps them under the empty key until the first pick.
    private var dialledKey: String { slot?["sessionExerciseId"] as? String ?? "" }

    private var capabilities: [String] {
        (slot?["capabilities"] as? [String]) ?? []
    }

    /// The metrics the effort kind calls for, minus the ones the exercise
    /// cannot fill: a run that covers no distance has no distance row. A set
    /// always offers its weight: on an exercise without `load` (a push-up, an
    /// ab wheel) it is the added weight, or, negative, the assist, as on the
    /// phone, which keeps it in the set's extra-weight row (plans 52c, 52d).
    ///
    /// Extra load is the exception: `EffortDefaults` gives a drill its
    /// extra-weight row whether or not the exercise carries `load`, because
    /// band assist is assistance rather than load.
    ///
    /// A distance is never the user's to dial on the wrist: its row exists only
    /// while it is measured (plan 93 D-1).
    private var metricKeys: [String] {
        let prescribed = Self.metricKeysByKind[effortKind] ?? []
        return prescribed.filter { metricKey in
            if metricKey == WatchMetricKey.distance, !isMeasured(metricKey) { return false }
            switch capability(for: metricKey) {
            case let capability?: return capabilities.contains(capability)
            case nil: return true
            }
        }
    }

    /// The capability a metric depends on, or nil when it can always be offered.
    private func capability(for metricKey: String) -> String? {
        switch metricKey {
        case WatchMetricKey.distance: return "distance"
        default: return nil
        }
    }

    private func field(for metricKey: String) -> WatchMetricField {
        let measured = isMeasured(metricKey)
        let value = measured
            ? measuredValue(for: metricKey)
            : dialled[dialledKey]?[metricKey] ?? initialValue(for: metricKey)
        return WatchMetricField(
            metricKey: metricKey,
            label: label(for: metricKey),
            value: value,
            displayValue: displayValue(for: metricKey, value: value),
            step: WatchMetricStepping.step(for: metricKey, units: units),
            unitLabel: unitLabel(for: metricKey),
            isMeasured: measured,
            fineStep: WatchMetricStepping.fineStep(for: metricKey, units: units)
        )
    }

    /// Whether a sensor, rather than the user, is keeping `metricKey`: the
    /// distance is measured only while the location subscription runs AND the
    /// running effort's own window has covered something (D-2205). A
    /// subscription with no movement in the window — indoors, no fix, a still
    /// watch — measures nothing, and the distance row is not shown (plan 93 D-1).
    private func isMeasured(_ metricKey: String) -> Bool {
        metricKey == WatchMetricKey.distance
            && isMeasuringDistance
            && windowDistanceMeters() > 0
    }

    /// The metres the running effort's own window has covered so far, or zero
    /// before Start: nothing is measured until the effort has a clock to
    /// measure inside (D-2205).
    private func windowDistanceMeters() -> Double {
        guard let timer = workTimer else { return 0 }
        return windowMeters(from: timer.startedAt, through: clock())
    }

    /// What the sensors have measured for `metricKey`, or zero before the first
    /// reading lands. The distance is the EFFORT's metres — its own window —
    /// not `readings.distanceMeters`'s session total (D-2205, plan 93 D-2).
    private func measuredValue(for metricKey: String) -> Double {
        guard metricKey == WatchMetricKey.distance else { return 0 }
        return windowDistanceMeters()
    }

    /// Where a value starts: what was logged last for this exercise, or what
    /// the effort kind prescribes when nothing has been.
    private func initialValue(for metricKey: String) -> Double {
        switch metricKey {
        case WatchMetricKey.rounds:
            return Double(nextRoundNumber)
        case WatchMetricKey.roundDuration:
            // A period's length is the planned one: there is no "last logged"
            // number to read (a round's event carries a window, not a length)
            // and the target is zero, which would print 0:00.
            guard let countdown = engine.timerFor(WatchTimerKind.round),
                  countdown.state != WatchTimerState.stopped,
                  let planned = countdown.plannedDurationMs
            else { return Double(plannedRoundMs) / 1000 }
            return Double(planned) / 1000
        case WatchMetricKey.duration, WatchMetricKey.distance:
            // Measured work starts empty: the next run or ride is timed from
            // zero (S-002). A hold is prescribed rather than measured, so it
            // carries the length of the last one over. A distance the sensors are
            // keeping never reaches here — `field(for:)` resolves it first.
            if effortKind == WatchEffortKind.timed { return 0 }
            return lastLogged(metricKey) ?? target(for: metricKey)
        default:
            // A set the phone planned the rows of starts from the row that set
            // number holds, not from what the last set logged: the prescription
            // is the phone's, and the wrist dials from it (A2). Past the planned
            // rows, or for a row with no `reps`, the chain below still stands; a
            // row with no `loadKg` is a planned load of 0 — never the last
            // logged load.
            if let planned = plannedSets, setsHeld < planned.count {
                let row = planned[setsHeld]
                switch metricKey {
                case WatchMetricKey.reps:
                    if let reps = (row["reps"] as? NSNumber)?.doubleValue { return reps }
                case WatchMetricKey.weight:
                    return (row["loadKg"] as? NSNumber)?.doubleValue ?? 0
                default:
                    break
                }
            }
            return lastLogged(metricKey) ?? target(for: metricKey)
        }
    }

    /// What the previous effort of this kind logged for `metricKey`, or nil
    /// when this is the first.
    private func lastLogged(_ metricKey: String) -> Double? {
        for observation in observations.reversed() {
            guard observation.payload["kind"] as? String == eventKind else { continue }
            if let value = value(in: observation.payload, for: metricKey) { return value }
        }
        return nil
    }

    /// The protocol field `metricKey` lives in, read back as canonical units.
    private func value(in event: [String: Any], for metricKey: String) -> Double? {
        if metricKey == WatchMetricKey.duration { return durationSeconds(in: event) }

        guard let field = protocolField(for: metricKey) else { return nil }
        switch event[field] {
        case let number as Double: return number
        case let number as Int: return Double(number)
        case let number as NSNumber: return number.doubleValue
        default: return nil
        }
    }

    /// A timed or held entry's length, which the protocol carries as a window
    /// rather than as a number.
    private func durationSeconds(in event: [String: Any]) -> Double? {
        guard let started = event["startedAt"] as? String,
              let ended = event["endedAt"] as? String,
              let startedAt = parseIso(started),
              let endedAt = parseIso(ended)
        else { return nil }
        return endedAt.timeIntervalSince(startedAt)
    }

    private func parseIso(_ text: String) -> Date? {
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let parsed = withFraction.date(from: text) { return parsed }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }

    /// The starting value `EffortDefaults` prescribes for `metricKey`.
    private func target(for metricKey: String) -> Double {
        Self.targetsByKind[effortKind]?[metricKey] ?? 0
    }

    private func label(for metricKey: String) -> String {
        switch metricKey {
        case WatchMetricKey.reps: return "Reps"
        case WatchMetricKey.weight: return "Load"
        case WatchMetricKey.duration:
            return effortKind == WatchEffortKind.drill ? "Hold Time" : "Duration"
        case WatchMetricKey.distance: return "Distance"
        case WatchMetricKey.rounds: return roundsLabel
        case WatchMetricKey.roundDuration:
            return engine.session?.modality == "sports" ? "Period length" : "Round length"
        case WatchMetricKey.extraWeight: return "Load"
        default: return metricKey
        }
    }

    private func unitLabel(for metricKey: String) -> String {
        switch metricKey {
        case WatchMetricKey.weight, WatchMetricKey.extraWeight:
            return units.isPounds ? "lbs" : "kg"
        case WatchMetricKey.distance:
            return units.isMiles ? "mi" : "km"
        default:
            return ""
        }
    }

    /// The value as the wrist prints it, in the saved unit.
    private func displayValue(for metricKey: String, value: Double) -> String {
        switch metricKey {
        case WatchMetricKey.reps, WatchMetricKey.rounds:
            return String(Int(value.rounded()))
        case WatchMetricKey.duration, WatchMetricKey.roundDuration:
            return Self.clock(value)
        case WatchMetricKey.weight, WatchMetricKey.extraWeight:
            let converted = WatchMetricStepping.fromKilograms(
                value,
                unit: units.isPounds ? "lbs" : "kg"
            )
            // A signed zero is a zero: `-0.0` must not print as "-0.0".
            return String(format: "%.1f", converted == 0 ? 0 : converted)
        case WatchMetricKey.distance:
            let converted = value / WatchMetricStepping.metresPerUnit(units.distanceUnit)
            return String(format: "%.1f", converted)
        default:
            return String(value)
        }
    }

    /// Mirrors `OmniDateUtils.formatClock`: "m:ss", or "h:mm:ss" past the hour.
    public static func clock(_ seconds: Double) -> String {
        let total = Int(max(0, seconds).rounded())
        let remainder = total % 60
        let minutes = total / 60
        if minutes < 60 {
            return "\(minutes):\(String(format: "%02d", remainder))"
        }
        return "\(minutes / 60):\(String(format: "%02d", minutes % 60)):\(String(format: "%02d", remainder))"
    }

    // MARK: - Input

    /// Applies `detents` rotary steps to `metricKey` — positive turns the value
    /// up. An unknown metric, or one the exercise does not carry, does nothing —
    /// and neither does a metric a sensor is keeping: a measurement outranks a
    /// dial, so the row is read-only while it is being measured (S-002).
    /// `fine` is the Crown's step (plan 52); the buttons take the quick one.
    public func adjust(_ metricKey: String, detents: Double, fine: Bool = false) {
        guard let field = fields.first(where: { $0.metricKey == metricKey }),
              !field.isMeasured
        else { return }

        let adjusted = WatchMetricStepping.adjust(
            field.value,
            metricKey: metricKey,
            detents: detents,
            units: units,
            fine: fine
        )
        dialled[dialledKey, default: [:]][metricKey] = adjusted
        // D-3404: a period's length outlives the Log that clears `dialled`, so
        // the next period of this slot starts where this one was set.
        if metricKey == WatchMetricKey.roundDuration,
           let slotId = slot?["sessionExerciseId"] as? String {
            roundLengthOverrideSecs[slotId] = max(1, Int(adjusted.rounded()))
        }
    }

    // MARK: - Logging

    /// Confirms the effort: builds the protocol event, hands it to the engine,
    /// and starts whatever countdown the effort kind runs next.
    ///
    /// The event is stored before anything is emitted (the engine's contract),
    /// so a crash between the tap and the phone costs nothing.
    @discardableResult
    public func log(now instant: Date? = nil) async throws -> WatchObservationRecord {
        guard canLog, let slot else {
            throw WatchRecordError.malformed(
                "no exercise is in progress, so there is nothing to log"
            )
        }

        // D-1304: timed work is logged as the window its own clock ran, so there
        // is nothing to log until that clock has been started.
        if isTimedWork, workTimer == nil {
            throw WatchRecordError.malformed("start the effort first, then log it")
        }

        let loggedAt = instant ?? clock()
        let id = newId()
        // The slot being confirmed, read once: the awaits below can move the
        // session on, and the clear must reach the exercise this entry belongs to.
        let loggedKey = dialledKey
        var event: [String: Any] = [
            "entryId": id,
            "eventId": id,
            "kind": eventKind,
            "loggedAt": utcIso(loggedAt),
            "sessionExerciseId": slot["sessionExerciseId"] as? String ?? "",
            "exerciseId": slot["exerciseId"] as? String ?? "",
        ]
        for (field, value) in metricPayload(loggedAt: loggedAt) {
            event[field] = value
        }
        for (field, value) in sensorSummary(of: event) {
            event[field] = value
        }

        // D-162: a rest can never outlive the entry that follows it, whichever
        // path logs — a running rest ends at this log's instant, the same one
        // the new entry's own frame reports (D-223).
        if isResting { await endRest(at: loggedAt) }

        let stored = try await engine.appendObservation(event)
        // D-4: the verdict is a synchronous in-memory comparison against the
        // frame and the wrist's own bests — it cannot throw, await or change the
        // event, and it runs only on this path, so a set the phone mirrored in
        // never reaches it. A watch with no holder stays silent (D-3).
        let record = personalBests?.noteLogged(
            kind: event["kind"] as? String ?? "",
            exerciseId: event["exerciseId"] as? String ?? "",
            reps: event["reps"] as? Int ?? 0,
            loadKg: event["loadKg"] as? Double
        ) ?? false
        lastLogWasPersonalRecord = record
        if record {
            personalRecordBannerUntil = clock().addingTimeInterval(WatchPersonalRecordCopy.bannerSeconds)
        }
        dialled[loggedKey] = nil
        // D-1304: Log ends the clock at the instant the entry's own window ends
        // (D-223). A set has no clock; it starts its rest instead.
        if let kind = workTimerKind { _ = await engine.stopTimer(kind: kind, at: loggedAt) }
        await startFollowOnTimer()
        return stored
    }

    private var eventKind: String { WatchEffortKind.eventKind(effortKind) }

    /// The metrics of the effort just logged, in the protocol's field names.
    private func metricPayload(loggedAt: Date) -> [String: Any] {
        switch effortKind {
        case WatchEffortKind.round:
            let window = roundWindow(loggedAt: loggedAt)
            var payload: [String: Any] = [
                "startedAt": utcIso(window.startedAt),
                "endedAt": utcIso(window.endedAt),
                "roundNumber": nextRoundNumber,
            ]
            // The time the countdown spent paused, which the round's own
            // duration excludes (D-126). A round with no countdown was never
            // paused, and a pause of nothing is not sent.
            if let countdown = engine.timerFor(WatchTimerKind.round) {
                let paused = WatchSensorSummaries.pausedMs(
                    countdown,
                    windowStart: WatchSensorSummaries.wireInstant(window.startedAt),
                    windowEnd: WatchSensorSummaries.wireInstant(window.endedAt)
                )
                if paused > 0 { payload["pausedMs"] = paused }
            }
            return payload
        case WatchEffortKind.set:
            let reps = Int((value(of: WatchMetricKey.reps) ?? 1).rounded())
            var payload: [String: Any] = ["reps": max(1, reps)]
            // A negative load is a band assist and travels with its sign; at
            // exactly zero the key is absent, as unloaded work sends no load
            // claim (D-61).
            if let load = value(of: WatchMetricKey.weight), load != 0 { payload["loadKg"] = load }
            return payload
        case WatchEffortKind.timed:
            return windowPayload(loggedAt: loggedAt, coversDistance: true)
        default:
            // A drill: a held window, with the extra load the hold carried.
            var payload = windowPayload(loggedAt: loggedAt, coversDistance: false)
            if let extraLoad = value(of: WatchMetricKey.extraWeight), extraLoad != 0 {
                payload["extraLoadKg"] = extraLoad
            }
            return payload
        }
    }

    /// The window timed work or a hold was logged over: the work clock's own
    /// start to the log instant (D-1304). A distance is saved only when the
    /// wrist's sensors measured movement in the effort's own window (D-2205,
    /// plan 93 D-3); a distance GPS did not measure is entered afterwards on
    /// the phone. The number always travels with its source, and never alone
    /// (D-2206).
    private func windowPayload(loggedAt: Date, coversDistance: Bool) -> [String: Any] {
        let startedAt = workTimer?.startedAt ?? loggedAt
        var payload: [String: Any] = [
            "startedAt": utcIso(startedAt),
            "endedAt": utcIso(loggedAt),
        ]
        if coversDistance {
            let covered = isMeasuringDistance
                ? windowMeters(from: startedAt, through: loggedAt)
                : 0
            if covered > 0 {
                payload["distanceMeters"] = covered
                payload["distanceSource"] = "gps"
            }
        }
        return payload
    }

    /// The metres the wrist covered inside `(start, end]`, added up from the
    /// stored `gps` samples (D-2215).
    ///
    /// The chain begins at the baseline `cumulativeMeters(at: start)` — the
    /// newest sample at or before the window (D-2205, S-3214/S-3217) — and adds
    /// each sample forward in ascending sequence order: the sample AT the start
    /// instant is the baseline, the one AT the log instant is inside. A total
    /// smaller than the one before it means the location subscription restarted
    /// and the new total is the metres since the restart — the steps rule
    /// (D-125), which keeps an effort's distance when the counter resets
    /// mid-window instead of reading the drop as no movement.
    private func windowMeters(from start: Date, through end: Date) -> Double {
        var previous = cumulativeMeters(at: start)
        var total = 0.0
        for sample in engine.sensorSamples
            .filter({
                $0.kind == WatchSensorKind.gps
                    && $0.value.isFinite
                    && $0.recordedAt > start
                    && $0.recordedAt <= end
            })
            .sorted(by: { $0.sequence < $1.sequence })
        {
            total += sample.value >= previous ? sample.value - previous : sample.value
            previous = sample.value
        }
        return total
    }

    /// The baseline the distance chain starts from: the value of the newest
    /// stored `gps` sample at or before `instant`, or 0 when there is none
    /// (D-2205).
    ///
    /// Read back from the session's stored samples rather than from memory, so
    /// a relaunch between Start and Log changes nothing. The settled `distance`
    /// sample is not read: it is the session's total for the live readout, not
    /// any one effort's window.
    private func cumulativeMeters(at instant: Date) -> Double {
        var newest: WatchSensorSampleRecord?
        for sample in engine.sensorSamples
            where sample.kind == WatchSensorKind.gps
            && sample.value.isFinite
            && sample.recordedAt <= instant
        {
            // Two samples on one instant are resolved the way the engine
            // resolves them: the later stored row wins.
            if let existing = newest, existing.sequence >= sample.sequence { continue }
            newest = sample
        }
        return newest?.value ?? 0
    }

    /// A round's window. The countdown is the round's clock: while one is
    /// running, the round started with it and — if it reached zero — ended with
    /// it, however long the user took to look down. The D-1304 guard leaves a
    /// round effort no way here without a row, and `round` has no field to read a
    /// length from, so the fallback ends the window where the log happened rather
    /// than inventing one.
    private func roundWindow(loggedAt: Date) -> (startedAt: Date, endedAt: Date) {
        guard let countdown = engine.timerFor(WatchTimerKind.round) else {
            return (loggedAt, loggedAt)
        }

        let completed = remainingMs(countdown, now: loggedAt) == 0
        return (
            countdown.startedAt,
            completed ? (completionInstant(countdown) ?? loggedAt) : loggedAt
        )
    }

    private func value(of metricKey: String) -> Double? {
        fields.first(where: { $0.metricKey == metricKey })?.value
    }

    /// What the wrist measured over the entry's window, from the readings it
    /// has stored: heart rate for timed work, rounds and holds, and a step
    /// total for timed work only (D-121). Computed now, at log time, because
    /// the readings are pruned once the phone holds the session — and never
    /// again, so the event keeps the values it was logged with.
    ///
    /// The window is the event's own, read back from the timestamps it
    /// carries, so the summary covers exactly what the phone will read. A
    /// round leaves out the time its countdown was paused; a set carries
    /// nothing, because a set has no window of its own.
    private func sensorSummary(of event: [String: Any]) -> [String: Any] {
        guard let startedAt = try? parseUtcIso(event["startedAt"]),
              let endedAt = try? parseUtcIso(event["endedAt"])
        else { return [:] }

        let samples = engine.sensorSamples
        var summary: [String: Any] = [:]
        switch eventKind {
        case WatchObservationKind.timed:
            if let pair = WatchSensorSummaries.heartRate(samples, from: startedAt, through: endedAt) {
                summary.merge(pair.fields) { _, measured in measured }
            }
            if let steps = WatchSensorSummaries.steps(samples, from: startedAt, through: endedAt) {
                summary["steps"] = steps
            }
        case WatchObservationKind.round:
            let pauses = WatchSensorSummaries.pauses(
                of: engine.timerRows(WatchTimerKind.round),
                startedAt: startedAt,
                windowEnd: endedAt
            )
            if let pair = WatchSensorSummaries.heartRate(
                samples,
                from: startedAt,
                through: endedAt,
                excluding: pauses
            ) {
                summary.merge(pair.fields) { _, measured in measured }
            }
        case WatchObservationKind.hold:
            if let pair = WatchSensorSummaries.heartRate(samples, from: startedAt, through: endedAt) {
                summary.merge(pair.fields) { _, measured in measured }
            }
        default:
            break
        }
        return summary
    }

    /// The timer the effort kind runs next: every effort — a set, a timed
    /// entry, a hold or a period — starts a count-up rest with no length
    /// (D-160, D-3501), and the screen returns to logging only through the
    /// user's own Next, because the next effort is the user's own Start
    /// (D-1306: nothing here opens a next effort's clock).
    private func startFollowOnTimer() async {
        _ = try? await engine.startTimer(WatchTimerKind.rest)
    }

    /// The protocol field a metric key travels in. Values the protocol carries
    /// as a window rather than a field have none.
    private func protocolField(for metricKey: String) -> String? {
        switch metricKey {
        case WatchMetricKey.reps: return "reps"
        case WatchMetricKey.weight: return "loadKg"
        case WatchMetricKey.extraWeight: return "extraLoadKg"
        case WatchMetricKey.distance: return "distanceMeters"
        case WatchMetricKey.rounds: return "roundNumber"
        default: return nil
        }
    }
}
