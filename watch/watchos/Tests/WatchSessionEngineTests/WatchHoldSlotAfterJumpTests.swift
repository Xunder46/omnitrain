//
//  WatchHoldSlotAfterJumpTests.swift
//  WatchSessionEngineTests
//
//  Investigation of the 2026-11-23 holds routine: after the wrist jumped to the
//  next exercise, its first hold timer reached the phone under the PREVIOUS
//  exercise's slot. Each test replays one way of arriving on exercise B, starts
//  the hold, and reads the `sessionExerciseId` the stored timer row and the
//  emitted `timer_state` frame carry.
//

import Foundation
import XCTest

@testable import WatchSessionEngine

private func holdLadderSlot(_ id: String) -> [String: Any] {
    [
        "sessionExerciseId": id,
        "exerciseId": "ex-\(id)",
        "name": id,
        "capabilities": ["time", "hold"],
    ]
}

final class WatchHoldSlotAfterJumpTests: XCTestCase {

    /// A wrist holding hold slots h0, h1, h2; a hold already run and logged on
    /// h0 (start, stop, entry), the wrist now on h0.
    private func wristAfterAHold() async throws -> (FollowHarness, WatchLoggingState) {
        let harness = await FollowHarness().launch()
        _ = await harness.engine.createSession(
            modality: "isometric_stretching",
            exercises: [holdLadderSlot("h0"), holdLadderSlot("h1"), holdLadderSlot("h2")]
        )
        let surface = WatchLoggingState(engine: harness.engine, clock: harness.clock.call)
        await surface.startWork()
        harness.clock.advance(31)
        _ = try await surface.log()
        harness.clock.advance(5)
        harness.clearEmitted()
        return (harness, surface)
    }

    private func current(_ harness: FollowHarness) -> String? {
        harness.engine.currentExercise?["sessionExerciseId"] as? String
    }

    private func lastTimerFrameSlot(_ harness: FollowHarness) -> (slot: String?, state: String?)? {
        for frame in harness.emitted.reversed() where frame["type"] as? String == "timer_state" {
            let timers = (frame["payload"] as? [String: Any])?["timers"] as? [String: Any]
            if let hold = timers?[WatchTimerKind.hold] as? [String: Any] {
                return (hold["sessionExerciseId"] as? String, hold["state"] as? String)
            }
        }
        return nil
    }

    private func assertHoldNames(
        _ slot: String,
        _ harness: FollowHarness,
        _ why: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(
            harness.engine.timerFor(WatchTimerKind.hold)?.sessionExerciseId, slot,
            "\(why): the stored hold row", file: file, line: line
        )
        let frame = lastTimerFrameSlot(harness)
        XCTAssertEqual(frame?.slot, slot, "\(why): the emitted timer_state frame", file: file, line: line)
        XCTAssertEqual(frame?.state, WatchTimerState.running, "\(why): the frame is the running start", file: file, line: line)
    }

    // V1: the plain jump (the engine's select) then Start.
    func testV1PlainJumpThenStart() async throws {
        let (harness, surface) = try await wristAfterAHold()
        _ = await harness.engine.selectExercise(slotId: "h1")
        harness.clock.advance(2)
        await surface.startWork()
        assertHoldNames("h1", harness, "V1")
    }

    // V2: the pager path: focus names h1 first, the engine lands, focus clears.
    func testV2SwipeFocusSetThenClearedThenStart() async throws {
        let (harness, surface) = try await wristAfterAHold()
        surface.focusSlotId = "h1"
        _ = await harness.engine.selectExercise(slotId: "h1")
        surface.focusSlotId = nil
        harness.clock.advance(2)
        await surface.startWork()
        assertHoldNames("h1", harness, "V2")
    }

    // V2b: Start tapped while the focus is on h1 but the engine has not landed.
    func testV2bStartWhileFocusAheadOfEngineStartsNothing() async throws {
        let (harness, surface) = try await wristAfterAHold()
        surface.focusSlotId = "h1"
        await surface.startWork()
        XCTAssertNil(harness.engine.timerFor(WatchTimerKind.hold).flatMap { $0.state == WatchTimerState.running ? $0 : nil })
    }

    // V3: the jump arrives as a phone snapshot that moves the current exercise.
    func testV3PhoneSnapshotMovesTheExerciseThenStart() async throws {
        let (harness, surface) = try await wristAfterAHold()
        let snapshot = harness.phoneFrame(
            "session_snapshot", messageId: "m-snap-1",
            sentAt: utcIso(harness.clock.now),
            payload: [
                "sessionId": harness.sessionId, "revision": 5, "status": "active",
                "currentExerciseIndex": 1,
                "exercises": [holdLadderSlot("h0"), holdLadderSlot("h1"), holdLadderSlot("h2")],
                "entries": [Any](), "timers": [String: Any](),
            ]
        )
        _ = try await harness.engine.applyMessage(snapshot)
        XCTAssertEqual(current(harness), "h1")
        harness.clock.advance(2)
        await surface.startWork()
        assertHoldNames("h1", harness, "V3")
    }

    // V3b: jump, then a STALE phone snapshot (current index 0, sent just
    // before the jump but delivered after it) lands, then Start.
    func testV3bStalePhoneSnapshotAfterTheJumpThenStart() async throws {
        let (harness, surface) = try await wristAfterAHold()
        let staleSentAt = utcIso(harness.clock.now)
        harness.clock.advance(1)
        _ = await harness.engine.selectExercise(slotId: "h1")
        harness.clock.advance(1)
        let snapshot = harness.phoneFrame(
            "session_snapshot", messageId: "m-snap-stale",
            sentAt: staleSentAt,
            payload: [
                "sessionId": harness.sessionId, "revision": 5, "status": "active",
                "currentExerciseIndex": 0,
                "exercises": [holdLadderSlot("h0"), holdLadderSlot("h1"), holdLadderSlot("h2")],
                "entries": [Any](), "timers": [String: Any](),
            ]
        )
        _ = try await harness.engine.applyMessage(snapshot)
        harness.clock.advance(1)
        await surface.startWork()
        // The echo rule (plan 317, D-31701) holds the position: the snapshot
        // was sent before the wrist jumped and echoes the slot it left, so the
        // wrist keeps h1 and the hold the user starts on h1's page is named h1.
        assertHoldNames("h1", harness, "V3b")
    }

    // V4: the jump happens while a rest runs; Start ends the rest.
    func testV4JumpWhileRestRunningThenStart() async throws {
        let (harness, surface) = try await wristAfterAHold()
        _ = try await harness.engine.startTimer(WatchTimerKind.rest)
        harness.clock.advance(3)
        _ = await harness.engine.selectExercise(slotId: "h1")
        harness.clock.advance(2)
        await surface.startWork()
        assertHoldNames("h1", harness, "V4")
    }

    // V5: the previous hold is still RUNNING (never stopped), then jump + Start.
    func testV5PreviousHoldStillRunningThenJumpAndStart() async throws {
        let harness = await FollowHarness().launch()
        _ = await harness.engine.createSession(
            modality: "isometric_stretching",
            exercises: [holdLadderSlot("h0"), holdLadderSlot("h1")]
        )
        let surface = WatchLoggingState(engine: harness.engine, clock: harness.clock.call)
        await surface.startWork()
        harness.clock.advance(10)
        _ = await harness.engine.selectExercise(slotId: "h1")
        harness.clearEmitted()
        harness.clock.advance(2)
        await surface.startWork()
        // The wrist's own clock "stays the running one across a jump": Start is a
        // no-op and the running timer keeps naming h0 while the wrist is on h1.
        // Designed (S-1403): Start is a no-op while the hold runs, so the row
        // keeps naming h0 although the wrist is on h1.
        let row = harness.engine.timerFor(WatchTimerKind.hold)
        XCTAssertEqual(row?.sessionExerciseId, "h0", "V5 documents: the running clock keeps its slot across a jump")
    }

    // V6: a phone `hold: null` clear between the jump and the Start.
    func testV6PhoneHoldClearBetweenJumpAndStart() async throws {
        let (harness, surface) = try await wristAfterAHold()
        _ = await harness.engine.selectExercise(slotId: "h1")
        harness.clock.advance(1)
        _ = try await harness.engine.applyMessage(
            harness.timerState("m-clear", timers: [WatchTimerKind.hold: NSNull()])
        )
        XCTAssertEqual(current(harness), "h1", "V6 a clear does not move the wrist")
        harness.clock.advance(1)
        await surface.startWork()
        assertHoldNames("h1", harness, "V6")
    }

    // V7: the phone pushes a RUNNING hold for the previous exercise h0 (its own
    // interval) after the jump and before Start: the wrist follows it back.
    func testV7PhoneRunningHoldForThePreviousSlotAfterTheJump() async throws {
        let (harness, surface) = try await wristAfterAHold()
        _ = await harness.engine.selectExercise(slotId: "h1")
        harness.clock.advance(1)
        _ = try await harness.engine.applyMessage(
            harness.timerState("m-stale-run", timers: [
                WatchTimerKind.hold: harness.timer(
                    WatchTimerKind.hold, startedAt: utcIso(harness.clock.now), slot: "h0")
            ])
        )
        let landedOn = current(harness)
        harness.clock.advance(1)
        await surface.startWork()
        // Designed (plan 54): a phone work timer naming another slot moves the
        // wrist there, so a phone timer for h0 pulls the wrist back to h0.
        XCTAssertEqual(landedOn, "h0", "V7 documents: a phone timer for the previous slot pulls the wrist back")
    }
}
