//
//  WatchPositionEchoTests.swift
//  WatchSessionEngineTests
//
//  Plan 317 (S-31701..S-31715): when the wrist applies a phone `session_snapshot`
//  for the session it holds, it keeps its OWN current exercise instead of the
//  snapshot's position when the snapshot's position is the slot the wrist itself
//  just left and the snapshot was sent inside the echo window. The cases live in
//  the shared table `watch/contract/watch_position_echo_contract.json`, read by
//  both stacks; each stack also asserts the table's case count.
//

import Foundation
import XCTest

@testable import WatchSessionEngine

final class WatchPositionEchoTests: XCTestCase {

    /// The shared table the two stacks run: loaded straight from the repository,
    /// the way `Fixtures` loads the other contracts.
    private func positionEchoContract() throws -> [String: Any] {
        let url = Fixtures.repositoryRoot.appendingPathComponent(
            "watch/contract/watch_position_echo_contract.json"
        )
        let data = try Data(contentsOf: url)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FixtureError.malformed("watch/contract/watch_position_echo_contract.json")
        }
        return object
    }

    /// The contract's base instant: every offset in the table hangs off it.
    private func baseInstant() throws -> Date {
        let contract = try positionEchoContract()
        guard let text = contract["baseIso"] as? String,
              let base = Self.isoDate(text)
        else {
            XCTFail("the contract names its baseIso")
            throw FixtureError.malformed("baseIso")
        }
        return base
    }

    /// The contract table: cases, ladder ids, case count.
    private func contractTable() throws -> (
        cases: [[String: Any]], ladder: [String]
    ) {
        let contract = try positionEchoContract()
        guard let cases = contract["cases"] as? [[String: Any]],
              let ladder = contract["ladder"] as? [String]
        else {
            XCTFail("the contract carries its cases and ladder")
            throw FixtureError.malformed("cases")
        }
        return (cases, ladder)
    }

    /// The contract's baseIso may carry fractional seconds.
    private static func isoDate(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    private enum FixtureError: Error {
        case malformed(String)
    }

    /// A slot of the echo ladder, the way `holdLadderSlot` builds one.
    private func echoSlot(_ id: String) -> [String: Any] {
        [
            "sessionExerciseId": id,
            "exerciseId": "ex-\(id)",
            "name": id,
            "capabilities": ["time", "hold"],
        ]
    }

    private func currentSlot(_ harness: FollowHarness) -> String? {
        harness.engine.currentExercise?["sessionExerciseId"] as? String
    }

    private func currentSlot(_ engine: WatchSessionEngine) -> String? {
        engine.currentExercise?["sessionExerciseId"] as? String
    }

    /// A wrist on the contract's ladder, before any move.
    private func wristOnLadder(_ ladder: [String], base: Date) async throws -> FollowHarness {
        let harness = await FollowHarness().launch()
        _ = await harness.engine.createSession(
            modality: "sports",
            exercises: ladder.map(echoSlot)
        )
        harness.clock.now = base
        return harness
    }

    /// Applies the wrist's own moves of one contract case, one second apart as
    /// their `atMs` offsets name, and answers the wrist's position before each.
    private func applyMoves(
        _ moves: [[String: Any]], base: Date, harness: FollowHarness
    ) async throws {
        for move in moves {
            let from = move["from"] as? String ?? ""
            XCTAssertEqual(
                currentSlot(harness), from,
                "the case's moves chain from where the wrist stands"
            )
            harness.clock.now = base.addingTimeInterval(
                ((move["atMs"] as? NSNumber)?.doubleValue ?? 0) / 1000
            )
            _ = await harness.engine.selectExercise(slotId: move["to"] as? String ?? "")
        }
    }

    /// The snapshot one contract case applies: the phone's own ladder (or the
    /// case's shortened one), its position, its `sentAt`.
    private func echoFrame(
        sessionId: String, caseMap: [String: Any], contractLadder: [String],
        base: Date, messageId: String
    ) -> [String: Any] {
        let snapshotLadder = (caseMap["snapshotLadder"] as? [String]) ?? contractLadder
        let snapshot = caseMap["snapshot"] as? [String: Any] ?? [:]
        let positionSlot = snapshot["positionSlot"] as? String ?? ""
        let sentAtMs = (snapshot["sentAtMs"] as? NSNumber)?.doubleValue ?? 0
        return [
            "protocolVersion": SyncProtocolValidator.protocolVersion,
            "messageId": messageId,
            "sessionId": sessionId,
            "type": "session_snapshot",
            "origin": "phone",
            "sentAt": utcIso(base.addingTimeInterval(sentAtMs / 1000)),
            "payload": [
                "sessionId": sessionId,
                "revision": 5,
                "status": WatchSessionStatus.active,
                "currentExerciseIndex": snapshotLadder.firstIndex(of: positionSlot) ?? 0,
                "exercises": snapshotLadder.map(echoSlot),
                "entries": [Any](),
                "timers": [String: Any](),
            ] as [String: Any],
        ]
    }

    // MARK: - S-31701..S-31709, S-31715 every contract case

    func testS31701ToS31715EveryContractCaseHoldsOrAppliesAsTheTableSays() async throws {
        let table = try contractTable()
        // S-31715: the case count is read from the file and pinned to a literal,
        // so a case dropped on either stack cannot go unnoticed.
        XCTAssertEqual(table.cases.count, 11, "the contract carries all eleven cases")
        let base = try baseInstant()

        for (offset, caseMap) in table.cases.enumerated() {
            let name = caseMap["name"] as? String ?? "case \(offset)"
            let start = caseMap["start"] as? String ?? table.ladder.first ?? ""
            let expect = caseMap["expect"] as? String ?? ""

            let harness = await FollowHarness().launch()
            _ = await harness.engine.createSession(
                modality: "sports",
                exercises: table.ladder.map(echoSlot)
            )
            // Position on `start` before the clock is set to the contract's base
            // (only needed when `start` is not the ladder's first slot).
            if start != table.ladder.first {
                harness.clock.now = base.addingTimeInterval(-1)
                _ = await harness.engine.selectExercise(slotId: start)
            }
            harness.clock.now = base

            try await applyMoves(
                (caseMap["moves"] as? [[String: Any]]) ?? [], base: base, harness: harness
            )

            let frame = echoFrame(
                sessionId: harness.sessionId, caseMap: caseMap,
                contractLadder: table.ladder, base: base,
                messageId: "echo-case-\(offset)"
            )
            _ = try await harness.engine.applyMessage(frame)

            XCTAssertEqual(
                currentSlot(harness), expect,
                "\(name): the position the snapshot is applied with"
            )
        }
    }

    // MARK: - S-31710 the rest of the snapshot applies exactly as today

    func testS31710AnEchoSnapshotStillStoresItsEntryAndAdoptsItsRestTimer() async throws {
        let base = try baseInstant()
        let harness = try await wristOnLadder(["sx-a", "sx-b", "sx-c"], base: base)

        _ = await harness.engine.selectExercise(slotId: "sx-b")
        let frame = harness.phoneFrame(
            "session_snapshot",
            messageId: "echo-31710",
            sentAt: utcIso(base.addingTimeInterval(1)),
            payload: [
                "sessionId": harness.sessionId,
                "revision": 5,
                "status": WatchSessionStatus.active,
                "currentExerciseIndex": 0,
                "exercises": [echoSlot("sx-a"), echoSlot("sx-b"), echoSlot("sx-c")],
                "entries": [phoneEntry("e-31710", at: utcIso(base), slot: "sx-c")],
                "timers": [
                    WatchTimerKind.rest: harness.timer(
                        WatchTimerKind.rest, startedAt: utcIso(base), slot: "sx-b"
                    )
                ],
            ]
        )

        _ = try await harness.engine.applyMessage(frame)

        XCTAssertEqual(
            currentSlot(harness), "sx-b",
            "S-31710 the echo of the slot just left is held"
        )
        XCTAssertEqual(
            harness.engine.entries.map(\.entryId), ["e-31710"],
            "S-31710 the snapshot's entry is stored exactly as without the echo"
        )
        XCTAssertEqual(
            harness.engine.timerFor(WatchTimerKind.rest)?.state, WatchTimerState.running,
            "S-31710 the rest timer is adopted exactly as without the echo"
        )
    }

    /// A phone `set` entry, the shape `WatchStaleSnapshotTests` copies.
    private func phoneEntry(_ entryId: String, at loggedAt: String, slot: String) -> [String: Any] {
        [
            "entryId": entryId,
            "eventId": entryId,
            "kind": "set",
            "loggedAt": loggedAt,
            "sessionExerciseId": slot,
            "exerciseId": "ex-\(slot)",
            "reps": 8,
            "loadKg": 60,
        ]
    }

    // MARK: - S-31712 a phone lifecycle move is never held

    func testS31712APhoneLifecycleMoveInsideTheWindowIsNeverHeld() async throws {
        let base = try baseInstant()
        let harness = try await wristOnLadder(["sx-a", "sx-b", "sx-c"], base: base)

        _ = await harness.engine.selectExercise(slotId: "sx-b")
        harness.clock.now = base.addingTimeInterval(1)
        let payload: [String: Any] = [
            "state": WatchLifecycleState.exerciseAdvanced,
            "at": utcIso(harness.clock.now),
            "exerciseIndex": 0,
        ]
        _ = try await harness.engine.applyMessage(
            harness.phoneFrame(
                "session_lifecycle", messageId: "life-31712",
                sentAt: utcIso(harness.clock.now), payload: payload
            )
        )

        XCTAssertEqual(
            currentSlot(harness), "sx-a",
            "S-31712 the phone's own move applies whatever the wrist remembered"
        )
    }

    // MARK: - S-31713 a relaunch forgets the moves: the documented limit

    func testS31713ARelaunchedEngineAppliesTheEchoAsToday() async throws {
        let base = try baseInstant()
        let store = InMemoryWatchSessionStore()

        let first = await FollowHarness(store: store).launch()
        _ = await first.engine.createSession(
            modality: "sports",
            exercises: [echoSlot("sx-a"), echoSlot("sx-b"), echoSlot("sx-c")]
        )
        first.clock.now = base
        _ = await first.engine.selectExercise(slotId: "sx-b")

        // A second engine over the same storage — a relaunch, not a hand-over.
        let second = await FollowHarness(store: store).launch()
        let frame = second.phoneFrame(
            "session_snapshot",
            messageId: "echo-31713",
            sentAt: utcIso(base.addingTimeInterval(1)),
            payload: [
                "sessionId": second.sessionId,
                "revision": 5,
                "status": WatchSessionStatus.active,
                "currentExerciseIndex": 0,
                "exercises": [echoSlot("sx-a"), echoSlot("sx-b"), echoSlot("sx-c")],
                "entries": [Any](),
                "timers": [String: Any](),
            ]
        )
        _ = try await second.engine.applyMessage(frame)

        XCTAssertEqual(
            currentSlot(second.engine), "sx-a",
            "S-31713 the moves live in memory only: after a relaunch the snapshot applies as today"
        )
    }

    // MARK: - S-31714 the diagnostics note

    func testS31714AHeldEchoWritesOnePositionKeptNoteAndAnAppliedOneWritesNone() async throws {
        let base = try baseInstant()

        // S-31701's sequence on an engine that notes to a real log.
        let keptDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("watch-position-echo-kept-\(UUID().uuidString)", isDirectory: true)
        let keptLog = WatchDiagnosticsLog(directory: keptDirectory, clock: TestClock(base).call)
        let heldClock = TestClock(base)
        let held = WatchSessionEngine(
            store: InMemoryWatchSessionStore(),
            onEmit: { _ in },
            validator: Harness.validator(),
            clock: heldClock.call,
            idFactory: { UUID().uuidString },
            sessionIdFactory: { "s-echo-diag" },
            diagnostics: keptLog
        )
        await held.restore()
        _ = await held.createSession(
            modality: "sports",
            exercises: [echoSlot("sx-a"), echoSlot("sx-b"), echoSlot("sx-c")]
        )
        _ = await held.selectExercise(slotId: "sx-b")
        _ = try await held.applyMessage(
            echoFrame(
                sessionId: "s-echo-diag",
                caseMap: ["snapshot": ["sentAtMs": 1000, "positionSlot": "sx-a"]],
                contractLadder: ["sx-a", "sx-b", "sx-c"],
                base: base, messageId: "echo-31714-kept"
            )
        )

        let keptEvents = keptLog.events().filter { $0.kind == "position_kept" }
        XCTAssertEqual(keptEvents.count, 1, "S-31714 a kept position notes once")
        XCTAssertEqual(keptEvents.first?.detail, "kept=sx-b echo=sx-a", "S-31714 the note names the slot ids")
        XCTAssertEqual(keptEvents.first?.session, "s-echo-diag", "S-31714 the note names the session")

        // S-31708's sequence: no wrist move, no note.
        let appliedDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("watch-position-echo-none-\(UUID().uuidString)", isDirectory: true)
        let appliedLog = WatchDiagnosticsLog(directory: appliedDirectory, clock: TestClock(base).call)
        let appliedClock = TestClock(base)
        let applied = WatchSessionEngine(
            store: InMemoryWatchSessionStore(),
            onEmit: { _ in },
            validator: Harness.validator(),
            clock: appliedClock.call,
            idFactory: { UUID().uuidString },
            sessionIdFactory: { "s-echo-diag-none" },
            diagnostics: appliedLog
        )
        await applied.restore()
        _ = await applied.createSession(
            modality: "sports",
            exercises: [echoSlot("sx-a"), echoSlot("sx-b"), echoSlot("sx-c")]
        )
        _ = try await applied.applyMessage(
            echoFrame(
                sessionId: "s-echo-diag-none",
                caseMap: ["snapshot": ["sentAtMs": 1000, "positionSlot": "sx-b"]],
                contractLadder: ["sx-a", "sx-b", "sx-c"],
                base: base, messageId: "echo-31714-none"
            )
        )

        XCTAssertTrue(
            appliedLog.events().filter { $0.kind == "position_kept" }.isEmpty,
            "S-31714 an applied position notes nothing"
        )
        XCTAssertEqual(
            currentSlot(applied), "sx-b",
            "S-31714 the applied sequence moved the wrist as the table says"
        )
    }

    // MARK: - the diagnostics-note engine S-31714ext and S-31719 build by hand

    /// An engine that notes to a fresh log over an in-memory store, its
    /// sessions named in turn by `sessionIds` (one per `createSession`), the
    /// clock at `base` and restored — the shape the S-31714 test builds.
    private func notedEngine(
        _ base: Date, sessionIds: [String], name: String
    ) async -> (engine: WatchSessionEngine, clock: TestClock, log: WatchDiagnosticsLog) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("watch-position-echo-\(name)-\(UUID().uuidString)", isDirectory: true)
        let log = WatchDiagnosticsLog(directory: directory, clock: TestClock(base).call)
        let clock = TestClock(base)
        let names = SessionNameSequence(sessionIds)
        let engine = WatchSessionEngine(
            store: InMemoryWatchSessionStore(),
            onEmit: { _ in },
            validator: Harness.validator(),
            clock: clock.call,
            idFactory: { UUID().uuidString },
            sessionIdFactory: { names.next() },
            diagnostics: log
        )
        await engine.restore()
        return (engine, clock, log)
    }

    /// A phone `session_lifecycle` frame naming `sessionId`, the shape the
    /// S-31712 test builds over the harness.
    private func lifecycleFrame(
        sessionId: String, messageId: String, at: Date, exerciseIndex: Int
    ) -> [String: Any] {
        [
            "protocolVersion": SyncProtocolValidator.protocolVersion,
            "messageId": messageId,
            "sessionId": sessionId,
            "type": "session_lifecycle",
            "origin": "phone",
            "sentAt": utcIso(at),
            "payload": [
                "state": WatchLifecycleState.exerciseAdvanced,
                "at": utcIso(at),
                "exerciseIndex": exerciseIndex,
            ] as [String: Any],
        ]
    }

    // MARK: - S-31714 extension: a snapshot that has caught up notes nothing

    func testS31714ExtensionASnapshotCaughtUpWithTheWristWritesNoPositionKeptNote() async throws {
        let base = try baseInstant()
        let built = await notedEngine(base, sessionIds: ["s-echo-caught"], name: "31714-caught")
        let engine = built.engine

        // The wrist goes a→b and then back b→a, so the memory holds a leave of
        // `sx-a`; a snapshot that names `sx-a` (sent +4000) has caught up with
        // the wrist, so nothing is held and nothing is noted. (Contract case
        // S-31705's single move would leave no memory of the slot it names, so it
        // could not show the arm that keeps a caught-up snapshot silent.)
        _ = await engine.createSession(
            modality: "sports",
            exercises: [echoSlot("sx-a"), echoSlot("sx-b"), echoSlot("sx-c")]
        )
        _ = await engine.selectExercise(slotId: "sx-b")
        _ = await engine.selectExercise(slotId: "sx-a")
        _ = try await engine.applyMessage(
            echoFrame(
                sessionId: "s-echo-caught",
                caseMap: ["snapshot": ["sentAtMs": 4000, "positionSlot": "sx-a"]],
                contractLadder: ["sx-a", "sx-b", "sx-c"],
                base: base, messageId: "echo-31714-caught"
            )
        )

        XCTAssertTrue(
            built.log.events().filter { $0.kind == "position_kept" }.isEmpty,
            "S-31714ext a snapshot that has caught up with the wrist is not held, so nothing is noted"
        )
        XCTAssertEqual(
            currentSlot(engine), "sx-a",
            "S-31714ext the caught-up snapshot changed nothing"
        )
    }

    // MARK: - S-31717 the memory holds eight moves

    func testS31717EightMovesLaterTheFirstLeaveIsStillRemembered() async throws {
        let base = try baseInstant()
        let harness = try await wristOnLadder(["sx-a", "sx-b", "sx-c"], base: base)

        // Exactly eight wrist moves: a→b at 0, then b/c alternating at
        // +1000..+7000. The first move leaves `sx-a`; its leave is 8 moves old
        // when the snapshot lands and must still be remembered.
        _ = await harness.engine.selectExercise(slotId: "sx-b")
        for step in 0..<7 {
            harness.clock.now = base.addingTimeInterval(Double(step + 1))
            _ = await harness.engine.selectExercise(slotId: step % 2 == 0 ? "sx-c" : "sx-b")
        }
        XCTAssertEqual(currentSlot(harness), "sx-c", "eight moves later the wrist is on sx-c")

        let frame = harness.phoneFrame(
            "session_snapshot",
            messageId: "echo-31717",
            sentAt: utcIso(base.addingTimeInterval(8)),
            payload: [
                "sessionId": harness.sessionId,
                "revision": 5,
                "status": WatchSessionStatus.active,
                "currentExerciseIndex": 0,
                "exercises": [echoSlot("sx-a"), echoSlot("sx-b"), echoSlot("sx-c")],
                "entries": [Any](),
                "timers": [String: Any](),
            ]
        )
        _ = try await harness.engine.applyMessage(frame)

        XCTAssertEqual(
            currentSlot(harness), "sx-c",
            "S-31717 the memory holds 8 moves: the first move's leave of sx-a still holds the echo"
        )
    }

    // MARK: - S-31718 a pick of the slot the wrist is already on is no leave

    func testS31718ANoOpPickIsNotALeaveTheSnapshotCanEcho() async throws {
        let base = try baseInstant()
        let harness = try await wristOnLadder(["sx-a", "sx-b", "sx-c"], base: base)

        // The wrist picks the slot it is already on: no move, nothing remembered.
        _ = await harness.engine.selectExercise(slotId: "sx-a")
        // A phone lifecycle then moves the wrist to sx-c: applied, never a
        // wrist move.
        harness.clock.now = base.addingTimeInterval(0.5)
        _ = try await harness.engine.applyMessage(
            harness.phoneFrame(
                "session_lifecycle", messageId: "life-31718",
                sentAt: utcIso(harness.clock.now),
                payload: [
                    "state": WatchLifecycleState.exerciseAdvanced,
                    "at": utcIso(harness.clock.now),
                    "exerciseIndex": 2,
                ]
            )
        )
        XCTAssertEqual(currentSlot(harness), "sx-c", "the lifecycle moved the wrist to sx-c")

        // A snapshot echoing sx-a, sent +1000: the wrist never left sx-a
        // itself, so nothing is held and the position applies.
        let frame = harness.phoneFrame(
            "session_snapshot",
            messageId: "echo-31718",
            sentAt: utcIso(base.addingTimeInterval(1)),
            payload: [
                "sessionId": harness.sessionId,
                "revision": 5,
                "status": WatchSessionStatus.active,
                "currentExerciseIndex": 0,
                "exercises": [echoSlot("sx-a"), echoSlot("sx-b"), echoSlot("sx-c")],
                "entries": [Any](),
                "timers": [String: Any](),
            ]
        )
        _ = try await harness.engine.applyMessage(frame)

        XCTAssertEqual(
            currentSlot(harness), "sx-a",
            "S-31718 the no-op pick is no leave: the snapshot applies"
        )
    }

    // MARK: - S-31719 moves belong to their session

    func testS31719aAMoveOfAnEndedSessionDoesNotHoldTheNextSessionsEcho() async throws {
        let base = try baseInstant()
        let built = await notedEngine(base, sessionIds: ["s-echo-x", "s-echo-y"], name: "31719a")
        let engine = built.engine
        let clock = built.clock
        let ladder = [echoSlot("sx-a"), echoSlot("sx-b"), echoSlot("sx-c")]

        // Session X: the wrist moves a→b at 0; the wrist itself ends X.
        _ = await engine.createSession(modality: "sports", exercises: ladder)
        _ = await engine.selectExercise(slotId: "sx-b")
        _ = await engine.finishSession()

        // Session Y, created at +100: a phone lifecycle moves the wrist in Y
        // to sx-b — applied, and never a wrist move.
        clock.now = base.addingTimeInterval(0.1)
        _ = await engine.createSession(modality: "sports", exercises: ladder)
        clock.now = base.addingTimeInterval(0.5)
        _ = try await engine.applyMessage(
            lifecycleFrame(
                sessionId: "s-echo-y", messageId: "life-31719a",
                at: clock.now, exerciseIndex: 1
            )
        )
        XCTAssertEqual(currentSlot(engine), "sx-b", "the lifecycle moved the wrist in Y to sx-b")

        // A snapshot for Y echoes the slot X left, sent +1000 — inside X's
        // window. X's memory must not leak into Y.
        _ = try await engine.applyMessage(
            echoFrame(
                sessionId: "s-echo-y",
                caseMap: ["snapshot": ["sentAtMs": 1000, "positionSlot": "sx-a"]],
                contractLadder: ["sx-a", "sx-b", "sx-c"],
                base: base, messageId: "echo-31719a"
            )
        )
        XCTAssertEqual(
            currentSlot(engine), "sx-a",
            "S-31719a X's leave of sx-a does not hold Y's snapshot"
        )
    }

    func testS31719bTheNewSessionsFirstMoveDropsTheOldSessionsMemory() async throws {
        let base = try baseInstant()
        let built = await notedEngine(base, sessionIds: ["s-echo-x", "s-echo-y"], name: "31719b")
        let engine = built.engine
        let clock = built.clock
        let ladder = [echoSlot("sx-a"), echoSlot("sx-b"), echoSlot("sx-c")]

        // Session X: the wrist moves a→b at 0; the wrist itself ends X.
        _ = await engine.createSession(modality: "sports", exercises: ladder)
        _ = await engine.selectExercise(slotId: "sx-b")
        _ = await engine.finishSession()

        // Session Y, created at +500: a phone lifecycle moves the wrist in Y
        // to sx-b (unrecorded), then the wrist itself moves b→c at +2000 — the
        // first recorded move of Y, which drops X's memory.
        clock.now = base.addingTimeInterval(0.5)
        _ = await engine.createSession(modality: "sports", exercises: ladder)
        clock.now = base.addingTimeInterval(0.6)
        _ = try await engine.applyMessage(
            lifecycleFrame(
                sessionId: "s-echo-y", messageId: "life-31719b",
                at: clock.now, exerciseIndex: 1
            )
        )
        clock.now = base.addingTimeInterval(2)
        _ = await engine.selectExercise(slotId: "sx-c")
        XCTAssertEqual(currentSlot(engine), "sx-c", "the wrist moved itself to sx-c in Y")

        // A snapshot for Y echoes sx-a, sent +3000: Y never left a itself, so
        // X's leave of a must not count.
        _ = try await engine.applyMessage(
            echoFrame(
                sessionId: "s-echo-y",
                caseMap: ["snapshot": ["sentAtMs": 3000, "positionSlot": "sx-a"]],
                contractLadder: ["sx-a", "sx-b", "sx-c"],
                base: base, messageId: "echo-31719b"
            )
        )
        XCTAssertEqual(
            currentSlot(engine), "sx-a",
            "S-31719b Y's first move dropped X's leave of sx-a"
        )
    }

    // MARK: - the 8-move memory bound

    /// Nine alternating moves evict the first leave; an echo of the slot that
    /// first move left then applies (the 8-move bound). The first move leaves
    /// `sx-a`; the remaining eight alternate between `sx-b` and `sx-c`, so `sx-a`
    /// is left exactly once — that is what makes the eviction observable.
    func testMemoryNineMovesEvictTheFirstLeaveAndAnEchoOfItApplies() async throws {
        let base = try baseInstant()
        let harness = try await wristOnLadder(["sx-a", "sx-b", "sx-c"], base: base)

        _ = await harness.engine.selectExercise(slotId: "sx-b")
        for step in 0..<8 {
            harness.clock.now = base.addingTimeInterval(Double(step + 1))
            _ = await harness.engine.selectExercise(
                slotId: step % 2 == 0 ? "sx-c" : "sx-b"
            )
        }
        XCTAssertEqual(currentSlot(harness), "sx-b", "nine moves later the wrist is on sx-b")

        let frame = harness.phoneFrame(
            "session_snapshot",
            messageId: "echo-memory",
            sentAt: utcIso(base.addingTimeInterval(1)),
            payload: [
                "sessionId": harness.sessionId,
                "revision": 5,
                "status": WatchSessionStatus.active,
                "currentExerciseIndex": 0,
                "exercises": [echoSlot("sx-a"), echoSlot("sx-b"), echoSlot("sx-c")],
                "entries": [Any](),
                "timers": [String: Any](),
            ]
        )
        _ = try await harness.engine.applyMessage(frame)

        XCTAssertEqual(
            currentSlot(harness), "sx-a",
            "the memory holds 8 moves: the evicted leave is no longer remembered"
        )
    }
}

/// Sessions named in turn, one per `createSession`: S-31719's X, then Y.
private final class SessionNameSequence {
    private let names: [String]
    private var nextIndex = 0

    init(_ names: [String]) { self.names = names }

    func next() -> String {
        guard nextIndex < names.count else { return names.last ?? "s-echo-x" }
        defer { nextIndex += 1 }
        return names[nextIndex]
    }
}
