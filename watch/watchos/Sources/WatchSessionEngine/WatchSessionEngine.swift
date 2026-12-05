//
//  WatchSessionEngine.swift
//  WatchSessionEngine
//
//  The watch session engine: one training session, no phone required. Mirrors
//  `lib/watch/session/watch_session_engine.dart` call for call, so the two
//  watch clients behave identically given the same input — which is what the
//  plan's parity criterion asks for.
//
//  Two invariants shape this class:
//
//  1. A logged set is never lost. Every observation reaches storage before
//     anything is emitted, and everything the engine needs to continue is read
//     back from storage by `restore()`. Nothing authoritative lives only in
//     memory, so a suspension, an OS kill, or a reboot costs the user nothing.
//  2. The watch never edits or deletes. The engine appends new rows; it cannot
//     rewrite one. Position and timer state advance by appending, and data is
//     dropped only through the store's prunes, each gated on a rule the store
//     states (`WatchSessionStore.swift`'s header lists them all).
//

import Combine
import Foundation

/// Where the engine hands the messages the watch owes the phone.
public typealias WatchMessageSink = ([String: Any]) -> Void

/// Thrown when a message fails protocol conformance. Nothing was persisted and
/// nothing was emitted: the message never existed.
public struct WatchEmissionRejected: Error, CustomStringConvertible {
    public let message: String
    public let rejections: [SyncProtocolRejection]

    public var description: String { message }
}

public final class WatchSessionEngine: ObservableObject {
    private let store: WatchSessionStore

    /// Serialises the five session-row writers (D-2). Each runs its whole body —
    /// the read of the session the watch is on, the awaited append, the write of
    /// it — inside this gate, so a phone message and a wrist change cannot both
    /// build a row from the same out-of-date copy.
    private let mutex = WatchAsyncMutex()

    private let onEmit: WatchMessageSink?
    private let validator: SyncProtocolValidator?
    private let clock: () -> Date
    private let newId: () -> String
    private let newSessionId: () -> String
    private let diagnostics: WatchDiagnosticsLog?

    /// Countdowns whose end has already been announced to the wrist, by
    /// `WatchTimerHaptics.countdownKey`. Kept here, not in a screen's model: the
    /// logging screen is rebuilt whenever the rest screen comes and goes, and a
    /// rebuilt model forgot what it had announced, so an expired period tapped
    /// again at Log and again at Next.
    var announcedCountdownKeys: Set<String> = []

    /// Record-id prefixes for the rows a message from the phone writes. The id
    /// is derived from the `changeId` (or `messageId`) that caused the row,
    /// which is what makes re-delivery a store no-op *and* what lets `restore`
    /// rebuild "already applied" from storage instead of from memory.
    private static let changePrefix = "chg-"
    /// D-15403: how far apart two end instants may be and still be the same
    /// instant. The phone and the wrist each stamp the end of one workout from
    /// their own clock, so a second or two between the stamps is skew, not a
    /// decision: only an end earlier by more than this replaces the held ending
    /// on its own. Mirrors `kEndSkewToleranceMs` in `lib/core/sync_protocol/end_skew.dart`.
    static let endSkewTolerance: TimeInterval = 2

    private static let snapshotPrefix = "snap-"
    static let timerPrefix = "tms-"
    static let lifecyclePrefix = "life-"

    /// Plan 317 (D-31701, D-31702): how long a phone snapshot may still echo
    /// the slot the wrist itself left and be held back from moving the position
    /// there — the one comparison in the snapshot protocol that spans the two
    /// devices' clocks (the snapshot's `sentAt` is the phone's, the remembered
    /// move the wrist's). Bounded by the window and by the echo's landing on the
    /// slot the wrist left, so skew can only ever decide an echo, never a real
    /// phone move.
    public static let positionEchoWindowMs = 10_000

    /// The session the watch is on and the rows it holds, behind one lock
    /// (`WatchEngineSessionState`): the gated writers and `restore` write them
    /// while every screen and prompt reads them on whatever thread the caller
    /// runs on (plan 162 D-16202). The same lock holds the structure changes
    /// already applied, by `changeId` — rebuilt from storage by `restore`, so a
    /// relaunch cannot apply one twice (PROTOCOL.md, authority rule 6) — and the
    /// `sentAt` of the newest snapshot applied (plan 63 D-6), which is what
    /// refuses an older one whole.
    private let state = WatchEngineSessionState()

    /// The stored observations and timer rows, behind a lock each: a phone
    /// frame's delivery task, a sensor stream and a logging tap write them while
    /// the screens read them on the main thread (`WatchEngineRowLogs`).
    private let observationLog = WatchObservationLog()
    private let timerLog = WatchTimerLog()

    /// The raw readings, behind one lock: the platform writes them on its own
    /// threads while the logging screen reads them on the main thread
    /// (`WatchSensorSampleLog`).
    private let storedSensorSamples = WatchSensorSampleLog()

    /// The phone's corrections to entries the watch holds, keyed by `entryId`,
    /// the ids it deleted, and the ones it **replaced** rather than corrected: a
    /// snapshot re-stated the id with a different `loggedAt`, which is a
    /// different entry reusing a minted number (D-113.3). A correction merges
    /// into the held payload; a replacement is the whole payload. The stored row
    /// is never rewritten — these are what `entries` folds in, behind one lock,
    /// because the delivery task writes them while the screens read them
    /// (`WatchEntryLensLog`).
    private let lensLog = WatchEntryLensLog()

    /// Every observation the phone has acknowledged, by record id — including
    /// the ones pruned since. A confirmation row outlives the observation it
    /// names, which is what lets "this session's end was acknowledged" and "this
    /// session already has one" be answered after a prune. Behind a lock, because
    /// a receipt writes it on the delivery task while the effort-rating prompt
    /// reads it on the main thread (`WatchAcknowledgementLog`).
    private let acknowledgementLog = WatchAcknowledgementLog()

    /// The two statuses a session ends in, and the source a session the wrist
    /// itself created carries.
    private static let terminalStatuses: Set<String> = [
        WatchSessionStatus.completed,
        WatchSessionStatus.abandoned,
    ]
    private static let wristSource = "watch"

    /// The slot a frame's running work timer says the wrist should be on (D-2).
    private struct JumpCandidate {
        let slotId: String
        let startedAt: Date
    }

    /// What adopting one frame's timers did: whether the store changed, and the
    /// slot the wrist should move to, nil when nothing names one (D-8).
    ///
    /// The jump is carried out, never performed here: the adopt pass runs inside
    /// the snapshot's mutex, and the select path takes that mutex again. Keeping
    /// the target in this value rather than in a field is what stops two
    /// overlapping frames from clobbering each other's jump (D-7).
    private struct TimerAdoption {
        var changed = false
        var jump: JumpCandidate?
    }

    public init(
        store: WatchSessionStore,
        onEmit: WatchMessageSink? = nil,
        validator: SyncProtocolValidator? = nil,
        clock: @escaping () -> Date = { Date() },
        idFactory: @escaping () -> String = { UUID().uuidString },
        sessionIdFactory: @escaping () -> String = { UUID().uuidString },
        diagnostics: WatchDiagnosticsLog? = nil
    ) {
        self.store = store
        self.onEmit = onEmit
        self.validator = validator
        self.clock = clock
        self.newId = idFactory
        self.newSessionId = sessionIdFactory
        self.diagnostics = diagnostics
    }

    // MARK: - Restore

    /// Rebuilds the in-progress session from storage. Call on launch and after
    /// any suspension: what comes back is what the watch knew at kill time,
    /// because nothing else was ever authoritative.
    public func restore() async {
        let contents = await store.readLaunch()
        let restored = contents.sessions.max { $0.sequence < $1.sequence }
        let appliedChangeIds = Set(
            contents.sessions
                .filter { $0.recordId.hasPrefix(Self.changePrefix) }
                .map { String($0.recordId.dropFirst(Self.changePrefix.count)) }
        )
        let newestSnapshotAt = contents.sessions
            .filter { $0.recordId.hasPrefix(Self.snapshotPrefix) }
            .map(\.recordedAt)
            .max()

        // One acquisition for all four: a reader can never see the restored
        // session without the list, the applied changes or the watermark that
        // belong to it. No mutex is taken here (D-16203), so a writer's row
        // appended after `readAll` is clobbered exactly as before.
        state.fill(
            rows: contents.sessions,
            current: restored,
            appliedChangeIds: appliedChangeIds,
            newestSnapshotAt: newestSnapshotAt
        )
        observationLog.fill(with: contents.observations)
        timerLog.fill(with: contents.timers)
        storedSensorSamples.fill(with: contents.sensorSamples)
        acknowledgementLog.fill(with: Set(contents.confirmations.flatMap(\.observationIds)))

        // D-113.1: the deletion lens is read back from the newest row, so a
        // relaunch hides the same entries the killed process hid.
        lensLog.fill(hidden: Set(restored?.deletedEntryIds ?? []))
    }

    /// The newest session the store holds, read without restoring anything
    /// (plan 89 D-3): the launch's workout recovery asks it before `restore()`
    /// runs, so a stranded workout is ended before a restored session can open
    /// another. The same row `restore()` makes current.
    public func storedSession() async -> WatchSessionRecord? {
        await store.readLaunch().sessions.max { $0.sequence < $1.sequence }
    }

    // MARK: - Session state

    public var session: WatchSessionRecord? { state.record() }

    public var currentExercise: [String: Any]? { state.record()?.currentExercise }

    /// The current session's observations, in the order they were logged.
    ///
    /// The session id is read once per call, so a writer moving the engine to
    /// another session cannot make this filter answer the previous session's
    /// rows while the log has moved on (D-16205).
    public var observations: [WatchObservationRecord] {
        guard let sessionId = state.record()?.sessionId else { return [] }
        return observationLog.snapshot().filter { $0.sessionId == sessionId }
    }

    /// The readings the platform sensors produced for the current session, in
    /// the order they arrived.
    ///
    /// Read back from storage, never from a live subscription: the newest heart
    /// rate on the wrist is the newest row that reached the store, so a relaunch
    /// shows what the watch measured instead of starting from nothing.
    public var sensorSamples: [WatchSensorSampleRecord] {
        guard let sessionId = state.record()?.sessionId else { return [] }
        return storedSensorSamples.samples(forSession: sessionId)
    }

    /// How many readings of `kind` the session `sessionId` holds, without
    /// visiting any of them (S-15606): the pace window's cache key.
    func sensorSampleCount(forSession sessionId: String, kind: String) -> Int {
        storedSensorSamples.count(forSession: sessionId, kind: kind)
    }

    /// The number of stored reading rows the per-session reads have returned so
    /// far, for the test that bounds a tick's cost by a count rather than by wall
    /// time (S-15606). No production behaviour reads it.
    var sensorRowsVisitedForTesting: Int { storedSensorSamples.rowsVisitedForTesting }

    /// How many session rows the in-memory mirror holds, for the test that a
    /// concurrent reader never sees the mirror shrink (S-16203). No production
    /// behaviour reads it.
    var sessionRowCountForTesting: Int { state.rowCount }

    /// The newest reading of `kind` for the current session, or nil when there
    /// has been none.
    public func newestSensorSample(_ kind: String) -> WatchSensorSampleRecord? {
        newestSensorSamples()[kind]
    }

    /// The newest reading of each kind, keyed by `WatchSensorKind` — one pass
    /// over the session's samples.
    ///
    /// A readout needs several kinds at once (the beat, the distance, the pace
    /// that divides them) and it is rebuilt on a one-second tick, so the caller
    /// resolves the session's measurements once rather than scanning per value.
    public func newestSensorSamples() -> [String: WatchSensorSampleRecord] {
        guard let sessionId = state.record()?.sessionId else { return [:] }
        return storedSensorSamples.newest(forSession: sessionId)
    }

    /// The newest row for `kind`, which is the timer that applies.
    public func timerFor(_ kind: String) -> WatchTimerRecord? {
        newestTimer(kind: kind)
    }

    /// Every stored row of the current session's `kind` timers, oldest first:
    /// the history a round's pauses are read back from (D-122 c), where
    /// `timerFor` gives only the row that applies now.
    public func timerRows(_ kind: String) -> [WatchTimerRecord] {
        guard let sessionId = state.record()?.sessionId else { return [] }
        return timerLog
            .snapshot()
            .filter { $0.sessionId == sessionId && $0.kind == kind }
            .sorted { $0.sequence < $1.sequence }
    }

    /// The session's entries as the wrist shows them: the watch's own log plus
    /// the entries the phone sent, with the phone's corrections folded in and
    /// its deletions dropped, in the order they were logged.
    ///
    /// `observations` is the log as appended — nothing in it is ever rewritten.
    /// A correction is therefore a projection, not an edit, which is what keeps
    /// the store append-only and the phone the only side that can edit history.
    public var entries: [WatchObservationRecord] {
        guard let sessionId = state.record()?.sessionId else { return [] }
        return projectedEntries(sessionId)
    }

    /// `entries` for any session the store holds — what a session end
    /// summarises, whichever session the watch is on when it ends.
    private func projectedEntries(_ sessionId: String) -> [WatchObservationRecord] {
        let lens = lensLog.snapshot()
        return observationLog.snapshot()
            .filter { $0.sessionId == sessionId && !lens.deleted.contains($0.entryId) }
            .map { observation in
                guard let correction = lens.corrections[observation.entryId] else {
                    return observation
                }
                // D-113.3: a re-stated id with a new stamp **is** the whole
                // entry, so the held row's keys it does not carry are gone with
                // it.
                if lens.replaced.contains(observation.entryId) {
                    return observation.withPayload(correction)
                }
                return observation.withPayload(
                    observation.payload.merging(correction) { _, corrected in corrected }
                )
            }
            .sorted(by: Self.byLoggedAtThenEntryId)
    }

    /// The watch's live session as the phone's mirror reads it — the answer to
    /// a snapshot request. Nil when the watch has no session to report.
    ///
    /// Entries travel as `entries`, so a correction the phone sent is not echoed
    /// back as the original, and timers travel as wall-clock state: the phone
    /// derives remaining time from its own clock (PROTOCOL.md, "Timer state").
    public func sessionSnapshot(messageId: String? = nil) -> [String: Any]? {
        guard let session = state.record() else { return nil }

        var payload: [String: Any] = [
            "sessionId": session.sessionId,
            "revision": session.revision,
            "status": session.status,
            "currentExerciseIndex": session.currentExerciseIndex,
            "exercises": session.exercises,
            "entries": entries.map(\.payload),
            "timers": timersJson(),
        ]
        // Plan 204, D-20401: the session's modality travels when the row holds
        // one (never null, never empty), so the phone adopts a Cardio workout
        // as Cardio. The phone's own value is stamped on first hearing only
        // (D-12591) and is echoed back unchanged.
        if let modality = session.modality, !modality.isEmpty {
            payload["modality"] = modality
        }
        let envelope: [String: Any] = [
            "protocolVersion": SyncProtocolValidator.protocolVersion,
            "messageId": messageId ?? self.messageId(for: "snapshot-\(session.recordId)"),
            "sessionId": session.sessionId,
            "type": "session_snapshot",
            "origin": "watch",
            "sentAt": utcIso(clock()),
            "payload": payload,
        ]
        try? requireConformant(envelope)
        return envelope
    }

    // MARK: - Lifecycle

    /// Starts a session that needs no phone to run, and announces it.
    ///
    /// `exercises` are the protocol's `sessionExercise` slots — delivered by the
    /// phone when it can reach the watch, or supplied by the start paths (a
    /// routine's efforts, or the exercises the user just picked). They are
    /// persisted with the session so a relaunch knows what the position means.
    ///
    /// The session-started lifecycle event leaves through the same sink as every
    /// other message, so the phone's live mirror learns about a wrist-started
    /// session without being asked (S-006). One snapshot follows it, carrying the
    /// session's own shape: the lifecycle says the wrist started, the snapshot is
    /// what the phone's mirror adopts, and the order is the frame order D-91 fixes
    /// (S-100).
    @discardableResult
    public func createSession(
        modality: String?,
        source: String = "watch",
        exercises: [[String: Any]] = []
    ) async -> WatchSessionRecord {
        await mutex.exclusive {
            await createSessionExclusive(modality: modality, source: source, exercises: exercises)
        }
    }

    private func createSessionExclusive(
        modality: String?,
        source: String,
        exercises: [[String: Any]]
    ) async -> WatchSessionRecord {
        // The wrist runs one session at a time: a start that arrives while a
        // live session is held is refused and the held session is what the
        // caller gets back — same row, no lifecycle, no snapshot (D-171,
        // D-177). A session the wrist already ended does not hold the slot, so
        // the next start is free.
        if let held = state.record(), held.status == WatchSessionStatus.active {
            return held
        }

        let now = clock()
        let row = WatchSessionRecord(
            recordId: newId(),
            sessionId: newSessionId(),
            recordedAt: now,
            startedAt: now,
            modality: modality,
            source: source,
            status: WatchSessionStatus.active,
            currentExerciseIndex: 0,
            exercises: exercises
        )

        let stored = await store.append(.session(row))
        let live = mirrored(stored.sessionRow ?? row)
        emitLifecycle(live, state: WatchLifecycleState.started)
        emitSnapshot()
        return live
    }

    /// Moves to the next exercise. The last exercise is the end of the ladder.
    @discardableResult
    public func advanceExercise() async -> WatchSessionRecord {
        let session = requireSession()
        let lastIndex = session.exercises.isEmpty ? 0 : session.exercises.count - 1
        return await transitionTo(
            currentExerciseIndex: min(session.currentExerciseIndex + 1, lastIndex),
            lifecycle: WatchLifecycleState.exerciseAdvanced
        )
    }

    /// Moves the session to the slot `slotId` names, the way a user picking it
    /// off the ladder would.
    ///
    /// The position is looked up in the session at the moment of the tap rather
    /// than carried by whatever was on screen, so a push that lands in between
    /// cannot leave the session on the wrong exercise. A slot the session no
    /// longer holds returns nil and changes nothing.
    @discardableResult
    public func selectExercise(slotId: String) async -> WatchSessionRecord? {
        guard let session = state.record(),
              let index = session.exercises.firstIndex(where: {
                  $0["sessionExerciseId"] as? String == slotId
              })
        else { return nil }

        return await transitionTo(
            currentExerciseIndex: Self.clampIndex(index, session.exercises.count),
            lifecycle: WatchLifecycleState.exerciseAdvanced
        )
    }

    /// Closes the session as done.
    @discardableResult
    public func finishSession() async -> WatchSessionRecord {
        await transitionTo(
            status: WatchSessionStatus.completed,
            lifecycle: WatchLifecycleState.completed
        )
    }

    /// Closes the session as given up on. Entries already logged stay logged.
    @discardableResult
    public func abandonSession() async -> WatchSessionRecord {
        await transitionTo(
            status: WatchSessionStatus.abandoned,
            lifecycle: WatchLifecycleState.abandoned
        )
    }

    /// Puts `slot` into the session's exercise ladder.
    ///
    /// A slot id already present is dropped rather than added twice, which is
    /// what makes a re-delivered push harmless (PROTOCOL.md, "Exercise
    /// identity"). `moveTo` decides where the position lands: the user's own
    /// pick moves the session to the new exercise, while a structure change the
    /// phone initiated leaves the user on the exercise they were logging — the
    /// rule `lib/core/sync_protocol/session_reconciler.dart` applies to it.
    ///
    /// `announce` tells the wrist's own add from the phone's: the user's add
    /// announces the new shape with a snapshot whose `revision` has moved, while
    /// a slot the phone pushed applies quietly — the phone wrote it, so the phone
    /// is the one that reports it (D-91).
    @discardableResult
    public func insertExercise(
        _ slot: [String: Any],
        atIndex: Int? = nil,
        moveTo: Bool = false,
        announce: Bool = true
    ) async -> WatchSessionRecord {
        let session = requireSession()
        if let slotId = slot["sessionExerciseId"] as? String,
           session.exercises.contains(where: { $0["sessionExerciseId"] as? String == slotId }) {
            return session
        }

        let index = Self.insertionIndex(atIndex ?? session.exercises.count, session.exercises.count)
        var exercises = session.exercises
        exercises.insert(slot, at: index)

        let live = await transitionTo(
            currentExerciseIndex: Self.positionAfterInsert(
                currentIndex: session.currentExerciseIndex,
                insertedAt: index,
                moveTo: moveTo,
                wasEmpty: session.exercises.isEmpty
            ),
            exercises: exercises,
            lifecycle: nil,
            revision: announce ? session.revision + 1 : nil
        )
        if announce { emitSnapshot() }
        return live
    }

    /// Applies an `exercise_push` from the phone: the slot it names lands at the
    /// position it names, and the user stays on the exercise they were logging.
    ///
    /// A message the watch cannot read is refused whole — no half-applied edit.
    /// A readable push that arrives with no session to land in is dropped: a
    /// wrist that never started a workout has no ladder to put it on, and the
    /// next sync is what brings the two devices back together. The push is not
    /// queued and nothing is created for it. It never announces itself back
    /// either: the phone wrote the slot, and a wrist snapshot answering it would
    /// be the wrist claiming a change it did not make (D-91).
    @discardableResult
    public func applyExercisePush(_ envelope: [String: Any]) async throws -> WatchSessionRecord? {
        try requireConformingIncoming(envelope)
        guard guardSession(envelope) else { return nil }
        let payload = (envelope["payload"] as? [String: Any]) ?? [:]
        return await insertExercise(
            (payload["exercise"] as? [String: Any]) ?? [:],
            atIndex: (payload["insertAtIndex"] as? NSNumber)?.intValue,
            announce: false
        )
    }

    // MARK: - Messages from the phone

    /// Applies one message from the phone to the live session.
    ///
    /// This is the watch's half of the reconciliation contract: the same
    /// messages the phone's reference reconciler
    /// (`lib/core/sync_protocol/session_reconciler.dart`) applies, applied to
    /// the append-only store instead of to memory. Applying the same message
    /// twice changes nothing — structure changes are keyed by `changeId`, and
    /// every row a message writes carries an id derived from the message itself.
    ///
    /// Returns true when the message changed something the watch holds, false
    /// when it had nothing for this session (reference data, or an observation —
    /// which only ever travels the other way). A message the watch cannot read is
    /// refused whole: `WatchEmissionRejected` is thrown and nothing is applied.
    @discardableResult
    public func applyMessage(_ envelope: [String: Any]) async throws -> Bool {
        switch envelope["type"] as? String {
        case "session_snapshot":
            try requireConformingIncoming(envelope)
            return await applySnapshot(envelope)
        case "structure_change":
            try requireConformingIncoming(envelope)
            return await applyStructureChange(envelope)
        case "session_lifecycle":
            try requireConformingIncoming(envelope)
            return await applyLifecycle(envelope)
        case "timer_state":
            try requireConformingIncoming(envelope)
            return await applyTimerState(envelope)
        case "exercise_push":
            let before = state.record()?.recordId
            _ = try await applyExercisePush(envelope)
            return state.record()?.recordId != before
        case "observations_up":
            // The watch's own product; a phone has no business sending one. It
            // is still read, so a peer speaking another version is refused here
            // rather than quietly ignored (PROTOCOL.md, "Versioning policy").
            try requireConformingIncoming(envelope)
            return false
        case "receipt":
            try requireConformingIncoming(envelope)
            return await applyReceipt(envelope)
        default:
            return false
        }
    }

    /// A snapshot replaces structure, status, position, revision, and timer
    /// state; entries merge by `entryId` (PROTOCOL.md, "Idempotency and
    /// reconciliation").
    ///
    /// Merging is what makes a wrist log survive the phone's snapshot: an
    /// observation the phone has not seen is still the watch's, and the entries
    /// the snapshot carries are the phone's — stored here as confirmed, because
    /// the phone obviously has them. The snapshot is also the receipt for the
    /// observations it does carry: the watch may drop them.
    private func applySnapshot(_ envelope: [String: Any]) async -> Bool {
        let outcome = await mutex.exclusive { await applySnapshotExclusive(envelope) }
        // D-7: the jump runs after the mutex is released, because the select
        // path takes it again and `WatchAsyncMutex` is not reentrant. The
        // active-session gate (D-6) was checked when the target was collected:
        // a lifecycle frame landing before this line can at worst move a
        // just-finished session's position, and `selectExercise` re-validates
        // the slot against the held session.
        if let jump = outcome?.jump {
            await selectExercise(slotId: jump.slotId)
        }
        return outcome != nil
    }

    /// Applies the snapshot, or returns nil when it was refused whole.
    ///
    /// A snapshot that applied reports true whatever its timers did: the message
    /// changed the session, and nil is reserved for a refusal.
    private func applySnapshotExclusive(_ envelope: [String: Any]) async -> TimerAdoption? {
        let payload = (envelope["payload"] as? [String: Any]) ?? [:]
        guard let sessionId = payload["sessionId"] as? String,
              let messageId = envelope["messageId"] as? String,
              let sentAt = try? parseUtcIso(envelope["sentAt"])
        else { return nil }

        // An older state arriving late changes nothing, not even an entry or a
        // tombstone (plan 63 D-1, D-6): the newest snapshot already applied
        // speaks for the session. The watermark is read once, from the box, and
        // named as it was while it was the engine's own field (S-9315 scans this
        // line).
        let newestSnapshotAt = state.snapshotWatermark()
        if let newest = newestSnapshotAt, sentAt < newest { return nil }

        let exercises = (payload["exercises"] as? [[String: Any]]) ?? []
        let entryMaps = (payload["entries"] as? [[String: Any]]) ?? []
        let named = state.record()
        let existing = named?.sessionId == sessionId ? named : nil
        let status = (payload["status"] as? String) ?? WatchSessionStatus.active

        // D-15101: a snapshot naming a session the wrist has already ended may
        // never bring it back — not while the wrist runs a workout of its own
        // (D-78), and not while it holds only an ended one, or nothing current
        // at all. Its entries are the only news such a frame can carry, and
        // they merge (D-14605); no row, status, structure, revision or timer
        // changes. Like the D-78 guard, this runs before `captureSessionEnd`,
        // so a late snapshot ends nothing.
        if existing == nil, holdsTerminalRow(sessionId) {
            return await mergeLateEntries(sessionId, entryMaps) ? TimerAdoption() : nil
        }

        // A snapshot naming another session is refused whole while the wrist is
        // running a workout of its own: the user is in the middle of it, and
        // nothing — no end, no row, no message — may come of a frame that is not
        // about it (D-78). The same snapshot still applies when the wrist holds
        // nothing, or holds a session that has already ended: that is the
        // ordinary case of the phone's next workout arriving. The guard runs
        // before `captureSessionEnd`, so a refused snapshot ends nothing. And
        // when the session it names has already ended, its entries are the only
        // news such a frame can carry (D-14605).
        if let held = state.record(),
           held.status == WatchSessionStatus.active,
           !held.exercises.isEmpty,
           held.sessionId != sessionId {
            guard holdsTerminalRow(sessionId) else { return nil }
            return await mergeLateEntries(sessionId, entryMaps) ? TimerAdoption() : nil
        }

        // D-113.2: an entry the snapshot carries exists, so its tombstone is
        // cleared — here, before the row that records this state is written,
        // since that row is what `restore` reads the lens back from.
        for entry in entryMaps {
            unhideTheIdTheSnapshotNames(entry)
        }

        // D-14601: an ended session stays ended. A snapshot keeps the held
        // terminal status against an `active` payload status, and a terminal
        // payload status replaces the held one only when its instant — the
        // snapshot's `sentAt`, the D-120 end moment — is earlier than the held
        // terminal row's, or the two share an instant and the tie-break applies.
        // D-15403: "an instant" means within `endSkewTolerance` — two clocks
        // stamping one workout's end land a second or two apart — so only an
        // end earlier by more than the tolerance replaces on its own.
        let terminalHeld = existing.map { Self.isTerminal($0.status) } ?? false
        var replacing = false
        if let existing, terminalHeld, Self.isTerminal(status) {
            let order = Self.orderEnds(
                incoming: sentAt,
                held: existing.recordedAt,
                sameStatus: status == existing.status
            )
            replacing = order == .earlier
                || (order == .tied
                    && Self.incomingEndWinsATie(
                        held: existing,
                        incomingStatus: status,
                        incomingMessageId: messageId
                    ))
        }
        let rowStatus = terminalHeld && !replacing ? existing?.status ?? status : status
        let rowRecordedAt = terminalHeld && !replacing ? existing?.recordedAt ?? sentAt : sentAt

        // A phone snapshot can be what ends a session the wrist created; its
        // end is the moment the phone sent it (D-120).
        await captureSessionEnd(sessionId, status: rowStatus, endedAt: rowRecordedAt)

        // First hearing only (plan 125d D-12591/D-12592): the phone's session modality is stamped only on the
        // snapshot that CREATES the wrist row for this session. A held session keeps the value it has
        // (nil stays nil: no mid-workout location prompt, round-word flip or half-changed workout), and a
        // snapshot with a different, absent, null or bad key never overrides or nulls it.
        let snapshotFocus = existing == nil ? WatchActivityTypes.knownModality(payload["modality"]) : nil

        await storeSessionRow(
            WatchSessionRecord(
                recordId: "\(Self.snapshotPrefix)\(messageId)",
                sessionId: sessionId,
                recordedAt: rowRecordedAt,
                startedAt: existing?.startedAt
                    ?? Self.startedAtOf(entryMaps, fallback: sentAt),
                modality: existing?.modality ?? snapshotFocus,
                source: existing?.source ?? "phone",
                status: rowStatus,
                currentExerciseIndex: positionAfterEcho(
                    held: existing,
                    ladder: exercises,
                    snapshotIndex: (payload["currentExerciseIndex"] as? NSNumber)?.intValue ?? 0,
                    sentAt: sentAt,
                    sessionId: sessionId
                ),
                exercises: exercises,
                revision: (payload["revision"] as? NSNumber)?.intValue ?? 0
            )
        )
        // The watermark rises after the row is stored, so a snapshot that lands
        // between this frame's gate and this line still leaves the newest of the
        // two in place (never lowered).
        state.advanceSnapshot(sentAt: sentAt)

        for entry in entryMaps {
            await storeSnapshotEntry(sessionId, entry)
        }
        _ = await confirmObservations(entryMaps.compactMap { $0["entryId"] as? String })
        let timers = (payload["timers"] as? [String: Any]) ?? [:]
        let adopted = await adoptTimers(
            // A session that has ended runs no timer, so a snapshot may clear one and
            // never start one (D-14603, D-14604) — whether the held row already ended
            // or this very snapshot is the one that ends it.
            Self.isTerminal(rowStatus) ? Self.namedNullTimers(timers) : timers,
            sessionId: sessionId,
            messageId: messageId,
            recordedAt: sentAt,
            authoritative: true
        )
        // The phone's snapshot can close what the rating prompt asks about (42b):
        // the state forward in `WatchEffortRatingState` redraws an open prompt.
        objectWillChange.send()
        return adopted
    }

    /// The position a snapshot is applied with: its own, unless it echoes the
    /// slot the wrist just left (plan 317, D-31701) inside the echo window —
    /// then the wrist keeps its own slot, looked up in the snapshot's ladder.
    /// Everything else about the snapshot applies exactly as today. Notes a held
    /// position once (D-31704).
    private func positionAfterEcho(
        held: WatchSessionRecord?,
        ladder: [[String: Any]],
        snapshotIndex: Int,
        sentAt: Date,
        sessionId: String
    ) -> Int {
        let own = Self.clampIndex(snapshotIndex, ladder.count)
        guard let held,
              let echoed = Self.slotId(in: ladder, at: own),
              let mine = Self.slotId(in: held.exercises, at: held.currentExerciseIndex),
              echoed != mine,
              let leftAt = state.latestLeave(sessionId: sessionId, slotId: echoed),
              wholeMilliseconds(sentAt) - wholeMilliseconds(leftAt) < Int64(Self.positionEchoWindowMs),
              let kept = ladder.firstIndex(where: { ($0["sessionExerciseId"] as? String) == mine })
        else { return own }
        diagnostics?.note("position_kept", session: sessionId, detail: "kept=\(mine) echo=\(echoed)")
        return kept
    }

    /// Merges the entries of a snapshot whose session the wrist does not hold but
    /// has already ended (D-14605): the entries are the only news such a frame
    /// can carry. No row, no status, no structure, no revision, and no
    /// confirmation — the session it describes is over and not the one the user
    /// is in. Union by `entryId` is what keeps a re-stated set from doubling
    /// (D-14606).
    private func mergeLateEntries(
        _ sessionId: String,
        _ entryMaps: [[String: Any]]
    ) async -> Bool {
        let rows = observationLog.count
        let corrections = lensLog.correctionCount
        for entry in entryMaps {
            await storeSnapshotEntry(sessionId, entry)
        }
        return observationLog.count != rows || lensLog.correctionCount != corrections
    }

    /// Whether any row the wrist holds for `sessionId` has ended it — the test
    /// that makes a late snapshot's entries worth merging (D-14605).
    private func holdsTerminalRow(_ sessionId: String) -> Bool {
        for row in state.rows() where row.sessionId == sessionId {
            if Self.isTerminal(row.status) { return true }
        }
        return false
    }

    /// The kinds `timers` names as null, and nothing else: all a session that
    /// has ended may take from a late frame (D-14603).
    private static func namedNullTimers(_ timers: [String: Any]) -> [String: Any] {
        var nulls: [String: Any] = [:]
        for (kind, value) in timers where value is NSNull {
            nulls[kind] = value
        }
        return nulls
    }

    /// How an incoming end orders against the held one (D-15403). Two ends of
    /// DIFFERENT status are compared through `endSkewTolerance` — within it they
    /// are `.tied`, so skew between two clocks never deletes a finished workout;
    /// two ends of the SAME status are compared exactly, as before the
    /// tolerance, so the earlier wins deterministically and only an exactly
    /// equal pair reaches the messageId tie-break (S-15411). Mirrors
    /// `orderEnds` in `lib/core/sync_protocol/end_skew.dart`.
    enum EndOrder { case earlier, tied, later }

    static func orderEnds(incoming: Date, held: Date, sameStatus: Bool) -> EndOrder {
        if sameStatus {
            if incoming < held { return .earlier }
            if incoming == held { return .tied }
            return .later
        }
        if incoming < held.addingTimeInterval(-endSkewTolerance) { return .earlier }
        if abs(incoming.timeIntervalSince(held)) <= endSkewTolerance { return .tied }
        return .later
    }

    /// Whether an ending that arrives at the same instant as the held one
    /// replaces it (D-14601 as amended by the lead review): `completed` wins a
    /// tie, so a finished workout is never deleted by a discard that lands at
    /// the same instant, and a still-tied pair resolves on the lexicographically
    /// smaller messageId — the order the phone's reconciler applies too, so both
    /// sides keep the same ending whatever order the frames arrived in.
    private static func incomingEndWinsATie(
        held: WatchSessionRecord,
        incomingStatus: String,
        incomingMessageId: String
    ) -> Bool {
        if incomingStatus != held.status {
            return incomingStatus == WatchSessionStatus.completed
        }
        guard let heldMessageId = messageIdOf(held) else { return false }
        return incomingMessageId < heldMessageId
    }

    /// The message a phone-written row derives from, or nil for a row the wrist
    /// wrote itself (its own end carries no message id).
    private static func messageIdOf(_ row: WatchSessionRecord) -> String? {
        for prefix in [lifecyclePrefix, snapshotPrefix] where row.recordId.hasPrefix(prefix) {
            return String(row.recordId.dropFirst(prefix.count))
        }
        return nil
    }

    /// Whether `status` is one a session never leaves (D-14601).
    private static func isTerminal(_ status: String) -> Bool {
        terminalStatuses.contains(status)
    }

    /// Applies one structure change: the ladder, the position that follows from
    /// it, and the phone's corrections to entries the watch holds.
    ///
    /// A slot that is already present is left alone (a re-delivered push must
    /// not duplicate it), a removed slot never takes its entries with it, and a
    /// swap keeps the slot's id so entries logged against it still point at it.
    private func applyStructureChange(_ envelope: [String: Any]) async -> Bool {
        await mutex.exclusive { await applyStructureChangeExclusive(envelope) }
    }

    private func applyStructureChangeExclusive(_ envelope: [String: Any]) async -> Bool {
        let payload = (envelope["payload"] as? [String: Any]) ?? [:]
        guard guardSession(envelope),
              let session = state.record(),
              let changeId = payload["changeId"] as? String
        else { return false }
        guard state.firstApply(changeId: changeId) else { return false }

        let ladder = ladderAfter(
            exercises: session.exercises,
            index: session.currentExerciseIndex,
            changes: (payload["changes"] as? [[String: Any]]) ?? []
        )

        await storeSessionRow(
            WatchSessionRecord(
                recordId: "\(Self.changePrefix)\(changeId)",
                sessionId: session.sessionId,
                recordedAt: clock(),
                startedAt: session.startedAt,
                modality: session.modality,
                source: session.source,
                status: session.status,
                currentExerciseIndex: ladder.index,
                exercises: ladder.exercises,
                revision: session.revision + 1
            )
        )
        return true
    }

    /// Applies a lifecycle message from the phone: the first ending of a session
    /// is final, and an advanced position clamps to the ladder (D-14601).
    ///
    /// A session that has reached `completed` or `abandoned` never returns to
    /// `active`: a `started` — or a position change — for it is ignored whole (no
    /// row, no end), and a terminal state that arrived later than the held ending
    /// loses to it. An earlier end replaces the held one whatever its status
    /// (D-14630), because the earlier instant is the moment the workout actually
    /// ended; an equal instant goes to `completed`, then to the smaller
    /// `messageId` (D-14601).
    ///
    /// Nothing is echoed back — the phone is telling the watch what it decided,
    /// and answering it with the same news would be noise.
    private func applyLifecycle(_ envelope: [String: Any]) async -> Bool {
        await mutex.exclusive { await applyLifecycleExclusive(envelope) }
    }

    private func applyLifecycleExclusive(_ envelope: [String: Any]) async -> Bool {
        guard guardSession(envelope), let session = state.record() else { return false }

        let payload = (envelope["payload"] as? [String: Any]) ?? [:]
        let lifecycleState = payload["state"] as? String ?? ""
        let messageId = envelope["messageId"] as? String ?? newId()
        let sentAt = (try? parseUtcIso(envelope["sentAt"])) ?? clock()
        let status: String
        switch lifecycleState {
        case WatchLifecycleState.started: status = WatchSessionStatus.active
        case WatchLifecycleState.completed: status = WatchSessionStatus.completed
        case WatchLifecycleState.abandoned: status = WatchSessionStatus.abandoned
        default: status = session.status
        }
        let ends = lifecycleState == WatchLifecycleState.completed
            || lifecycleState == WatchLifecycleState.abandoned
        let at = (try? parseUtcIso(payload["at"])) ?? sentAt

        if Self.isTerminal(session.status) {
            if !ends { return false }
            // D-14630: the earlier end instant decides, whatever its status — a
            // discard the wrist stamped before the phone's completion is the
            // ending that was always the truth, and the finished workout must
            // not survive. A later or equal-instant ending loses unless the tie
            // arms the equal-instant tie-break (completed before abandoned, then
            // the smaller messageId, D-14601). D-15403: an instant within
            // `endSkewTolerance` of the held one is the same instant, so only an
            // end earlier by more than the tolerance replaces on its own.
            let order = Self.orderEnds(
                incoming: at,
                held: session.recordedAt,
                sameStatus: status == session.status
            )
            if order != .earlier {
                if !(order == .tied && Self.incomingEndWinsATie(
                    held: session,
                    incomingStatus: status,
                    incomingMessageId: messageId
                )) {
                    // The same end delivered again: applied (nothing to
                    // write), so the caller does not read the repeat as a
                    // refusal. A later end for the same session is refused
                    // whole (D-14601).
                    return order == .tied && status == session.status
                }
            }
        }

        let index = lifecycleState == WatchLifecycleState.exerciseAdvanced
            ? Self.clampIndex(
                (payload["exerciseIndex"] as? NSNumber)?.intValue ?? 0,
                session.exercises.count
            )
            : session.currentExerciseIndex

        if ends {
            // D-14603a: an end stops every timer of the session, under the id of
            // the message that named it — so a redelivered end stops nothing a
            // second time — and the same stop the wrist's own end runs.
            var nulls: [String: Any] = [:]
            for kind in WatchTimerKind.all {
                nulls[kind] = NSNull()
            }
            _ = await adoptTimers(
                nulls,
                sessionId: session.sessionId,
                messageId: messageId,
                recordedAt: at,
                authoritative: false
            )
        }

        // The phone ending a session the wrist created: its end is the moment
        // the message says it happened (D-120).
        await captureSessionEnd(session.sessionId, status: status, endedAt: at)

        await storeSessionRow(
            WatchSessionRecord(
                recordId: "\(Self.lifecyclePrefix)\(messageId)",
                sessionId: session.sessionId,
                // An ending row records the moment it claims, so the next end is
                // compared against the ending itself and not against its delivery
                // (D-14601).
                recordedAt: ends ? at : sentAt,
                startedAt: session.startedAt,
                modality: session.modality,
                source: session.source,
                status: status,
                currentExerciseIndex: index,
                exercises: session.exercises,
                revision: session.revision
            )
        )
        return true
    }

    /// Applies the phone's receipt: the observations behind `entryIds` are the
    /// phone's now, so the watch may stop re-sending them (PROTOCOL.md,
    /// "Idempotency and reconciliation").
    ///
    /// The receipt carries no sessionId on purpose: a standalone nutrition
    /// quick-log has no session to name, and `session_snapshot` is never the
    /// acknowledgement for one — the phone's mirror does not hold a nutrition
    /// session, so the entry would never come back that way.
    ///
    /// Returns true when it acknowledged something the watch still owed.
    private func applyReceipt(_ envelope: [String: Any]) async -> Bool {
        let payload = (envelope["payload"] as? [String: Any]) ?? [:]
        let entryIds = (payload["entryIds"] as? [Any] ?? []).compactMap { $0 as? String }
        guard !entryIds.isEmpty else { return false }
        let acknowledged = !(await confirmObservations(entryIds)).isEmpty
        // D-15601: the receipt that clears a finished workout's last owed entry
        // is what makes its readings safe to drop, so the release rides on the
        // phone's own receipt instead of waiting for the next launch — a wrist
        // can run for weeks without one. Receipts are rare, so the release runs
        // on this frame's turn; anything it misses the next launch prunes.
        if acknowledged { await pruneSettledSensorSamples() }
        return acknowledged
    }

    /// Applies an incremental timer update: the kinds it names are adopted or
    /// cleared, the kinds it does not name are left alone (PROTOCOL.md, "Timer
    /// state"). Only a snapshot is authoritative for timer state as a whole.
    private func applyTimerState(_ envelope: [String: Any]) async -> Bool {
        guard guardSession(envelope),
              let sessionId = envelope["sessionId"] as? String,
              let messageId = envelope["messageId"] as? String,
              let sentAt = try? parseUtcIso(envelope["sentAt"])
        else { return false }

        let payload = (envelope["payload"] as? [String: Any]) ?? [:]
        let timers = (payload["timers"] as? [String: Any]) ?? [:]
        let held = state.record()
        // D-14603: a session that has ended takes a `null` from a late frame and
        // nothing else — a running timer a phone still reports cannot restart one.
        let terminal = held != nil
            && held?.sessionId == sessionId
            && Self.isTerminal(held?.status ?? "")
        let adopted = await adoptTimers(
            terminal ? Self.namedNullTimers(timers) : timers,
            sessionId: sessionId,
            messageId: messageId,
            recordedAt: sentAt,
            authoritative: false
        )
        // D-7: this call runs outside the mutex, so the jump it names can take
        // the select path, which takes the mutex itself. The active-session
        // gate (D-6) was checked when the target was collected: a lifecycle
        // frame landing before this line can at worst move a just-finished
        // session's position, and `selectExercise` re-validates the slot
        // against the held session.
        if let jump = adopted.jump {
            await selectExercise(slotId: jump.slotId)
        }
        return adopted.changed
    }

    /// Adopts `timers` as the rows that apply. A kind the message names as null
    /// is cleared; a kind it does not name keeps whatever it had, unless the
    /// message is a snapshot and the newest row of that kind is the sender's —
    /// only a snapshot speaks for timer state as a whole, and even then only for
    /// the countdowns it wrote itself (D-80) (PROTOCOL.md, "Timer state").
    ///
    /// Every row's id is derived from the message that named it, so re-delivery
    /// is a no-op and a relaunch cannot tell the difference.
    private func adoptTimers(
        _ timers: [String: Any],
        sessionId: String,
        messageId: String,
        recordedAt: Date,
        authoritative: Bool
    ) async -> TimerAdoption {
        var outcome = TimerAdoption()
        for kind in WatchTimerKind.all {
            let recordId = "\(Self.timerPrefix)\(messageId)-\(kind)"
            guard let timer = timers[kind], !(timer is NSNull) else {
                if timers.keys.contains(kind) || (authoritative && senderWroteTimer(kind)) {
                    outcome.changed = await stopTimerFromMessage(
                        kind,
                        sessionId: sessionId,
                        recordId: recordId,
                        stoppedAt: recordedAt
                    ) || outcome.changed
                }
                continue
            }
            let adopted = await adoptTimer(
                (timer as? [String: Any]) ?? [:],
                sessionId: sessionId,
                recordId: recordId,
                recordedAt: recordedAt
            )
            outcome.changed = adopted.changed || outcome.changed
            // D-8: one jump per frame, and the earliest start wins. A tie is
            // settled by this loop's own order — `WatchTimerKind.all` walks the
            // work kinds round, hold, elapsed — so a candidate equal to the one
            // already held never displaces it.
            if let candidate = adopted.jump,
               outcome.jump.map({ candidate.startedAt < $0.startedAt }) ?? true {
                outcome.jump = candidate
            }
        }
        return outcome
    }

    /// A timer the phone told the watch about. It is not news back to the phone,
    /// so nothing is emitted: the phone already decided this.
    ///
    /// The adoption is also where a work effort the phone started for another
    /// exercise asks the wrist to follow it (D-2). The ask travels out with the
    /// outcome rather than being performed here: `adoptTimers` is reached from
    /// inside the snapshot's mutex, and the select path takes that mutex again
    /// (D-7).
    private func adoptTimer(
        _ timer: [String: Any],
        sessionId: String,
        recordId: String,
        recordedAt: Date
    ) async -> TimerAdoption {
        guard !timerLog.contains(where: { $0.recordId == recordId }) else {
            return TimerAdoption()
        }

        let kind = timer["kind"] as? String ?? ""
        let slotId = timer["sessionExerciseId"] as? String
        let startedAt = (try? parseUtcIso(timer["startedAt"])) ?? recordedAt
        let stoppedAt = try? parseOptionalUtcIso(timer["stoppedAt"])

        // Plan 202, D-20202/D-20203: an interval the wrist already holds is never
        // stored again by a later frame. A work interval the wrist stopped stays
        // stopped (a phone that still names it as running is stale); a rest the
        // wrist stopped, or an exact repeat of one it holds, is not reopened or
        // re-adopted under a new row id (a new id restarts the rest ping's memory).
        // A stop (`stoppedAt` set), a later start, another slot, a pause and a
        // resume all fall through to the rules below.
        let pausedAt = try? parseOptionalUtcIso(timer["pausedAt"])
        let accumulatedPauseMs = (timer["accumulatedPauseMs"] as? NSNumber)?.intValue ?? 0
        if stoppedAt == nil,
           ranInterval(
               kind: kind,
               sessionId: sessionId,
               slotId: slotId,
               startedAt: startedAt,
               pausedAt: pausedAt,
               accumulatedPauseMs: accumulatedPauseMs
           ) {
            return TimerAdoption()
        }

        // D-4: the owner's rule, the earlier start wins — for the work kinds
        // only. A rest is exempt (D-4's second half): the phone's newer rest
        // still supersedes the wrist's own, because a rest has no owner slot to
        // tie the earlier copy to (S-336).
        if kind != WatchTimerKind.rest,
           stoppedAt == nil,
           let held = newestTimer(kind: kind),
           held.sessionId == sessionId,
           held.state != WatchTimerState.stopped,
           held.sessionExerciseId == slotId,
           held.startedAt < startedAt {
            return TimerAdoption()
        }

        let stored = await store.append(
            .timer(
                WatchTimerRecord(
                    recordId: recordId,
                    sessionId: sessionId,
                    recordedAt: recordedAt,
                    kind: kind,
                    startedAt: startedAt,
                    pausedAt: try? parseOptionalUtcIso(timer["pausedAt"]),
                    stoppedAt: stoppedAt,
                    accumulatedPauseMs: (timer["accumulatedPauseMs"] as? NSNumber)?.intValue ?? 0,
                    plannedDurationMs: (timer["plannedDurationMs"] as? NSNumber)?.intValue,
                    sessionExerciseId: slotId
                )
            )
        )
        guard let row = stored.timerRow else { return TimerAdoption() }
        timerLog.append(row)
        return TimerAdoption(
            changed: true,
            jump: jumpTarget(
                kind: kind,
                slotId: slotId,
                startedAt: startedAt,
                stoppedAt: stoppedAt,
                sessionId: sessionId
            )
        )
    }

    /// Whether the wrist already holds the interval an incoming running timer
    /// names (plan 202): the same session and kind, a start within a second, and
    /// for a work kind the same slot. A work interval counts once the wrist has
    /// stopped it. A rest counts once stopped, or when the incoming row repeats
    /// a held one exactly (same `pausedAt` and `accumulatedPauseMs`), so a phone
    /// pause or resume of the same rest still applies.
    private func ranInterval(
        kind: String,
        sessionId: String,
        slotId: String?,
        startedAt: Date,
        pausedAt: Date?,
        accumulatedPauseMs: Int
    ) -> Bool {
        let isRest = kind == WatchTimerKind.rest
        return timerLog.snapshot().contains { held in
            guard held.sessionId == sessionId,
                  held.kind == kind,
                  abs(held.startedAt.timeIntervalSince(startedAt)) < 1.0
            else { return false }
            if held.state == WatchTimerState.stopped {
                return isRest || held.sessionExerciseId == slotId
            }
            return isRest
                && held.pausedAt == pausedAt
                && held.accumulatedPauseMs == accumulatedPauseMs
        }
    }

    /// The slot a freshly stored timer asks the wrist to move to (D-2), or nil
    /// when it asks for nothing.
    ///
    /// A rest is not work; a stopped timer runs nothing; a timer that names no
    /// slot belongs to whatever exercise is current; a slot the ladder does not
    /// hold has nowhere to land; the slot already current is not a move; and a
    /// session that is no longer active follows nothing (D-6). Only a row that
    /// was actually stored gets here, so the earlier-start drop in `adoptTimer`
    /// never moves the wrist (S-8411).
    private func jumpTarget(
        kind: String,
        slotId: String?,
        startedAt: Date,
        stoppedAt: Date?,
        sessionId: String
    ) -> JumpCandidate? {
        guard kind != WatchTimerKind.rest,
              stoppedAt == nil,
              let slotId,
              let session = state.record(),
              session.sessionId == sessionId,
              session.status == WatchSessionStatus.active,
              let index = session.exercises.firstIndex(where: {
                  $0["sessionExerciseId"] as? String == slotId
              }),
              index != session.currentExerciseIndex
        else { return nil }
        return JumpCandidate(slotId: slotId, startedAt: startedAt)
    }

    /// Stops the newest timer of `kind` by appending its stopped version — the
    /// row that was running is never rewritten.
    ///
    /// The protocol calls this clearing a timer, but nothing here clears
    /// anything: a timer advances by append like every other synced record, and a
    /// store whose contract forbids mutation deserves method names that say so.
    private func stopTimerFromMessage(
        _ kind: String,
        sessionId: String,
        recordId: String,
        stoppedAt: Date
    ) async -> Bool {
        guard let timer = newestTimer(kind: kind),
              timer.state != WatchTimerState.stopped,
              timer.sessionId == sessionId,
              !timerLog.contains(where: { $0.recordId == recordId })
        else { return false }

        let stored = await store.append(
            .timer(
                timerRowFrom(
                    timer,
                    recordId: recordId,
                    recordedAt: stoppedAt,
                    stoppedAt: stoppedAt
                )
            )
        )
        guard let row = stored.timerRow else { return false }
        timerLog.append(row)
        return true
    }

    /// Stores an entry the phone sent, in the shape the wrist shows it. Nothing
    /// is emitted: the phone is the source, and the receipt is `entries`.
    ///
    /// An `entryId` the wrist already holds is **re-stated**: the snapshot's
    /// payload folds into the projection `entries` reads, exactly as a
    /// `correct_entry` does, and the stored observation row is left alone — the
    /// log stays append-only, so re-stating a set the phone edited neither
    /// rewrites the row nor doubles it. The phone, receiving, keeps the first
    /// value it stored for an id it holds; only the wrist re-states.
    ///
    /// A re-stated id whose `loggedAt` **differs** is a different entry wearing
    /// a reused number, and replaces the held one outright (D-113.3). An id a
    /// deletion had hidden is shown again, because the phone saying it is there
    /// outranks the phone having said it was gone (D-113.2) — unless the
    /// snapshot only repeats the entry the wrist already holds, stamp and all.
    private func storeSnapshotEntry(_ sessionId: String, _ entry: [String: Any]) async {
        guard let entryId = entry["entryId"] as? String else { return }
        // D-113.2: the phone is the structure authority, so an entry its
        // snapshot carries exists — whatever this watch was told about that id
        // before.
        unhideTheIdTheSnapshotNames(entry)
        // D-14606: the entry id is the identity. A set the wrist logged under its
        // own event id is the same entry as the one the phone sends back, so a row
        // that already holds this `entryId` is re-stated, not doubled.
        if heldRecord(entryId) != nil {
            if let held = heldPayload(entryId),
               !Self.sameStamp(held["loggedAt"], entry["loggedAt"]) {
                // D-113.3: the phone mints the highest number + 1, so deleting
                // the newest set of a slot and logging another reuses its id for
                // a different entry. A merge would keep a field the new entry
                // does not carry — the dead entry's Load. The correction is the
                // whole entry.
                lensLog.restate(entryId, with: entry)
                return
            }
            lensLog.merge(entryId, with: entry)
            return
        }

        // F-7: a burst delivered without awaiting each frame can hand this engine
        // two copies of one entry, and both would miss the other's row — the row
        // only reaches the observation list once its append returns — while the
        // store, which keeps one row per id, hands the same row back twice. The id
        // is claimed before the write is awaited, so the second copy waits for the
        // first and is then re-stated rather than stored again.
        if let inflight = observationLog.claim(entryId) {
            await inflight.wait()
            return await storeSnapshotEntry(sessionId, entry)
        }

        defer { observationLog.finishClaim(entryId) }
        let stored = await store.append(
            .observation(
                WatchObservationRecord(
                    recordId: entryId,
                    sessionId: sessionId,
                    recordedAt: (try? parseUtcIso(entry["loggedAt"])) ?? clock(),
                    kind: entry["kind"] as? String ?? "",
                    payload: entry
                )
            )
        )
        guard let row = stored.observationRow else { return }
        observationLog.append(row)
    }

    /// Shows `entry`'s id again — the tombstone it carried no longer stands —
    /// when this snapshot entry outranks what the wrist holds (D-113.2).
    ///
    /// The phone is the structure authority, so an id its snapshot carries
    /// exists — but a snapshot entry that only repeats the row the wrist already
    /// holds, stamp and all, is the stale answer D-115 says the phone stops
    /// sending, and the deletion the wrist was told about is newer than it: the
    /// tombstone stays, and the projection keeps hiding the id. An id the wrist
    /// holds no row for, or one whose `loggedAt` differs — D-113.3's
    /// replacement — is the phone saying something new, and is shown again.
    private func unhideTheIdTheSnapshotNames(_ entry: [String: Any]) {
        guard let entryId = entry["entryId"] as? String else { return }
        if let held = heldPayload(entryId), Self.sameStamp(held["loggedAt"], entry["loggedAt"]) {
            return
        }
        lensLog.show(entryId)
    }

    /// The payload `entries` shows for `entryId` right now, before any deletion
    /// — the held row with the phone's correction folded in, or nil when the
    /// wrist holds no row for it.
    private func heldPayload(_ entryId: String) -> [String: Any]? {
        guard let row = heldRecord(entryId) else { return nil }
        guard let correction = lensLog.correction(entryId) else { return row.payload }
        return row.payload.merging(correction) { _, corrected in corrected }
    }

    /// The row the wrist holds for `entryId`, under whatever id that row was
    /// written with: the wrist logs a set under its `eventId`, and a snapshot
    /// names the same entry by `entryId`, so one entry may be held under either
    /// (D-14606).
    private func heldRecord(_ entryId: String) -> WatchObservationRecord? {
        for row in observationLog.snapshot()
        where row.recordId == entryId || row.payload["entryId"] as? String == entryId {
            return row
        }
        return nil
    }

    /// Whether two wire `loggedAt` stamps name the same instant.
    private static func sameStamp(_ a: Any?, _ b: Any?) -> Bool {
        if a == nil, b == nil { return true }
        guard let a = a as? String, let b = b as? String else { return false }
        return a == b
    }

    /// `row` carrying the deletion lens as it stands this moment.
    ///
    /// Every session row carries the lens, not only the row a structure change
    /// writes: `restore` reads it off the *newest* row, so a row appended after a
    /// delete — a lifecycle row, the wrist's own ladder change, its End — would
    /// otherwise be the newest one and answer an empty lens (D-113.1, F1). One
    /// writer, so no path that appends a session row can lose it.
    private func carryingLens(_ row: WatchSessionRecord) -> WatchSessionRecord {
        var carried = row.deletedEntryIds
        for id in lensLog.hiddenIds() where !carried.contains(id) {
            carried.append(id)
        }
        return row.withDeletedEntryIds(carried)
    }

    /// Writes a row a message produced, without announcing it back to the phone:
    /// the phone is the author of the news.
    private func storeSessionRow(_ row: WatchSessionRecord) async {
        let carried = carryingLens(row)
        let stored = await store.append(.session(carried))
        mirrored(stored.sessionRow ?? carried)

        // A session that just ended has readings nothing reads any more: they
        // leave the launch set now, without waiting for the phone's receipt —
        // the receipt still gates the drop (D-17305, D-15601).
        await releaseReadingsOfAnEndedSession(carried)
    }

    /// Moves an ended session's raw readings out of the launch set (D-17305).
    /// Both session-row writers call it, so a session that ends on the wrist and
    /// one the phone ends leave the same store behind; a session with nothing
    /// inline drops nothing and writes nothing (D-17308, D-15603).
    private func releaseReadingsOfAnEndedSession(_ row: WatchSessionRecord) async {
        guard Self.terminalStatuses.contains(row.status) else { return }
        _ = await store.archiveSensorSamples(row.sessionId)
    }

    /// The session's entries in `entryMaps`, oldest first — the moment the
    /// session began, as far as a snapshot can say. Falls back to when the
    /// snapshot was sent when it carries no entries.
    private static func startedAtOf(
        _ entryMaps: [[String: Any]],
        fallback: Date
    ) -> Date {
        entryMaps
            .compactMap { try? parseUtcIso($0["loggedAt"]) }
            .min() ?? fallback
    }

    // MARK: - The ladder

    /// The ladder and position that follow from applying `changes` in order.
    private func ladderAfter(
        exercises: [[String: Any]],
        index: Int,
        changes: [[String: Any]]
    ) -> (exercises: [[String: Any]], index: Int) {
        var ladder = exercises
        var position = index

        for change in changes {
            switch change["kind"] as? String {
            case "add_exercise":
                let slot = (change["exercise"] as? [String: Any]) ?? [:]
                let slotId = slot["sessionExerciseId"] as? String
                if let slotId, Self.indexOfSlot(ladder, slotId) >= 0 { continue }
                let at = Self.insertionIndex(
                    (change["atIndex"] as? NSNumber)?.intValue ?? ladder.count,
                    ladder.count
                )
                let wasEmpty = ladder.isEmpty
                ladder.insert(slot, at: at)
                position = Self.positionAfterInsert(
                    currentIndex: position,
                    insertedAt: at,
                    moveTo: false,
                    wasEmpty: wasEmpty
                )
            case "remove_exercise":
                let slotId = change["sessionExerciseId"] as? String ?? ""
                let at = Self.indexOfSlot(ladder, slotId)
                if at < 0 { continue } // removing something already gone is a no-op
                let currentSlotId = Self.slotIdAt(ladder, position)
                ladder.remove(at: at)
                let moved = currentSlotId.map { Self.indexOfSlot(ladder, $0) } ?? -1
                position = moved >= 0 ? moved : Self.clampIndex(position, ladder.count)
            case "reorder_exercises":
                let currentSlotId = Self.slotIdAt(ladder, position)
                ladder = Self.reordered(
                    ladder,
                    order: (change["order"] as? [String]) ?? []
                )
                let moved = currentSlotId.map { Self.indexOfSlot(ladder, $0) } ?? -1
                position = moved >= 0 ? moved : Self.clampIndex(position, ladder.count)
            case "swap_exercise":
                let slotId = change["sessionExerciseId"] as? String ?? ""
                let at = Self.indexOfSlot(ladder, slotId)
                if at < 0 { continue }
                var swapped = (change["exercise"] as? [String: Any]) ?? [:]
                swapped["sessionExerciseId"] = slotId
                ladder[at] = swapped
            case "correct_entry":
                let entryId = change["entryId"] as? String ?? ""
                let correction = (change["correction"] as? [String: Any]) ?? [:]
                lensLog.merge(entryId, with: correction)
            case "delete_entry":
                lensLog.hide(change["entryId"] as? String ?? "")
            default:
                continue
            }
        }

        return (ladder, Self.clampIndex(position, ladder.count))
    }

    /// `exercises` reordered as `order` names them; slots it does not name keep
    /// their relative order after those it does.
    private static func reordered(
        _ exercises: [[String: Any]],
        order: [String]
    ) -> [[String: Any]] {
        var remaining: [String: [String: Any]] = [:]
        for slot in exercises {
            if let slotId = slot["sessionExerciseId"] as? String {
                remaining[slotId] = slot
            }
        }

        var reordered: [[String: Any]] = []
        for slotId in order {
            if let slot = remaining.removeValue(forKey: slotId) {
                reordered.append(slot)
            }
        }
        reordered.append(contentsOf: remaining.values)
        return reordered
    }

    private static func indexOfSlot(_ exercises: [[String: Any]], _ slotId: String) -> Int {
        exercises.firstIndex { $0["sessionExerciseId"] as? String == slotId } ?? -1
    }

    private static func slotIdAt(_ exercises: [[String: Any]], _ index: Int) -> String? {
        guard !exercises.isEmpty else { return nil }
        return exercises[clampIndex(index, exercises.count)]["sessionExerciseId"] as? String
    }

    /// The position after inserting a slot: the position follows the exercise,
    /// not the index, so a slot inserted at or before the current one pushes the
    /// current one along with it. Computed rather than searched for, so there is
    /// no not-found case to fall back from.
    private static func positionAfterInsert(
        currentIndex: Int,
        insertedAt: Int,
        moveTo: Bool,
        wasEmpty: Bool
    ) -> Int {
        if moveTo || wasEmpty { return insertedAt }
        return currentIndex >= insertedAt ? currentIndex + 1 : currentIndex
    }

    /// Where an inserted slot lands: anywhere from the front of the ladder to
    /// after its last exercise — there is one more valid insertion point than
    /// there are exercises.
    private static func insertionIndex(_ index: Int, _ length: Int) -> Int {
        min(max(index, 0), length)
    }

    /// Where a position lands: always on an exercise that exists.
    private static func clampIndex(_ index: Int, _ length: Int) -> Int {
        length == 0 ? 0 : min(max(index, 0), length - 1)
    }

    /// The order the wrist reads entries in: when they were logged, and by id
    /// when two share an instant — the same deterministic order the phone's
    /// reconciler uses.
    private static func byLoggedAtThenEntryId(
        _ a: WatchObservationRecord,
        _ b: WatchObservationRecord
    ) -> Bool {
        let left = a.payload["loggedAt"] as? String ?? ""
        let right = b.payload["loggedAt"] as? String ?? ""
        if left != right { return left < right }
        return a.entryId < b.entryId
    }

    /// The timers that apply, as the protocol's `timers` object: the newest of
    /// each kind, and only while it is running or paused.
    private func timersJson() -> [String: Any] {
        var timers: [String: Any] = [:]
        for kind in WatchTimerKind.all {
            guard let timer = newestTimer(kind: kind),
                  timer.state != WatchTimerState.stopped
            else { continue }
            timers[kind] = timer.toTimerJson()
        }
        return timers
    }

    /// Writes a new session row carrying `status` and `currentExerciseIndex`.
    ///
    /// A state change appends rather than updates, which is what both keeps the
    /// store append-only and makes the position survive a kill. `revision` is
    /// carried over from the session being replaced unless the caller moves it:
    /// the counter is the number the phone reads a shape by, so a change that is
    /// not a shape change leaves it exactly where it was (D-101). The row carries
    /// the deletion lens like every other one (F1) — `restore` reads the lens off
    /// the newest row, and a wrist-side advance, End or abandon must not answer
    /// an empty one.
    ///
    /// - Parameter revision: the new row's revision, or nil to keep the current
    ///   session's.
    private func transitionTo(
        status: String? = nil,
        currentExerciseIndex: Int? = nil,
        exercises: [[String: Any]]? = nil,
        lifecycle: String?,
        revision: Int? = nil
    ) async -> WatchSessionRecord {
        await mutex.exclusive {
            await transitionToExclusive(
                status: status,
                currentExerciseIndex: currentExerciseIndex,
                exercises: exercises,
                lifecycle: lifecycle,
                revision: revision
            )
        }
    }

    private func transitionToExclusive(
        status: String?,
        currentExerciseIndex: Int?,
        exercises: [[String: Any]]?,
        lifecycle: String?,
        revision: Int?
    ) async -> WatchSessionRecord {
        let session = requireSession()
        // D-14602: an ended session stays ended. The wrist's own Finish or
        // Discard on a session that has already ended changes nothing — the row
        // that holds the end comes back, no row is appended, nothing is
        // announced, and no timer is stopped on the way to a row that is never
        // written. An auto-finish cannot upgrade a discard (S-14605).
        if status != nil, Self.isTerminal(session.status) { return session }
        let now = clock()
        if let status {
            // A rest cannot outlive the workout (D-223). The stop happens before
            // the terminal row below, which replaces the session the appender
            // resolves, and it emits the rest's own observation while the
            // session it names is still the one the wrist is on.
            await stopTimer(kind: WatchTimerKind.rest, at: now)
            // The wrist's own End or abandon: its end is the wrist's clock at
            // this moment, the same instant the new row records (D-120).
            await captureSessionEnd(session.sessionId, status: status, endedAt: now)
        }

        let row = WatchSessionRecord(
            recordId: newId(),
            sessionId: session.sessionId,
            recordedAt: now,
            startedAt: session.startedAt,
            modality: session.modality,
            source: session.source,
            status: status ?? session.status,
            currentExerciseIndex: currentExerciseIndex ?? session.currentExerciseIndex,
            exercises: exercises ?? session.exercises,
            revision: revision ?? session.revision
        )

        let carried = carryingLens(row)
        let stored = await store.append(.session(carried))
        let live = mirrored(stored.sessionRow ?? carried)
        noteWristMove(before: session, after: live, at: now)
        await releaseReadingsOfAnEndedSession(live)
        if let lifecycle { emitLifecycle(live, state: lifecycle) }
        return live
    }

    /// Remembers that the wrist left a slot (plan 317, D-31703): every change of
    /// position the wrist makes through `transitionToExclusive` is noted here,
    /// never a snapshot, a phone lifecycle or a phone structure change — those
    /// write their rows through `storeSessionRow` and never reach this call. A
    /// re-index that leaves the wrist on the same slot (a push landing above it)
    /// names the same slot id on both rows and is not a move.
    private func noteWristMove(before: WatchSessionRecord, after: WatchSessionRecord, at: Date) {
        guard let left = Self.slotId(in: before.exercises, at: before.currentExerciseIndex),
              let now = Self.slotId(in: after.exercises, at: after.currentExerciseIndex),
              left != now
        else { return }
        state.noteMove(sessionId: before.sessionId, leftSlotId: left, at: at)
    }

    /// The slot id a ladder names at `index`, or nil when the index or the id
    /// says nothing.
    private static func slotId(in ladder: [[String: Any]], at index: Int) -> String? {
        guard index >= 0, index < ladder.count,
              let id = ladder[index]["sessionExerciseId"] as? String, !id.isEmpty
        else { return nil }
        return id
    }

    /// Records a stored session row in the in-memory mirror retention reads,
    /// and makes it the session the watch is on.
    ///
    /// `restore` rebuilds the mirror from storage; a write that happens while
    /// the process is up has to keep it in step, or a session that never
    /// relaunched would look like it never existed and its sensor log would
    /// never be released.
    @discardableResult
    private func mirrored(_ row: WatchSessionRecord) -> WatchSessionRecord {
        state.mirror(row)
    }

    /// Announces the session's current shape to the phone.
    ///
    /// The wrist's own change is the wrist's to report, and the snapshot
    /// `sessionSnapshot()` already builds is what the phone's mirror adopts — no
    /// new frame type (D-90). Like a lifecycle announcement, a snapshot this
    /// build cannot send is dropped rather than blocking the session the user is
    /// in the middle of; the suites pin the shape.
    private func emitSnapshot() {
        guard let envelope = sessionSnapshot() else { return }
        if let validator {
            let rejections = validator.validateEnvelope(envelope)
            if !rejections.isEmpty {
                noteRefused("frame_not_sent", envelope, rejections)
                return
            }
        }
        emit(envelope)
    }

    /// Tells the phone the session moved, when the protocol accepts the telling.
    ///
    /// A status change is not an observation: the state is the product and the
    /// message is its mirror, so an announcement this build could not send is
    /// dropped rather than blocking the session the user is in the middle of.
    /// The suites pin the shape, so a drift fails there instead of going quiet.
    private func emitLifecycle(_ row: WatchSessionRecord, state: String) {
        let envelope = lifecycle(row, state: state)
        if let validator {
            let rejections = validator.validateEnvelope(envelope)
            if !rejections.isEmpty {
                noteRefused("frame_not_sent", envelope, rejections)
                return
            }
        }
        emit(envelope)
    }

    /// D-199: re-announces how the held session ended, from its stored terminal
    /// row, so a phone that missed the live frame ends its copy. The frame is
    /// the live frame's own (same `messageId`, `sentAt`, `at`); nothing is
    /// minted and nothing is queued. An active session, or none, says nothing.
    public func replaySessionEnd() {
        guard let row = state.record(),
              row.status == WatchSessionStatus.completed
                || row.status == WatchSessionStatus.abandoned
        else { return }
        emitLifecycle(row, state: row.status)
    }

    /// Reports to the phone that a session just started on the wrist from a
    /// planned session (plan 129, D-8966). The report is the start paths', not
    /// the engine's generic start: a start from a routine button sends nothing
    /// new. A frame the validator refuses throws — a report that could not be
    /// sent does not stop the start, which is why the path swallows it.
    public func emitSessionStarted(
        sessionId: String,
        routineTemplateId: String?,
        plannedSessionId: String?,
        at: Date
    ) throws {
        var payload: [String: Any] = [
            "sessionId": sessionId,
            "at": utcIso(at),
        ]
        if let routineTemplateId = routineTemplateId {
            payload["routineTemplateId"] = routineTemplateId
        }
        if let plannedSessionId = plannedSessionId {
            payload["plannedSessionId"] = plannedSessionId
        }

        // The top-level `sessionId` names the wrist's own session, the way a
        // lifecycle frame does; the contract pins the payload ids.
        let envelope: [String: Any] = [
            "protocolVersion": SyncProtocolValidator.protocolVersion,
            "messageId": "msg-session-started-\(sessionId)",
            "sessionId": sessionId,
            "type": "session_started",
            "origin": "watch",
            "sentAt": utcIso(at),
            "payload": payload,
        ]
        try requireConformant(envelope)
        emit(envelope)
    }

    // MARK: - Observations

    /// Persists `event` and emits it as an `observations_up` message.
    ///
    /// The event is stored before anything is emitted, so a crash in between
    /// costs nothing: `pendingObservations()` rebuilds the message from the
    /// stored row. Logging the same event twice is a no-op.
    @discardableResult
    public func appendObservation(
        _ event: [String: Any]
    ) async throws -> WatchObservationRecord {
        let session = requireSession()
        return try await appendObservation(event, sessionId: session.sessionId)
    }

    /// Persists a food the user quick-logged, and emits it for the phone.
    ///
    /// The one entry point on the wrist that does not need a session: eating is
    /// not a training event, and the surface is reachable with no workout
    /// running (S-006). A log taken while a session is running rides it — a
    /// snack mid-workout is part of that session's story — and one taken
    /// without a session carries the nutrition log's own id, because
    /// `observations_up` requires a session id and the wrist will not invent a
    /// workout (`WatchNutritionSession`).
    ///
    /// `servings` is the portion as a multiple of the food's reference amount,
    /// and `calories` what the phone quoted for it — the event is
    /// self-contained, so the phone materialises the entry without asking the
    /// wrist a question.
    @discardableResult
    public func logNutrition(
        foodId: String,
        servings: Double,
        calories: Double? = nil,
        loggedAt: Date? = nil
    ) async throws -> WatchObservationRecord {
        let now = loggedAt ?? clock()
        let entryId = newId()
        var event: [String: Any] = [
            "entryId": entryId,
            "eventId": entryId,
            "kind": WatchObservationKind.nutritionQuickLog,
            "loggedAt": utcIso(now),
            "foodId": foodId,
            "servings": servings,
        ]
        if let calories { event["calories"] = calories }

        return try await appendObservation(
            event,
            sessionId: state.record()?.sessionId ?? WatchNutritionSession.idFor(now)
        )
    }

    /// The nutrition quick-logs the wrist has taken, oldest first — every
    /// session's, because the surface is reachable with none.
    ///
    /// Read back out of the rows storage already held, which is what makes the
    /// food that moves to the top of the wrist's list survive a relaunch.
    public var nutritionLog: [WatchObservationRecord] {
        observationLog.snapshot().filter { $0.kind == WatchObservationKind.nutritionQuickLog }
    }

    /// Persists one glass of water added or removed on the wrist, and emits it
    /// for the phone (plan 95 D-22, plan 94 D-2).
    ///
    /// Like a food log it needs no session, but unlike one it never rides a
    /// running workout: its session id is always the day's nutrition id, so no
    /// workout's observations, entries or snapshot ever hold a tap. Every press
    /// is its own event, stored before it is emitted and re-sent by
    /// `pendingObservations()` until a receipt names it.
    @discardableResult
    public func logWaterGlass(
        _ change: WatchGlassChange,
        loggedAt: Date? = nil
    ) async throws -> WatchObservationRecord {
        let now = loggedAt ?? clock()
        let entryId = newId()
        let event: [String: Any] = [
            "entryId": entryId,
            "eventId": entryId,
            "kind": WatchObservationKind.waterGlass,
            "loggedAt": utcIso(now),
            "glassChange": change.rawValue,
        ]
        return try await appendObservation(event, sessionId: WatchNutritionSession.idFor(now))
    }

    /// The water taps the wrist has stored, in store order, confirmed or not —
    /// what the wrist's water count folds over (plan 95 D-25).
    public var waterLog: [WatchObservationRecord] {
        observationLog.snapshot().filter { $0.kind == WatchObservationKind.waterGlass }
    }

    /// Storage first, emission second — the order every log on the watch
    /// follows.
    @discardableResult
    private func appendObservation(
        _ event: [String: Any],
        sessionId: String
    ) async throws -> WatchObservationRecord {
        let eventId = event["eventId"] as? String
        let recordId = eventId.flatMap { $0.isEmpty ? nil : $0 } ?? newId()
        let now = clock()

        let record = WatchObservationRecord(
            recordId: recordId,
            sessionId: sessionId,
            recordedAt: now,
            kind: event["kind"] as? String ?? "",
            payload: event
        )

        let envelope = observationsUp(
            sessionId: sessionId,
            record: record,
            sentAt: now,
            messageId: messageId(for: recordId)
        )
        try requireConformant(envelope)

        // D-14606: one `entryId` is one row, whatever id the row that holds it
        // was written with. A re-statement of something already held emits
        // nothing.
        if let held = heldRecord(recordId) {
            return held
        }
        if let entryId = event["entryId"] as? String, !entryId.isEmpty,
           let held = heldRecord(entryId) {
            return held
        }

        // F-7, as in `storeSnapshotEntry`: a second copy of the same entry that
        // lands before the first copy's row is in the observation list waits for
        // it and then finds it held — nothing is stored twice, nothing is
        // announced twice.
        if let inflight = observationLog.claim(recordId) {
            await inflight.wait()
            return try await appendObservation(event, sessionId: sessionId)
        }
        let stored = await store.append(.observation(record))
        observationLog.finishClaim(recordId)
        guard let row = stored.observationRow else { return record }
        observationLog.append(row)
        emit(envelope)
        return row
    }

    /// Persists a reading the platform sensors produced.
    ///
    /// Storage first, and nothing emitted: a sensor reading is the watch's own
    /// measurement, and the distance that reaches the phone travels as the
    /// `distanceMeters` of the effort logged against it. Appending the same
    /// reading twice — same kind, same instant — is a store no-op, which is what
    /// keeps a duplicated sensor callback from becoming a second row.
    @discardableResult
    public func appendSensorSample(
        kind: String,
        value: Double,
        recordedAt: Date? = nil
    ) async -> WatchSensorSampleRecord {
        let session = requireSession()
        let now = recordedAt ?? clock()

        let record = WatchSensorSampleRecord(
            recordId: WatchSensorSampleRecord.sampleId(
                sessionId: session.sessionId,
                kind: kind,
                at: now
            ),
            sessionId: session.sessionId,
            recordedAt: now,
            kind: kind,
            value: value
        )

        let stored = await store.append(.sensorSample(record))
        if case .sensorSample(let row) = stored {
            storedSensorSamples.append(row)
        }
        return stored.sensorSampleRow ?? record
    }

    // MARK: - Live energy (plan 135)

    /// One `NSLock` for the three announce marks: they have exactly one reader and
    /// one writer, both in `announceEnergy`, and the sensor stream calls it off the
    /// main actor while a second stream task can call it again (plan 162 D-16201).
    /// The section it guards is synchronous — never held across an `await` — and
    /// takes no second lock; `emit` and `noteRefused` run after it is released.
    private let energyMarksLock = NSLock()
    private var energyAnnouncedSession: String?
    private var energyAnnouncedKcal: Double?
    private var energyAnnouncedAt: Date?

    /// What one call to `announceEnergy` decided inside the marks section, for the
    /// caller to act on after the lock is released.
    private enum EnergyAnnouncement {
        case suppressed
        case send([String: Any])
        case refused([String: Any], [SyncProtocolRejection])
    }

    /// Tells the phone the wrist's running active-energy total (plan 135 D-13510,
    /// D-13511): live only, stored nowhere, sent through the same `emit` path as a
    /// timer. The total is the restart-aware sum of the session's stored counts —
    /// the same chain the session end sums — so a recovered workout's counter
    /// falling to zero never pulls the phone's chip back down (S-13511 D). A frame
    /// goes out the first time for a session, when the value fell
    /// (a restarted counter), or when it rose by at least half a kilocalorie and
    /// at least five seconds have passed since the last one; anything else, and
    /// any value that is not a finite number of at least zero, sends nothing.
    public func announceEnergy(kilocalories: Double, at: Date) {
        guard let row = state.record(), row.status == WatchSessionStatus.active else { return }
        guard kilocalories.isFinite, kilocalories >= 0 else { return }
        // The recorder stores the raw reading before it announces, so the stored
        // samples already include `kilocalories`; a restarted counter (a recovered
        // workout) is summed the way the session end sums it. With no stored
        // sample inside the window (a caller that announces without recording) the
        // raw value is the total.
        let samples = storedSensorSamples.samples(forSession: row.sessionId)
        let total = WatchSensorSummaries.activeEnergy(samples, from: row.startedAt, through: at) ?? kilocalories
        switch energyAnnouncement(row: row, total: total, at: at) {
        case .suppressed:
            return
        case .refused(let envelope, let rejections):
            noteRefused("frame_not_sent", envelope, rejections)
        case .send(let envelope):
            emit(envelope)
        }
    }

    /// The announce decision and its bookkeeping in one synchronous section: the
    /// rule check, the envelope, the validator's answer and the three marks.
    /// Two callers cannot both pass the guard, and a frame the protocol refuses
    /// records no mark — so the next caller can retry, as before (D-16201,
    /// A-16201). Nothing in the section awaits, takes a second lock, emits or
    /// reports a refusal; the caller does those once the lock is released.
    private func energyAnnouncement(
        row: WatchSessionRecord,
        total: Double,
        at: Date
    ) -> EnergyAnnouncement {
        energyMarksLock.lock()
        defer { energyMarksLock.unlock() }

        if energyAnnouncedSession == row.sessionId,
           let lastKcal = energyAnnouncedKcal,
           let lastAt = energyAnnouncedAt,
           total >= lastKcal {
            guard total - lastKcal >= 0.5, at.timeIntervalSince(lastAt) >= 5 else { return .suppressed }
        }
        let envelope: [String: Any] = [
            "protocolVersion": SyncProtocolValidator.protocolVersion,
            "messageId": "msg-energy-\(row.sessionId)-\(Int((at.timeIntervalSince1970 * 1000).rounded()))",
            "sessionId": row.sessionId,
            "type": "energy_live",
            "origin": "watch",
            "sentAt": utcIso(at),
            "payload": ["activeEnergyKcal": total, "at": utcIso(at)],
        ]
        if let validator {
            let rejections = validator.validateEnvelope(envelope)
            if !rejections.isEmpty { return .refused(envelope, rejections) }
        }
        energyAnnouncedSession = row.sessionId
        energyAnnouncedKcal = total
        energyAnnouncedAt = at
        return .send(envelope)
    }

    /// The newest settled workouts the watch keeps; older ones are retired at
    /// launch (plan 207).
    public static let settledSessionsKept = 20

    /// How long an ended session the phone has not taken keeps its raw readings
    /// (D-15602). Long enough for a phone that was left in a locker, off, or out
    /// of range to come back; short enough that a watch whose phone never comes
    /// does not carry every workout forever.
    private static let unacknowledgedReadingsRetention: TimeInterval = 14 * 24 * 60 * 60

    /// Drops the raw sensor log of every session that is over and whose entries
    /// the phone has recorded in full.
    ///
    /// Raw readings are not gated on a receipt of their own — the phone never
    /// receives one, and its mirror has no field for them. What gates them is the
    /// session: once a finished session's entries have all been acknowledged, the
    /// readings that produced them have done their job, and the distance they
    /// measured has already crossed as the logged effort's `distanceMeters`. A
    /// session still running, or one with an entry still awaiting a receipt,
    /// keeps its log — which is what makes the live readout and the settled
    /// distance survive a kill.
    ///
    /// A session the wrist created is held one step longer: until its
    /// `session_end` is stored and acknowledged (D-129). The summaries are
    /// computed from these readings, so the readings stay until the phone holds
    /// what was computed from them — whichever order the prunes run in.
    ///
    /// The phone never coming is the one case that would hold them forever, so
    /// time ends it (D-15602): an ended session keeps its readings for
    /// `unacknowledgedReadingsRetention` after its own last row and releases them
    /// after that, acknowledged or not. The summaries rode on the end, so what
    /// the wrist has already shown is stored with the session either way.
    ///
    /// Serialised with the engine's session writers: it reads the session rows
    /// and prunes a log, and a receipt can ask for it while another turn is
    /// writing (D-15601).
    @discardableResult
    public func pruneSettledSensorSamples() async -> [String] {
        await mutex.exclusive { await pruneSettledSensorSamplesLocked() }
    }

    private func pruneSettledSensorSamplesLocked() async -> [String] {
        let awaitingReceipt = Set(
            observationLog.snapshot().filter { $0.confirmedAt == nil }.map(\.sessionId)
        )
        let now = clock()

        let settled = newestSessionRows().values
            .filter { session in
                // The store owns "is anything stored": it answers from its side
                // files without decoding a reading, and a session with nothing
                // stored drops nothing and writes nothing (D-17308, D-15603).
                guard session.status != WatchSessionStatus.active else { return false }

                let acknowledged = !awaitingReceipt.contains(session.sessionId)
                    && isEndAcknowledgedWhereOwed(session.sessionId)
                return acknowledged
                    || now.timeIntervalSince(session.recordedAt)
                        >= Self.unacknowledgedReadingsRetention
            }
            .map(\.sessionId)

        guard !settled.isEmpty else { return [] }

        let pruned = await store.pruneSensorSamples(settled)
        let dropped = Set(pruned)
        storedSensorSamples.prune { dropped.contains($0.recordId) }
        return pruned
    }

    /// Retires every settled workout beyond the newest `settledSessionsKept`
    /// (plan 207). Meant to run at launch BEFORE `restore()`, so the engine
    /// never holds rows the store no longer has; the store decides from its own
    /// rows and writes nothing when there is nothing to retire.
    @discardableResult
    public func pruneSettledSessions() async -> [String] {
        await store.pruneSettledSessions(keepingNewest: Self.settledSessionsKept)
    }

    /// The current version of each session the store holds, by session id — the
    /// newest row wins, exactly as `restore` reduces the session the watch is on.
    private func newestSessionRows() -> [String: WatchSessionRecord] {
        var newest: [String: WatchSessionRecord] = [:]
        for row in state.rows() {
            if let existing = newest[row.sessionId], existing.sequence >= row.sequence {
                continue
            }
            newest[row.sessionId] = row
        }
        return newest
    }

    /// The messages the phone still owes a receipt for, rebuilt from storage.
    /// Emission is a projection of the stored rows, so replaying after a kill
    /// sends the same events with the same identifiers.
    ///
    /// Every session's, in the order they were stored — not only the session the
    /// watch is on (D-128). A session that ended while the phone was out of
    /// reach is still owed after the next one starts, and a quick-log taken with
    /// no session (S-006) is owed like any other, under the id it was stored
    /// with.
    public func pendingObservations() -> [[String: Any]] {
        observationLog.snapshot()
            .filter { $0.confirmedAt == nil }
            .map { observation in
                observationsUp(
                    sessionId: observation.sessionId,
                    record: observation,
                    sentAt: observation.recordedAt,
                    messageId: messageId(for: observation.recordId)
                )
            }
    }

    /// The observations the phone has not acknowledged yet, as stored records:
    /// what `pendingObservations()` rebuilds its messages from, here for the
    /// wrist's "waiting for your phone" line (plan 51d D-2). A receipt
    /// (`confirmObservations`) removes an entry from it.
    public var unconfirmedObservations: [WatchObservationRecord] {
        observationLog.snapshot().filter { $0.confirmedAt == nil }
    }

    // MARK: - Session end

    /// Appends the `session_end` of a session the wrist created or followed
    /// from the phone, the first time it becomes completed or abandoned — by
    /// the wrist's End or abandon, or by the phone's lifecycle message or
    /// snapshot (D-120; plan 71 D-1). A followed session's end carries
    /// `followed: true` (plan 71 D-2), so the phone stores only its heart rate.
    ///
    /// Called before the row that records the new status, so nothing else is
    /// stored for the session first, and a kill in between leaves the session
    /// still running with its end already owed to the phone rather than ended
    /// with no end the phone could import. A session that already has one —
    /// reopened and ended again, or ended by two messages — keeps it: the id is
    /// the session's, so no end is ever re-emitted with different values.
    private func captureSessionEnd(_ sessionId: String, status: String, endedAt: Date) async {
        guard Self.terminalStatuses.contains(status),
              let origin = creationRow(sessionId),
              !knowsObservation(WatchSessionCapture.sessionEndId(sessionId))
        else { return }

        do {
            try await appendObservation(
                sessionEndEvent(origin, status: status, endedAt: endedAt),
                sessionId: sessionId
            )
        } catch {
            // Every value is built within the protocol's own bounds
            // (`WatchSensorSummaries`), so a refusal is a defect here, not bad
            // data — and losing a session's end loses the session on the phone.
            assertionFailure("the protocol refused a session_end: \(error)")
        }
    }

    /// The `session_end` event: when the session ran, how it ended, and the
    /// heart rate over the whole session and over each set block (D-121 to
    /// D-123). A summary with nothing measured is left out, never zeroed.
    private func sessionEndEvent(
        _ origin: WatchSessionRecord,
        status: String,
        endedAt: Date
    ) -> [String: Any] {
        let sessionId = origin.sessionId
        let startedAt = WatchSensorSummaries.wireInstant(origin.startedAt)
        let end = WatchSensorSummaries.wireInstant(endedAt)
        let samples = storedSensorSamples.samples(forSession: sessionId)
        let id = WatchSessionCapture.sessionEndId(sessionId)

        var event: [String: Any] = [
            "entryId": id,
            "eventId": id,
            "kind": WatchObservationKind.sessionEnd,
            "loggedAt": utcIso(clock()),
            "startedAt": utcIso(startedAt),
            "endedAt": utcIso(end),
            "status": status,
        ]
        // A session the phone started and the wrist followed says so (plan 71 D-2):
        // the phone then stores only its heart rate. A wrist-created end has no key.
        if origin.source != Self.wristSource {
            event["followed"] = true
        }
        if let modality = origin.modality, !modality.isEmpty {
            event["modality"] = modality
        }

        // A round's pause is not a session pause: the session's window is the
        // whole session (D-122 g).
        if let session = WatchSensorSummaries.heartRate(samples, from: startedAt, through: end) {
            event.merge(session.fields) { _, measured in measured }
        }

        // The wrist's measured energy total for the whole session (D-13473),
        // wrist-created end and followed end alike.
        if let kcal = WatchSensorSummaries.activeEnergy(samples, from: startedAt, through: end) {
            event["activeEnergyKcal"] = kcal
        }

        let blocks = WatchSensorSummaries
            .blockSpans(projectedEntries(sessionId).map(\.payload), sessionStartedAt: startedAt)
            .compactMap { span -> [String: Any]? in
                guard let pair = WatchSensorSummaries.heartRate(
                    samples,
                    from: span.startedAt,
                    through: span.endedAt
                ) else { return nil }

                var block: [String: Any] = [
                    "sessionExerciseId": span.sessionExerciseId,
                    "exerciseId": span.exerciseId,
                    "startedAt": utcIso(span.startedAt),
                    "endedAt": utcIso(span.endedAt),
                ]
                block.merge(pair.fields) { _, measured in measured }
                return block
            }
        if !blocks.isEmpty {
            event["setBlockHeartRates"] = blocks
        }

        return event
    }

    // MARK: - Effort rating

    /// Whether the wrist holds an effort rating for `sessionId` — still stored,
    /// or acknowledged and pruned since.
    public func hasEffortRating(_ sessionId: String) -> Bool {
        knowsObservation(WatchSessionCapture.effortRatingId(sessionId))
    }

    /// Appends `sessionId`'s effort rating and emits it (D-116), stamped with
    /// the wrist's clock — or does nothing and returns nil when the session
    /// already has one. Nothing on the wrist edits a rating or adds a second.
    @discardableResult
    public func recordEffortRating(
        _ rating: Int,
        sessionId: String
    ) async throws -> WatchObservationRecord? {
        let id = WatchSessionCapture.effortRatingId(sessionId)
        guard !knowsObservation(id) else { return nil }

        return try await appendObservation(
            [
                "entryId": id,
                "eventId": id,
                "kind": WatchObservationKind.effortRating,
                "loggedAt": utcIso(clock()),
                "rating": rating,
            ],
            sessionId: sessionId
        )
    }

    /// The first row stored for `sessionId` — the one that says how the
    /// session began, and so whether the wrist created it. Later rows written
    /// from a phone message can carry another source, so the first is the one
    /// that answers.
    private func creationRow(_ sessionId: String) -> WatchSessionRecord? {
        let rows = state.rows()
        return rows
            .filter { $0.sessionId == sessionId }
            .min { $0.sequence < $1.sequence }
    }

    /// Whether the watch has held the observation `recordId` — still stored, or
    /// acknowledged and pruned since.
    private func knowsObservation(_ recordId: String) -> Bool {
        acknowledgementLog.contains(recordId)
            || observationLog.contains { $0.recordId == recordId }
    }

    /// The prune gate's extra step for a session the wrist created: its
    /// `session_end` has been acknowledged (D-129). A session the wrist joined
    /// now also sends an end (plan 71 D-1), but the observation gate already
    /// holds it until that end is acknowledged, so nothing extra holds it here
    /// (plan 71 D-3).
    private func isEndAcknowledgedWhereOwed(_ sessionId: String) -> Bool {
        guard creationRow(sessionId)?.source == Self.wristSource else { return true }
        return acknowledgementLog.contains(WatchSessionCapture.sessionEndId(sessionId))
    }

    // MARK: - Timers

    /// Starts `kind`, replacing any timer of that kind that was already running.
    @discardableResult
    public func startTimer(
        _ kind: String,
        plannedDurationMs: Int? = nil,
        sessionExerciseId: String? = nil
    ) async throws -> WatchTimerRecord {
        try requireTimerKind(kind)
        let session = requireSession()
        let now = clock()
        if Self.isTerminal(session.status) {
            // D-14603: the end stopped every timer of this session, so a start
            // after it is not a start — no row and no `timer_state`, or the phone
            // would mirror a rest for a workout that is over. The newest row of
            // `kind` is the timer that applies; with none, the answer is a timer
            // that stopped where it began, never stored and never sent.
            return newestTimer(kind: kind) ?? WatchTimerRecord(
                recordId: "\(Self.timerPrefix)ended-\(session.sessionId)-\(kind)",
                sessionId: session.sessionId,
                recordedAt: now,
                kind: kind,
                startedAt: now,
                stoppedAt: now,
                plannedDurationMs: plannedDurationMs,
                sessionExerciseId: sessionExerciseId
            )
        }
        return await appendTimer(
            WatchTimerRecord(
                recordId: newId(),
                sessionId: session.sessionId,
                recordedAt: now,
                kind: kind,
                startedAt: now,
                plannedDurationMs: plannedDurationMs,
                sessionExerciseId: sessionExerciseId
            )
        )
    }

    /// Pauses the newest timer, or the newest one of `kind`.
    @discardableResult
    public func pauseTimer(kind: String? = nil) async -> WatchTimerRecord? {
        guard let timer = activeTimer(kind), timer.state == WatchTimerState.running
        else { return activeTimer(kind) }

        let now = clock()
        return await appendTimer(timerRowFrom(timer, recordedAt: now, pausedAt: now))
    }

    /// Resumes a paused timer, folding the finished pause into its bookkeeping.
    @discardableResult
    public func resumeTimer(kind: String? = nil) async -> WatchTimerRecord? {
        guard let timer = activeTimer(kind), timer.state == WatchTimerState.paused,
              let pausedAt = timer.pausedAt
        else { return activeTimer(kind) }

        let now = clock()
        return await appendTimer(
            timerRowFrom(
                timer,
                recordedAt: now,
                clearPause: true,
                accumulatedPauseMs: timer.accumulatedPauseMs
                    + Int(now.timeIntervalSince(pausedAt) * 1000)
            )
        )
    }

    /// Ends the newest timer, or the newest one of `kind`. A stopped timer keeps
    /// the time it had reached.
    ///
    /// The rest is the one timer whose ending the phone also has to hear: the
    /// window it spanned travels as a `rest` observation (D-211/D-220), built
    /// from the stopped row and emitted through the same append-then-emit path
    /// every other log uses. `at` is the ending instant the caller already has
    /// (D-223) — the instant the frame it is about to send reports — and
    /// defaults to the clock.
    @discardableResult
    public func stopTimer(kind: String? = nil, at instant: Date? = nil) async -> WatchTimerRecord? {
        guard let timer = activeTimer(kind), timer.state != WatchTimerState.stopped
        else { return activeTimer(kind) }

        let now = instant ?? clock()
        let stopped = await appendTimer(timerRowFrom(timer, recordedAt: now, stoppedAt: now))
        if stopped.kind == WatchTimerKind.rest {
            await emitRestEnded(stopped, following: timer)
        }
        return stopped
    }

    /// Emits the rest the stopped row was: the window it spanned, hung on the
    /// entry it followed (D-166, D-220, D-221).
    ///
    /// Nothing is emitted when the window is empty — a rest that ends where it
    /// started is nothing to write — and nothing when D-221 finds no entry to
    /// hang it on. The stop itself has already happened either way: only the
    /// travel is skipped, and the timer row is stored all the same.
    private func emitRestEnded(
        _ row: WatchTimerRecord,
        following preStop: WatchTimerRecord
    ) async {
        guard let endedAt = row.stoppedAt, endedAt > row.startedAt else { return }
        guard let followed = restFollowOnEntryId(before: preStop) else { return }

        // D-224: the id is derived from the row, so a re-send is the same event,
        // and suffixed so it cannot collide with the `timer_state` frame the
        // same row already sent.
        let eventId = "\(row.recordId)-rest"
        let event: [String: Any] = [
            "entryId": eventId,
            "eventId": eventId,
            "kind": WatchObservationKind.rest,
            "loggedAt": utcIso(endedAt),
            "sessionExerciseId": followed.payload["sessionExerciseId"] as? String ?? "",
            "exerciseId": followed.payload["exerciseId"] as? String ?? "",
            "startedAt": utcIso(row.startedAt),
            "endedAt": utcIso(endedAt),
            "afterEntryId": followed.entryId,
        ]
        // A rest whose event cannot be built is a rest that does not travel:
        // the ending is the user's, and it must not fail with the frame.
        _ = try? await appendObservation(event, sessionId: row.sessionId)
    }

    /// The entry a rest hangs on (D-221): the newest effort observation of the
    /// same session whose stored row precedes the rest timer's own row.
    ///
    /// Positional, against the store's row order, because the timer row names no
    /// slot: it reads the rows the store holds, which is what makes the answer
    /// survive a relaunch and what makes a rest the wrist adopted from the phone
    /// answer with the entry that was logged last. No preceding effort
    /// observation → nil, and the rest is not emitted.
    private func restFollowOnEntryId(before timerRow: WatchTimerRecord) -> WatchObservationRecord? {
        var newest: WatchObservationRecord?
        for observation in observationLog.snapshot() {
            if observation.sessionId != timerRow.sessionId { continue }
            if observation.sequence >= timerRow.sequence { continue }
            guard WatchObservationKind.efforts.contains(observation.kind) else { continue }
            if newest.map({ observation.sequence > $0.sequence }) ?? true { newest = observation }
        }
        return newest
    }

    /// Copies the timer's identity into a new row — timers advance by append too.
    ///
    /// `recordId` is supplied when the row comes from a message rather than from
    /// the wrist, so the id can be derived from the message and be replayable.
    private func timerRowFrom(
        _ timer: WatchTimerRecord,
        recordId: String? = nil,
        recordedAt: Date,
        pausedAt: Date? = nil,
        clearPause: Bool = false,
        accumulatedPauseMs: Int? = nil,
        stoppedAt: Date? = nil
    ) -> WatchTimerRecord {
        WatchTimerRecord(
            recordId: recordId ?? newId(),
            sessionId: timer.sessionId,
            recordedAt: recordedAt,
            kind: timer.kind,
            startedAt: timer.startedAt,
            pausedAt: clearPause ? nil : (pausedAt ?? timer.pausedAt),
            stoppedAt: stoppedAt ?? timer.stoppedAt,
            accumulatedPauseMs: accumulatedPauseMs ?? timer.accumulatedPauseMs,
            plannedDurationMs: timer.plannedDurationMs,
            sessionExerciseId: timer.sessionExerciseId
        )
    }

    @discardableResult
    private func appendTimer(_ row: WatchTimerRecord) async -> WatchTimerRecord {
        let stored = await store.append(.timer(row))
        guard let timer = stored.timerRow else { return row }
        timerLog.append(timer)
        emit(
            timerState(
                sessionId: timer.sessionId,
                timer: timer,
                sentAt: timer.recordedAt,
                messageId: messageId(for: timer.recordId)
            )
        )
        return timer
    }

    /// The most recently started timer of `kind`, or of any kind when `kind` is
    /// nil — which is the timer the user is looking at.
    private func activeTimer(_ kind: String?) -> WatchTimerRecord? {
        newestTimer(kind: kind)
    }

    private func newestTimer(kind: String?) -> WatchTimerRecord? {
        guard let sessionId = state.record()?.sessionId else { return nil }
        var newest: WatchTimerRecord?
        for timer in timerLog.snapshot() {
            if timer.sessionId != sessionId { continue }
            if let kind, timer.kind != kind { continue }
            if newest.map({ timer.sequence > $0.sequence }) ?? true { newest = timer }
        }
        return newest
    }

    /// Whether a phone's session-scoped frame applies at all (D-79): it must
    /// name the session the watch holds. A frame that names none, or names
    /// another one, is refused whole — nothing applied, nothing stored, nothing
    /// emitted.
    private func guardSession(_ envelope: [String: Any]) -> Bool {
        guard let held = state.record(),
              let sessionId = envelope["sessionId"] as? String
        else { return false }
        return sessionId == held.sessionId
    }

    /// Whether the newest row of `kind` is one a phone message wrote — the rows
    /// whose id is derived from the message that named them (D-80).
    private func senderWroteTimer(_ kind: String) -> Bool {
        newestTimer(kind: kind).map(isTimerFromMessage) ?? false
    }

    /// Whether `timer` came from a message the phone sent rather than from this
    /// watch's own Start (D-3). Only the former carries a slot the wrist can be
    /// on the wrong side of; a clock the wrist started keeps running across a
    /// jump (S-1403).
    public func isTimerFromMessage(_ timer: WatchTimerRecord) -> Bool {
        timer.recordId.hasPrefix(Self.timerPrefix)
    }

    private func requireTimerKind(_ kind: String) throws {
        guard WatchTimerKind.all.contains(kind) else {
            throw WatchRecordError.malformed(
                "\"\(kind)\" is not one of \(WatchTimerKind.all.joined(separator: ", "))"
            )
        }
    }

    // MARK: - Confirmation and retention

    /// Records the phone's receipt of the observations behind `entryIds`.
    ///
    /// A receipt is an append of its own: the watch must remember what it may
    /// drop across a relaunch, without rewriting an observation.
    public func confirmObservations(_ entryIds: [String]) async -> [String] {
        let wanted = Set(entryIds)
        let acknowledged = observationLog.snapshot().filter {
            wanted.contains($0.entryId) && $0.confirmedAt == nil
        }
        guard !acknowledged.isEmpty else { return [] }

        let now = clock()
        _ = await store.append(
            .confirmation(
                WatchConfirmationRecord(
                    recordId: newId(),
                    // A receipt names the session it belongs to; a standalone
                    // nutrition quick-log has none, so the row's own id stands
                    // in.
                    sessionId: state.record()?.sessionId ?? acknowledged[0].sessionId,
                    recordedAt: now,
                    observationIds: acknowledged.map(\.recordId)
                )
            )
        )

        let acknowledgedIds = Set(acknowledged.map(\.recordId))
        acknowledgementLog.acknowledge(acknowledgedIds)
        observationLog.map { observation in
            acknowledgedIds.contains(observation.recordId)
                ? observation.withConfirmation(now)
                : observation
        }

        return acknowledged.map(\.recordId)
    }

    /// Drops confirmed observations. Unconfirmed ones stay until the phone
    /// acknowledges them.
    public func pruneConfirmed() async -> [String] {
        let pruned = await store.pruneConfirmed()
        trimPrunedObservations(pruned)
        return pruned
    }

    /// Drops the water taps the phone confirmed that were logged before
    /// `cutoff`; unconfirmed taps and every other kind of row stay (plan 96
    /// D-43, D-44). Its one caller is `WatchWaterState.restore()`, at launch.
    public func pruneWaterTaps(loggedBefore cutoff: Date) async -> [String] {
        let pruned = await store.pruneWaterTaps(loggedBefore: cutoff)
        trimPrunedObservations(pruned)
        return pruned
    }

    /// Takes the rows a prune dropped out of memory too.
    private func trimPrunedObservations(_ pruned: [String]) {
        let dropped = Set(pruned)
        observationLog.prune(dropped)
        // D-52: a pruned row takes its projection lens with it. A correction or
        // deletion marker left behind would override or hide the fresh row when
        // the same id is re-carried.
        lensLog.prune(dropped)
    }

    // MARK: - Emission

    private func observationsUp(
        sessionId: String,
        record: WatchObservationRecord,
        sentAt: Date,
        messageId: String
    ) -> [String: Any] {
        [
            "protocolVersion": SyncProtocolValidator.protocolVersion,
            "messageId": messageId,
            "sessionId": sessionId,
            "type": "observations_up",
            "origin": "watch",
            "sentAt": utcIso(sentAt),
            "payload": ["events": [record.payload]],
        ]
    }

    private func timerState(
        sessionId: String,
        timer: WatchTimerRecord,
        sentAt: Date,
        messageId: String
    ) -> [String: Any] {
        [
            "protocolVersion": SyncProtocolValidator.protocolVersion,
            "messageId": messageId,
            "sessionId": sessionId,
            "type": "timer_state",
            "origin": "watch",
            "sentAt": utcIso(sentAt),
            "payload": ["timers": [timer.kind: timer.toTimerJson()]],
        ]
    }

    /// The session's own state change, as the phone's mirror reads it. The index
    /// travels only with `exercise_advanced` — the schema allows it nowhere else.
    private func lifecycle(_ row: WatchSessionRecord, state: String) -> [String: Any] {
        var payload: [String: Any] = [
            "state": state,
            "at": utcIso(row.recordedAt),
        ]
        if state == WatchLifecycleState.exerciseAdvanced {
            payload["exerciseIndex"] = row.currentExerciseIndex
        }

        return [
            "protocolVersion": SyncProtocolValidator.protocolVersion,
            "messageId": messageId(for: row.recordId),
            "sessionId": row.sessionId,
            "type": "session_lifecycle",
            "origin": "watch",
            "sentAt": utcIso(row.recordedAt),
            "payload": payload,
        ]
    }

    /// The delivery key is derived from the row, not minted per attempt: a
    /// replay after a crash re-sends the same message for the same record.
    private func messageId(for recordId: String) -> String { "msg-\(recordId)" }

    private func emit(_ envelope: [String: Any]) {
        onEmit?(envelope)
    }

    /// Refuses to hand out anything the protocol would reject — the watch must
    /// not be the source of a message the phone cannot read.
    private func requireConformant(_ envelope: [String: Any]) throws {
        guard let validator else { return }
        let rejections = validator.validateEnvelope(envelope)
        guard rejections.isEmpty else {
            throw WatchEmissionRejected(
                message: "refusing to emit a non-conformant message: "
                    + "\(rejections[0].description)",
                rejections: rejections
            )
        }
    }

    /// Refuses to apply anything this watch cannot read — version first, then
    /// conformance. A message from a peer speaking another version is rejected
    /// without being interpreted (PROTOCOL.md, "Versioning policy").
    private func requireConformingIncoming(_ envelope: [String: Any]) throws {
        let rejections = SyncProtocolValidator.incomingRejections(validator, envelope)
        guard rejections.isEmpty else {
            noteRefused("frame_rejected", envelope, rejections)
            throw WatchEmissionRejected(
                message: "refusing to apply a message this build cannot read: "
                    + "\(rejections[0].description)",
                rejections: rejections
            )
        }
    }

    /// Records a refused frame (plan 142 D-14207); never changes what happens next.
    private func noteRefused(_ kind: String, _ envelope: [String: Any], _ rejections: [SyncProtocolRejection]) {
        diagnostics?.note(
            kind,
            session: envelope["sessionId"] as? String,
            // The code and the path only: a rejection's message can quote the offending value (D-14211).
            detail: "\(envelope["type"] as? String ?? "unknown") \(rejections.first.map { "\($0.code) at \($0.path)" } ?? "")"
        )
    }

    private func requireSession() -> WatchSessionRecord {
        guard let current = state.record() else {
            preconditionFailure(
                "no session: create one, or restore the in-progress session first"
            )
        }
        return current
    }
}

private extension StoredWatchRecord {
    var sessionRow: WatchSessionRecord? {
        if case .session(let row) = self { return row }
        return nil
    }

    var observationRow: WatchObservationRecord? {
        if case .observation(let row) = self { return row }
        return nil
    }

    var timerRow: WatchTimerRecord? {
        if case .timer(let row) = self { return row }
        return nil
    }

    var sensorSampleRow: WatchSensorSampleRecord? {
        if case .sensorSample(let row) = self { return row }
        return nil
    }
}
