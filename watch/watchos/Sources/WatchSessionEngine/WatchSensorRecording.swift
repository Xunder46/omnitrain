//
//  WatchSensorRecording.swift
//  WatchSessionEngine
//
//  Sensor recording: what the watch listens to while a session runs. Mirrors
//  `lib/watch/sensors/watch_sensor_recording.dart`.
//
//  Plan: `docs/plans/2026-07-13-11-d-watch-sensor-recording-plan.md`,
//  scenarios S-002, S-003, S-004 and S-006.
//
//  Two rules shape this layer:
//
//  1. **A reading is stored, not held.** Every sample goes into the same
//     append-only store as everything else, and the live readout is derived from
//     the newest stored row rather than from a field kept in memory. A kill
//     mid-run therefore costs the user nothing: what was measured is on disk.
//  2. **Denial is not failure.** A permission the user refused, or hardware the
//     device does not have, skips the subscription and nothing else. Logging is
//     the primary action of the watch and never depends on a sensor (S-006).
//
//  The workout seam has a real binding outside this module: `HealthKitWorkoutStore`
//  in the watch app target (`ios/OmniTrain Watch App/`), over `HKWorkoutSession`
//  and `HKLiveWorkoutBuilder`. The sensor seam does not — `WatchSessionSensors` has
//  no production caller, so its platform side is still only a test fake. Either
//  way this file stays free of the OS types so the behaviour is testable and
//  identical to the Flutter client's.
//

import Foundation

/// What the platform says about one sensor.
public enum WatchSensorPermission {
    /// The user has allowed it, and the hardware is there.
    case granted

    /// The user said no. Asking again is the platform's business, not the watch's.
    case denied

    /// There is nothing to ask: no radio, no sensor, no watch face for it.
    case unavailable
}

/// One location fix, reduced to the only thing a training session needs from it:
/// how far the user has covered in total.
///
/// The package stores no route geometry: this value carries distance only. A route for Apple Health is kept by `WatchRouteKeeper` (plan 68), a few points at a time, and leaves the watch only into HealthKit.
public struct WatchLocationFix: Equatable {
    /// Metres covered since the session started, cumulative — the platform
    /// already tracks the running total, and the wrist only has to carry it.
    public let distanceMeters: Double

    public init(distanceMeters: Double) {
        self.distanceMeters = distanceMeters
    }
}

/// The device's sensors, behind the one interface the watch is allowed to see.
public protocol WatchSensorSource {
    func heartRatePermission() async -> WatchSensorPermission

    func locationPermission() async -> WatchSensorPermission

    func stepsPermission() async -> WatchSensorPermission

    /// Beats per minute, as the sensor reports them.
    func heartRate() -> AsyncStream<Double>

    /// Location fixes, whenever the platform produces one.
    func location() -> AsyncStream<WatchLocationFix>

    /// The platform's step count since its workout began, cumulative: each
    /// value supersedes the one before (`WatchSensorKind.steps`).
    func steps() -> AsyncStream<Double>

    /// The platform workout's active energy since it began, cumulative
    /// kilocalories (`WatchSensorKind.activeEnergy`).
    func activeEnergyPermission() async -> WatchSensorPermission

    /// The platform's cumulative active energy, as its workout reports it.
    func activeEnergy() -> AsyncStream<Double>
}

/// The members the energy sensor adds are optional for the sources that
/// predate it: a source that does not implement them has nothing to read, so
/// the answer is `unavailable` and the stream carries no value (S-13476).
public extension WatchSensorSource {
    func activeEnergyPermission() async -> WatchSensorPermission { .unavailable }
    func activeEnergy() -> AsyncStream<Double> { AsyncStream { $0.finish() } }
}

/// What the sensors are reading right now, resolved together because a readout
/// shows them together.
public struct WatchSensorReadings {
    /// Nothing measured yet: the state a session starts in, and the state a view
    /// with no sensors at all stays in.
    public static let none = WatchSensorReadings()

    /// The newest stored beat, or nil when none has been recorded.
    public let heartRate: Double?

    /// A beat older than this many seconds is shown as "--" (plan 355 D-35501).
    public static let heartRateFreshSeconds: TimeInterval = 15

    /// When the newest beat was stored, or nil when none has been or the
    /// readings were built without one.
    public let heartRateAt: Date?

    /// Metres covered: the settled total once recording has stopped, and the
    /// latest fix while it runs.
    public let distanceMeters: Double?

    /// The platform workout's newest stored cumulative kilocalories, or nil
    /// when none has been recorded (plan 134e D-13480).
    public let activeEnergyKcal: Double?

    public init(
        heartRate: Double? = nil,
        heartRateAt: Date? = nil,
        distanceMeters: Double? = nil,
        activeEnergyKcal: Double? = nil
    ) {
        self.heartRate = heartRate
        self.heartRateAt = heartRateAt
        self.distanceMeters = distanceMeters
        self.activeEnergyKcal = activeEnergyKcal
    }
}

/// The sensors of a running session, writing what they read into the session's
/// own storage.
public final class WatchSensorRecorder {
    private let engine: WatchSessionEngine
    private let source: WatchSensorSource
    private let clock: () -> Date

    private var beatTask: Task<Void, Never>?
    private var fixTask: Task<Void, Never>?
    private var stepsTask: Task<Void, Never>?
    private var energyTask: Task<Void, Never>?

    /// Every write this recorder makes, one at a time and in arrival order.
    private let writes = WatchSensorWrites()

    /// Whether a location subscription is live. False for work that has no
    /// distance, and false when the user refused permission.
    public private(set) var isMeasuringDistance = false

    /// What the platform answered when this session asked for heart rate: nil
    /// until it was asked (plan 59, D-1). A refusal is shown by the logging
    /// header, not only skipped.
    public private(set) var heartRateAccess: WatchSensorPermission?

    /// The same for location, asked only for a session that can cover distance,
    /// so a lift leaves it nil.
    public private(set) var locationAccess: WatchSensorPermission?

    /// True once the permission has been read and was not granted, for this session.
    private var locationAnswered = false

    public init(
        engine: WatchSessionEngine,
        source: WatchSensorSource,
        clock: @escaping () -> Date = { Date() }
    ) {
        self.engine = engine
        self.source = source
        self.clock = clock
    }

    /// What the sensors are reading, as one resolution of stored rows.
    public var readings: WatchSensorReadings {
        let newest = engine.newestSensorSamples()
        return WatchSensorReadings(
            heartRate: newest[WatchSensorKind.heartRate]?.value,
            heartRateAt: newest[WatchSensorKind.heartRate]?.recordedAt,
            distanceMeters: newest[WatchSensorKind.distance]?.value
                ?? newest[WatchSensorKind.gps]?.value,
            activeEnergyKcal: newest[WatchSensorKind.activeEnergy]?.value
        )
    }

    /// Starts listening to whatever `session` calls for.
    ///
    /// Heart rate is recorded for every session that has a sensor to record it
    /// with, and so are steps. Location is recorded only when the exercise
    /// the user is on carries distance (plan 205: never the modality alone), so a
    /// lift does not drain the battery warming up a radio it will never use
    /// (S-001, S-002, S-4800).
    public func start(_ session: WatchSessionRecord) async {
        await startHeartRate()
        await startSteps()
        await startActiveEnergy()
        await startLocationIfNeeded(for: session)
    }

    /// Called when the session changes under the sensors (the user reached
    /// another exercise).
    ///
    /// The subscription is a latch: once the distance is being measured, a later
    /// exercise that cannot cover it changes nothing (S-4803).
    public func sessionChanged(_ session: WatchSessionRecord) async {
        await startLocationIfNeeded(for: session)
    }

    private func startLocationIfNeeded(for session: WatchSessionRecord) async {
        guard !isMeasuringDistance, !locationAnswered else { return }
        guard WatchGpsPolicy.isRequired(session) else { return }
        let answer = await source.locationPermission()
        locationAccess = answer
        guard answer == .granted else {
            locationAnswered = true
            return
        }

        isMeasuringDistance = true
        fixTask = consume(source.location()) { [weak self] fix in
            await self?.record(kind: WatchSensorKind.gps, value: fix.distanceMeters)
        }
    }

    /// Stops listening, and settles the session's distance.
    ///
    /// The settled total is written as a `distance` sample rather than left as
    /// the last fix: "what the session measured" is then one row the phone can
    /// read without replaying the GPS log, and a fix that arrived a metre before
    /// the user pressed finish does not have to be treated as the final answer.
    public func stop() async {
        beatTask?.cancel()
        fixTask?.cancel()
        stepsTask?.cancel()
        energyTask?.cancel()
        beatTask = nil
        fixTask = nil
        stepsTask = nil
        energyTask = nil
        locationAnswered = false
        heartRateAccess = nil
        locationAccess = nil

        guard isMeasuringDistance else { return }
        isMeasuringDistance = false

        // Settled behind any fix already on its way in, so the total is the
        // last fix that arrived rather than the last one written.
        await writes.enqueue { [engine] in
            guard let measured = engine.newestSensorSample(WatchSensorKind.gps)?.value else {
                return
            }
            await engine.appendSensorSample(kind: WatchSensorKind.distance, value: measured)
        }.value
    }

    private func startHeartRate() async {
        let answer = await source.heartRatePermission()
        heartRateAccess = answer
        guard answer == .granted else { return }
        beatTask = consume(source.heartRate()) { [weak self] beats in
            await self?.record(kind: WatchSensorKind.heartRate, value: beats)
        }
    }

    /// Steps are counted for every session the user allows it for, whatever its
    /// modality: a timed effort can happen in any session, and a timed entry is
    /// what carries a step total (D-125). They feed no readout — `readings` is
    /// the beat and the distance, as before.
    private func startSteps() async {
        guard await source.stepsPermission() == .granted else { return }
        stepsTask = consume(source.steps()) { [weak self] count in
            await self?.record(kind: WatchSensorKind.steps, value: count)
        }
    }

    /// Active energy is counted for every session the user allows it for,
    /// whatever its modality, and stored like steps (D-13471). The live readout
    /// reads the newest stored sample (D-13480); the session's total rides the
    /// end event too (D-13473).
    private func startActiveEnergy() async {
        guard await source.activeEnergyPermission() == .granted else { return }
        energyTask = consume(source.activeEnergy()) { [weak self] kilocalories in
            await self?.recordEnergy(kilocalories)
        }
    }

    /// Consumes `stream`, handing each element to `onElement`; the returned task
    /// is what `stop` cancels.
    private func consume<T>(
        _ stream: AsyncStream<T>,
        onElement: @escaping (T) async -> Void
    ) -> Task<Void, Never> {
        Task { for await element in stream { await onElement(element) } }
    }

    /// Stores one reading, stamped when it arrived (or at `at`, when the caller
    /// already picked the instant).
    private func record(kind: String, value: Double, at instant: Date? = nil) async {
        let recordedAt = instant ?? clock()
        await writes.enqueue { [engine] in
            await engine.appendSensorSample(kind: kind, value: value, recordedAt: recordedAt)
        }.value
    }

    /// Stores the energy count at the instant it arrived and announces the same
    /// reading with that instant (plan 135 D-13511), so the frame the phone gets
    /// is stamped with the row it sits beside.
    private func recordEnergy(_ kilocalories: Double) async {
        let instant = clock()
        await record(kind: WatchSensorKind.activeEnergy, value: kilocalories, at: instant)
        engine.announceEnergy(kilocalories: kilocalories, at: instant)
    }
}

/// A chain of writes, each starting only once the one before it has finished.
///
/// Every sensor streams on a task of its own, and since steps are counted in
/// every session there are always at least two streams — three on a run —
/// while the engine and its store are built for one writer. Chaining the
/// recorder's writes keeps them in arrival order and never concurrent, however
/// the platform happens to deliver them.
final class WatchSensorWrites {
    private let lock = NSLock()
    private var tail: Task<Void, Never>?

    /// Runs `work` after every write enqueued before it; await the returned
    /// task to wait for this one.
    func enqueue(_ work: @escaping () async -> Void) -> Task<Void, Never> {
        lock.lock()
        defer { lock.unlock() }

        let previous = tail
        let next = Task {
            await previous?.value
            await work()
        }
        tail = next
        return next
    }
}

/// Everything a session has running on the platform: its workout registration
/// and its sensors, started and stopped together.
///
/// One object rather than two so that no caller can remember to start the
/// sensors and forget the workout — the pairing is the behaviour.
public final class WatchSessionSensors {
    private let platform: WatchPlatformWorkout

    /// The recorder behind this session: what the live readout reads, and what
    /// `stop` settles the distance through.
    public let recorder: WatchSensorRecorder

    public init(platform: WatchPlatformWorkout, recorder: WatchSensorRecorder) {
        self.platform = platform
        self.recorder = recorder
    }

    /// Registers the session with the platform and starts its sensors.
    public func start(_ session: WatchSessionRecord) async {
        await platform.start(session)
        await recorder.start(session)
    }

    /// Stops the sensors and closes the platform workout.
    public func stop() async {
        await recorder.stop()
        await platform.end(saving: true)
    }

    /// Ends any workout a previous process left open. Call at launch, before
    /// anything starts.
    @discardableResult
    public func recoverInProgress() async -> [String] {
        await platform.recoverInProgress(saving: true)
    }
}
