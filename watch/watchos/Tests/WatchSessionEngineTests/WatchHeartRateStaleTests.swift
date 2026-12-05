//
//  WatchHeartRateStaleTests.swift
//  WatchSessionEngineTests
//
//  S-35501 to S-35505 of
//  `docs/plans/2026-12-02-355-watch-hr-stale-and-rating-close-plan/2026-12-02-355-watch-hr-stale-and-rating-close-plan.md`
//  — a beat stored more than 15 s before the clock reads "--" (S-35502),
//  exactly 15 s old still reads the number (S-35501), a new beat clears the
//  stale mark (S-35503), no beat at all reads nothing (S-35504), and the
//  staleness is judged against the instant the beat was stored (S-35505).
//

import XCTest

@testable import WatchSessionEngine

/// `plannedSlot` is private to `WatchLoggingStatusTests`, so the stale tests
/// carry their own copy of the same planned bench row.
private func stalePlannedSlot(_ id: String = "sx-bench") -> [String: Any] {
    var slot: [String: Any] = [
        "sessionExerciseId": id,
        "exerciseId": "ex-bench",
        "name": "Bench Press",
        "capabilities": ["sets", "reps", "load"],
    ]
    slot["plannedSets"] = [
        ["reps": 10, "loadKg": 40],
        ["reps": 8, "loadKg": 42.5],
        ["reps": 8, "loadKg": 42.5],
        ["reps": 6, "loadKg": 45],
    ]
    return slot
}

@MainActor
final class WatchHeartRateStaleTests: XCTestCase {

    /// The recorder-and-state bench the scenarios share: a running engine over
    /// one planned slot, a fake sensor source, a recorder on the harness's own
    /// clock, and the state reading through the same clock.
    private func bench() async -> (
        harness: Harness,
        source: FakeSensorSource,
        recorder: WatchSensorRecorder,
        state: WatchLoggingState,
        model: WatchLoggingModel
    ) {
        let harness = Harness()
        let source = FakeSensorSource()
        let engine = await harness.runningEngine()
        let session = await engine.createSession(
            modality: nil,
            exercises: [stalePlannedSlot()]
        )
        let recorder = WatchSensorRecorder(
            engine: engine,
            source: source,
            clock: harness.clock.call
        )
        await recorder.start(session)
        let state = WatchLoggingState(engine: engine, clock: harness.clock.call, sensors: recorder)
        let model = WatchLoggingModel(state: state, haptics: RecordingHaptics())
        return (harness, source, recorder, state, model)
    }

    // MARK: - S-35501 exactly 15 s old still reads the number

    func testS35501ABeatExactlyFifteenSecondsOldStillReadsTheNumber() async throws {
        let (harness, source, recorder, state, _) = await bench()
        source.beat(143)
        await eventually { recorder.readings.heartRate == 143 }

        harness.clock.advance(15)

        XCTAssertEqual(
            state.sensorLabels.heartRate,
            "143",
            "a beat 15 s old is exactly at the freshness boundary and still reads"
        )
        source.close()
    }

    // MARK: - S-35502 a beat 16 s old reads "--"

    func testS35502AStaleBeatReadsThePlaceholder() async throws {
        let (harness, source, recorder, state, model) = await bench()
        source.beat(143)
        await eventually { recorder.readings.heartRate == 143 }

        harness.clock.advance(16)

        XCTAssertEqual(
            state.sensorLabels.heartRate,
            "--",
            "a beat older than 15 s reads the stale placeholder"
        )
        let line = try XCTUnwrap(model.statusLine)
        XCTAssertTrue(
            line.contains("-- bpm"),
            "the stale placeholder flows into the status line as \"-- bpm\", got \"\(line)\""
        )
        source.close()
    }

    // MARK: - S-35503 a new beat clears the stale mark

    func testS35503ANewBeatClearsTheStaleMark() async throws {
        let (harness, source, recorder, state, _) = await bench()
        source.beat(143)
        await eventually { recorder.readings.heartRate == 143 }
        harness.clock.advance(16)
        XCTAssertEqual(
            state.sensorLabels.heartRate,
            "--",
            "the beat is stale before the new one arrives"
        )

        source.beat(151)
        await eventually { recorder.readings.heartRate == 151 }

        XCTAssertEqual(
            state.sensorLabels.heartRate,
            "151",
            "a new beat ends the stale mark"
        )
        source.close()
    }

    // MARK: - S-35504 no beat at all reads nothing

    func testS35504WithNoBeatTheLabelIsNilAndTheLineHasNoBpm() async throws {
        let (harness, source, _, state, model) = await bench()

        harness.clock.advance(60)

        XCTAssertNil(
            state.sensorLabels.heartRate,
            "no beat was ever stored, so there is no heart rate label"
        )
        let line = model.statusLine
        if let line {
            XCTAssertFalse(
                line.contains("bpm"),
                "a line with no beat never mentions bpm, got \"\(line)\""
            )
        }
        source.close()
    }

    // MARK: - S-35505 staleness is judged from the store instant

    func testS35505TheStalenessIsJudgedFromTheStoreInstant() async throws {
        let (harness, source, recorder, _, _) = await bench()
        let stored = harness.clock.call()
        source.beat(143)
        await eventually { recorder.readings.heartRate == 143 }

        harness.clock.advance(16)

        XCTAssertEqual(
            recorder.readings.heartRateAt,
            stored,
            "heartRateAt is the instant the beat was stored, not the instant it was read"
        )
        source.close()
    }

    // MARK: - S-35511 a clock moved back leaves the beat fresh

    func testS35511ABeatStampedInTheFutureStillReadsTheNumber() async throws {
        let (harness, source, recorder, state, _) = await bench()
        source.beat(143)
        await eventually { recorder.readings.heartRate == 143 }

        // The wrist's clock is corrected 20 s back: the stored beat now sits in the future.
        harness.clock.advance(-20)

        XCTAssertEqual(
            state.sensorLabels.heartRate,
            "143",
            "a negative age is not an old beat, so the number stays"
        )
        source.close()
    }
}
