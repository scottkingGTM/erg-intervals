import Foundation
import SQLite3
import XCTest
@testable import IntervalRoomCore

@MainActor
private final class Rig {
    var now = 100.0
    var today = Date(timeIntervalSince1970: 1_700_000_000)
    let path: String
    let store: RideStore
    lazy var trainer = SimulatedTrainer(clock: { [unowned self] in now })
    lazy var engine = SessionEngine(trainer: trainer, store: store, clock: { [unowned self] in now },
                                    wallClock: { [unowned self] in today })

    init(path: String = ":memory:") throws {
        self.path = path
        store = try RideStore(path: path)
    }

    var view: SessionSnapshot { engine.snapshot }

    func start(_ id: String = "easy-fixed-watts", ftp: Int? = nil, ceiling: Int? = nil) throws {
        engine.scan()
        let preset = try XCTUnwrap(Preset.bundled().first { $0.id == id })
        try engine.start(preset.plan(ftp: ftp), ceiling: ceiling)
    }

    func start(_ test: FTPConfiguration) throws {
        engine.scan()
        try engine.start(test.plan(ftp: nil, capabilities: SimulatedTrainer.capabilities, ceiling: nil))
    }

    func run(_ seconds: Double) {
        let end = now + seconds
        while now < end {
            now = min(end, now + 0.25)
            engine.update()
        }
    }

    @discardableResult
    func until(_ limit: Double = 15, _ condition: () -> Bool,
               file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let deadline = now + limit
        while now < deadline, !condition() { run(0.25) }
        let satisfied = condition()
        XCTAssertTrue(satisfied, "Condition did not occur", file: file, line: line)
        return satisfied
    }
}

final class IntervalRoomTests: XCTestCase {
    func testCatalogAndQuantization() throws {
        let all = try Preset.bundled()
        XCTAssertEqual(all.map(\.durationSeconds), [1500, 2400, 3300, 2580, 2700, 2880, 2400, 1500, 180])
        let segments = try XCTUnwrap(all.first { $0.id == "over-unders-3x9" }).steps
        XCTAssertEqual(segments.indices.filter { segments[$0].seconds == 240 }, [7, 14])
        for invalid in [
            #"{"schema_version":1,"workouts":[{"id":"x","revision":1,"unit":"rpm","duration_seconds":1,"steps":[{"seconds":1,"target":1}]}]}"#,
            #"{"schema_version":1,"workouts":[{"id":"x","revision":1,"unit":"watts","duration_seconds":2,"steps":[{"seconds":1,"target":1}]}]}"#
        ] {
            XCTAssertThrowsError(try Preset.decodeCatalog(Data(invalid.utf8)))
        }
        let tempo = try XCTUnwrap(all.first { $0.id == "tempo-3x8" })
        XCTAssertThrowsError(try tempo.plan(ftp: nil))
        let plan = try tempo.plan(ftp: 200)
        let power = TrainerRange(minimum: 2, maximum: 1000, increment: 1)
        let capabilities = TrainerCapabilities(power: power, resistance: nil)
        XCTAssertEqual(plan.steps[3].load, .power(164))
        XCTAssertEqual(plan.target(at: 3, capabilities: capabilities, intensity: 105, ceiling: 170), .power(170))
        XCTAssertNil(plan.target(at: 3, capabilities: capabilities, intensity: 100, ceiling: 1))
        XCTAssertEqual(TrainerRange(minimum: 3, maximum: 40, increment: 5)?.resolve(10.5), 8)
    }

    @MainActor
    func testFullAndShortenedSimulatedRidesReopenFromDisk() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("rides.sqlite").path
        let rig = try Rig(path: path)
        try rig.start()
        XCTAssertNil(rig.view.acknowledged)
        rig.until { rig.view.phase == .riding }
        XCTAssertEqual(rig.view.acknowledged, .power(60))
        rig.until(305) { rig.view.step == 1 }
        XCTAssertEqual(rig.view.acknowledged, .power(80))
        rig.until(905) { rig.view.step == 2 }
        XCTAssertEqual(rig.view.acknowledged, .power(60))
        rig.until(305) { rig.view.canLeave }
        XCTAssertEqual(rig.trainer.sent, [.power(60), .power(80), .power(60), .stop])
        let id = try XCTUnwrap(rig.view.record?.id)
        let reopened = try RideStore(path: path)
        try reopened.recover()
        let saved = try XCTUnwrap(reopened.ride(id))
        XCTAssertEqual(saved.record.state, .completed)
        XCTAssertEqual(saved.record.source, .simulated)
        XCTAssertEqual(saved.record.active, 1500, accuracy: 0.01)
        XCTAssertGreaterThan(saved.record.elapsed, 1505)
        XCTAssertGreaterThan(saved.coverage, 0.99)
        XCTAssertEqual(Set(saved.activeSamples.compactMap(\.stepIndex)), [0, 1, 2])
        XCTAssertEqual(Set(saved.samples.map(\.elapsedSecond)).count, saved.samples.count)
        XCTAssertGreaterThan(try XCTUnwrap(saved.average(step: 1)), try XCTUnwrap(saved.average(step: 0)))

        rig.engine.resetFinished()
        try rig.start()
        rig.until(310) { rig.view.step == 1 }
        rig.run(2)
        rig.engine.end()
        rig.engine.end()
        rig.until { rig.view.canLeave }
        let second = try XCTUnwrap(rig.view.record?.id)
        XCTAssertEqual(try reopened.history().count, 2)
        XCTAssertEqual(try reopened.ride(second)?.record.state, .shortened)
    }

    @MainActor
    func testTempoWorkedFrameAndBoundaryHold() async throws {
        let rig = try Rig()
        try rig.start("tempo-3x8", ftp: 200)
        rig.until(1320) { (rig.view.record?.active ?? 0) >= 1308 }
        XCTAssertEqual(rig.view.step, 3)
        XCTAssertEqual(rig.view.remaining, 312, accuracy: 0.001)
        XCTAssertEqual(rig.view.acknowledged, .power(164))
        XCTAssertEqual(rig.view.profile[4], .power(110))
        XCTAssertEqual(rig.view.intervalProgress, 0.35, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(rig.view.record?.active) / 2580, 0.507, accuracy: 0.001)
        rig.trainer.responseDelay = 2
        rig.until(313) { rig.view.phase == .pending }
        XCTAssertEqual(rig.view.pendingStep, 4)
        XCTAssertEqual(rig.view.record?.active, 1620)
        rig.run(1)
        XCTAssertEqual(rig.view.record?.active, 1620)
        XCTAssertEqual(rig.view.acknowledged, .power(164))
        rig.until { rig.view.step == 4 }
        XCTAssertEqual(rig.view.acknowledged, .power(110))
    }

    @MainActor
    func testPauseWallClockAndExplicitResumeAfterReconnect() async throws {
        let rig = try Rig()
        try rig.start()
        rig.until { rig.view.phase == .leadIn }
        XCTAssertEqual(rig.view.leadIn, 5, accuracy: 0.001)
        rig.until { rig.view.phase == .riding }
        rig.run(12)
        rig.engine.pause()
        let paused = rig.view.record?.active
        let elapsed = try XCTUnwrap(rig.view.record?.elapsed)
        rig.today.addTimeInterval(7200)
        rig.run(30)
        XCTAssertEqual(rig.view.record?.active, paused)
        XCTAssertEqual(try XCTUnwrap(rig.view.record?.elapsed) - elapsed, 30, accuracy: 0.01)
        rig.engine.resume()
        rig.until { rig.view.phase == .leadIn }
        XCTAssertEqual(rig.view.leadIn, 2, accuracy: 0.001)
        rig.run(1.75)
        XCTAssertEqual(rig.view.record?.active, paused)
        rig.until { rig.view.phase == .riding }
        rig.trainer.disconnect()
        let disconnected = rig.view.record?.active
        XCTAssertEqual(rig.view.phase, .paused)
        XCTAssertTrue(rig.view.loadWarning)
        XCTAssertNil(rig.view.measuredWatts)
        rig.engine.scan()
        rig.run(8)
        XCTAssertEqual(rig.view.record?.active, disconnected)
        XCTAssertTrue(rig.view.canResume)
        rig.engine.resume()
        rig.until { rig.view.phase == .riding }
        rig.run(3)
        XCTAssertGreaterThan(try XCTUnwrap(rig.view.record?.active), try XCTUnwrap(disconnected))
        rig.engine.sleep()
        rig.run(30)
        XCTAssertEqual(rig.view.phase, .paused)
    }

    @MainActor
    func testTimeoutEndAndStaleAcknowledgment() async throws {
        let rig = try Rig()
        try rig.start()
        rig.until { rig.view.phase == .riding }
        rig.trainer.suppressResponses = true
        rig.until(305) { rig.view.phase == .pending }
        rig.engine.adjustIntensity(by: 5)
        rig.engine.adjustIntensity(by: 5)
        let old = rig.trainer.generation
        rig.engine.end()
        rig.engine.end()
        rig.run(3.5)
        XCTAssertTrue(rig.view.canLeave)
        XCTAssertTrue(rig.view.loadWarning)
        rig.engine.scan()
        rig.trainer.onEvent?(old, .response(id: 2, success: true, detail: "Late"))
        XCTAssertNil(rig.view.acknowledged)
        XCTAssertEqual(rig.trainer.sent, [.power(60), .power(80)])
        XCTAssertEqual(try rig.store.history().count, 1)
    }

    @MainActor
    func testFivePointDifficultyCarriesIntoNextInterval() async throws {
        let rig = try Rig()
        try rig.start()
        rig.until { rig.view.phase == .riding }
        rig.engine.adjustIntensity(by: -5)
        XCTAssertEqual(rig.view.intensity, 95)
        XCTAssertEqual(rig.view.requested, .power(57))
        rig.until { rig.view.acknowledged == .power(57) }
        rig.until(305) { rig.view.step == 1 }
        XCTAssertEqual(rig.view.acknowledged, .power(76))
        rig.engine.adjustIntensity(by: 5)
        rig.until { rig.view.acknowledged == .power(80) }
        XCTAssertEqual(rig.view.intensity, 100)
    }

    @MainActor
    func testDenialStalePowerAndIntensityCoalescing() async throws {
        let rig = try Rig()
        try rig.start()
        rig.until { rig.view.phase == .riding }
        rig.trainer.responseDelay = 1
        rig.engine.adjustIntensity(by: 5)
        rig.engine.adjustIntensity(by: 5)
        rig.engine.adjustIntensity(by: 5)
        XCTAssertEqual(rig.view.sent, .power(63))
        XCTAssertEqual(rig.view.requested, .power(69))
        XCTAssertEqual(rig.view.acknowledged, .power(60))
        rig.until(3) { rig.view.acknowledged == .power(69) }
        XCTAssertEqual(rig.trainer.sent, [.power(60), .power(63), .power(69)])
        rig.trainer.denyNextResponse = true
        rig.engine.adjustIntensity(by: 5)
        rig.until { rig.view.phase == .paused }
        XCTAssertTrue(rig.view.message?.contains("rejected") == true)
        rig.until { rig.view.canResume }
        rig.engine.resume()
        rig.until { rig.view.phase == .riding }
        rig.trainer.suppressPower = true
        rig.until(6) { rig.view.phase == .paused }
        XCTAssertNil(rig.view.measuredWatts)
        XCTAssertNil(rig.view.cadence)
    }

    func testFTMSPackets() {
        XCTAssertEqual(FTMS.load(.power(260)), [0x05, 0x04, 0x01])
        XCTAssertEqual(FTMS.load(.resistance(100)), [0x04, 0x64, 0])
        XCTAssertEqual(FTMS.load(.stop), [0x08, 0x01])
        XCTAssertEqual(FTMS.range(Data([60, 0, 0xdc, 0x05, 1, 0]))?.maximum, 1500)
        let withCadence = FTMS.telemetry(Data([0x44, 0, 0, 0, 180, 0, 0, 0]))
        XCTAssertEqual(withCadence?.watts, 0)
        XCTAssertEqual(withCadence?.cadence, 90)
        XCTAssertEqual(FTMS.telemetry(Data([0x41, 0, 0x04, 0x01]))?.watts, 260)
        XCTAssertEqual(FTMS.telemetry(Data([0x60, 0, 0, 0, 25, 80, 0]))?.watts, 80)
        XCTAssertEqual(FTMS.telemetry(Data([0x60, 0, 0, 0, 250, 0, 80, 0]))?.watts, 80)
        XCTAssertNil(FTMS.telemetry(Data([0x44, 0, 0, 0, 180, 0, 0])))
    }

    @MainActor
    func testBucketsDistinguishAveragesMissingAndZero() async throws {
        let rig = try Rig()
        try rig.start()
        rig.until { rig.view.phase == .riding }
        rig.trainer.suppressPower = true
        let generation = rig.trainer.generation
        let placement = 2 - (rig.view.record?.elapsed ?? 0).truncatingRemainder(dividingBy: 1)
        rig.run(placement)
        rig.trainer.onEvent?(generation, .telemetry(watts: 80, cadence: 90))
        rig.run(0.25)
        rig.trainer.onEvent?(generation, .telemetry(watts: 100, cadence: nil))
        rig.run(2)
        rig.trainer.onEvent?(generation, .telemetry(watts: 0, cadence: nil))
        rig.run(1)
        rig.engine.end()
        let ride = try XCTUnwrap(try rig.store.ride(XCTUnwrap(rig.view.record?.id)))
        let index = try XCTUnwrap(ride.samples.firstIndex { $0.measuredWatts == 90 })
        XCTAssertNil(ride.samples[index + 1].measuredWatts)
        XCTAssertEqual(ride.samples[index + 2].measuredWatts, 0)
        let csvRows = ride.csv().split(separator: "\n").dropFirst()
        let actual = csvRows.map { $0.split(separator: ",", omittingEmptySubsequences: false)[5] }
        XCTAssertEqual(actual[index], "90.000")
        XCTAssertEqual(actual[index + 1], "")
        XCTAssertEqual(actual[index + 2], "0.000")
    }

    func testFTPScoreFixturesAndCoverageEdges() {
        let ramp = FTPConfiguration(kind: .ramp)
        var values: [Double?] = Array(repeating: 200, count: 130) + Array(repeating: 260, count: 60)
        XCTAssertEqual(FTPScorer.evaluate(configuration: ramp, start: 0, end: 190, power: values,
                                          completedRampSteps: 3, exhaustion: true).estimate, 195)
        XCTAssertNil(FTPScorer.evaluate(configuration: ramp, start: 0, end: 190, power: values,
                                        completedRampSteps: 3).estimate)
        values[189] = nil
        XCTAssertNil(FTPScorer.evaluate(configuration: ramp, start: 0, end: 190, power: values,
                                        completedRampSteps: 3, exhaustion: true).estimate)

        let timed = FTPConfiguration(kind: .twentyMinute)
        values = Array(repeating: 220, count: 1200)
        for index in stride(from: 0, to: 1200, by: 20) { values[index] = nil }
        XCTAssertEqual(FTPScorer.evaluate(configuration: timed, start: 0, end: 1200, power: values).estimate, 209)
        XCTAssertNil(FTPScorer.evaluate(configuration: timed, start: 0, end: 1200, power: values,
                                        interruption: "Manual mode lost").estimate)
        values[1] = nil
        XCTAssertNil(FTPScorer.evaluate(configuration: timed, start: 0, end: 1200, power: values).estimate)
        values[21] = nil
        values[22] = nil
        values[23] = nil
        XCTAssertTrue(FTPScorer.evaluate(configuration: timed, start: 0, end: 1200, power: values)
            .invalidReason?.contains("four consecutive") == true)
    }

    @MainActor
    func testBothFTPProtocolsThroughTheSession() async throws {
        let ramp = try Rig()
        try ramp.start(FTPConfiguration(kind: .ramp))
        ramp.until(495) { ramp.view.canEndEffort }
        ramp.run(190)
        ramp.engine.endRampEffort()
        ramp.until { ramp.view.phase == .riding && ramp.view.record?.plan.steps[ramp.view.step].phase == .cooldown }
        XCTAssertNotNil(ramp.view.testResult?.estimate)
        ramp.until(305) { ramp.view.canLeave }

        let timed = try Rig()
        try timed.start(FTPConfiguration(kind: .twentyMinute))
        timed.until(1820) { timed.view.record?.plan.steps[timed.view.step].phase == .timedEffort }
        XCTAssertEqual(timed.view.acknowledged, .resistance(100))
        timed.until(1210) { timed.view.testResult != nil }
        XCTAssertEqual(timed.view.testResult?.validSeconds, 1200)
        XCTAssertNotNil(timed.view.testResult?.estimate)
        timed.until(305) { timed.view.canLeave }
        let ride = try XCTUnwrap(timed.view.record)
        XCTAssertFalse(try timed.store.decideFTP(for: ride.id, accept: true))
        XCTAssertNil(try timed.store.ftp())
    }

    @MainActor
    func testCheckpointFailureRecoveryAndExport() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("rides.sqlite")
        let rig = try Rig(path: url.path)
        try rig.start()
        rig.until { rig.view.phase == .riding }
        rig.run(6)
        let durable = rig.view.durableElapsed
        try sql("CREATE TRIGGER fail_ride BEFORE UPDATE ON rides BEGIN SELECT RAISE(ABORT, 'disk failure'); END", at: url)
        rig.run(5)
        XCTAssertEqual(rig.view.phase, .paused)
        XCTAssertTrue(rig.view.storageError)
        XCTAssertEqual(rig.view.durableElapsed, durable)
        try sql("DROP TRIGGER fail_ride", at: url)
        rig.engine.retrySave()
        XCTAssertFalse(rig.view.storageError)
        XCTAssertGreaterThan(rig.view.durableElapsed, durable)

        let reopened = try RideStore(path: url.path)
        try reopened.recover()
        let recovered = try XCTUnwrap(reopened.history().first)
        XCTAssertEqual(recovered.state, .interrupted)
        let ride = try XCTUnwrap(reopened.ride(recovered.id))
        XCTAssertFalse(ride.samples.isEmpty)
        let csv = folder.appendingPathComponent("ride.csv")
        try ride.export(to: csv)
        let original = try Data(contentsOf: csv)
        XCTAssertEqual(original, Data(ride.csv().utf8))
        XCTAssertThrowsError(try ride.export(to: folder.appendingPathComponent("absent/ride.csv")))
        XCTAssertEqual(try Data(contentsOf: csv), original)
    }

    @MainActor
    func testExistingHistoryMigrationAndIdempotentFTPDecision() async throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("rides.sqlite")
        let rig = try Rig(path: url.path)
        try rig.start()
        rig.engine.end()
        let first = try XCTUnwrap(rig.view.record)
        try sql("DROP TABLE tests; DROP TABLE settings; PRAGMA user_version = 1;", at: url)
        let migrated = try RideStore(path: url.path)
        XCTAssertEqual(try migrated.history().map(\.id), [first.id])
        let config = FTPConfiguration(kind: .ramp)
        let test = FTPScorer.evaluate(configuration: config, start: 0, end: 190,
                                      power: Array(repeating: 260, count: 190), completedRampSteps: 3, exhaustion: true)
        func physical() -> RideRecord {
            RideRecord(id: UUID(), startedAt: Date(), source: .physical, plan: first.plan,
                       trainerModel: nil, trainerFirmware: nil, state: .completed, elapsed: 190, active: 190)
        }
        let accepted = physical()
        let declined = physical()
        try migrated.checkpoint(accepted, samples: [], events: [], test: test)
        try migrated.checkpoint(declined, samples: [], events: [], test: test)
        XCTAssertTrue(try migrated.decideFTP(for: accepted.id, accept: true))
        XCTAssertFalse(try migrated.decideFTP(for: accepted.id, accept: true))
        XCTAssertTrue(try migrated.decideFTP(for: declined.id, accept: false))
        XCTAssertFalse(try migrated.decideFTP(for: declined.id, accept: true))
        let reloaded = try RideStore(path: url.path)
        XCTAssertEqual(try reloaded.ftp(), FTPSetting(watts: 195, testID: accepted.id))
        XCTAssertNil(try reloaded.ride(first.id)?.record.plan.ftp)
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func sql(_ command: String, at url: URL) throws {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        guard sqlite3_exec(db, command, nil, nil, nil) == SQLITE_OK else {
            throw NSError(domain: "SQLite fixture", code: Int(sqlite3_errcode(db)))
        }
    }
}
