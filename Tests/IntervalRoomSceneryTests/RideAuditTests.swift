import Foundation
import IntervalRoomCore
import XCTest
@testable import IntervalRoomUI

final class RideAuditTests: XCTestCase {
    @MainActor func testCheckoutRideLogsAndRestoresPreference() async throws {
        let id = UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        let defaults = UserDefaults(suiteName: id)!
        defer {
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: folder)
        }
        let audit = RideAudit(folder: folder, defaults: defaults)
        let store = try RideStore(path: ":memory:")
        var now = 0.0
        let engine = SessionEngine(trainer: SimulatedTrainer(clock: { now }), store: store, clock: { now })
        engine.onChange = {
            audit.observe($0, source: .simulated, now: now)
            if $0.phase == .finished && $0.canLeave { audit.endCheckout() }
        }
        engine.scan()
        let preset = try XCTUnwrap(Preset.bundled().first { $0.id == Preset.checkoutID })
        audit.beginCheckout()
        try engine.start(preset.plan(ftp: nil))
        var raised = false, restored = false, paused = false
        for _ in 0..<840 {
            now += 0.25
            engine.update()
            let s = engine.snapshot
            let active = s.record?.active ?? 0
            if s.phase == .riding {
                if active >= 85 && !raised { raised = true; engine.adjustIntensity(by: 5) }
                if active >= 100 && !restored { restored = true; engine.adjustIntensity(by: -5) }
                if active >= 145 && !paused { paused = true; engine.pause() }
            } else if s.phase == .paused && s.canResume { engine.resume() }
            if s.phase == .finished && s.canLeave { break }
        }
        await audit.flush()
        XCTAssertFalse(audit.enabled)
        XCTAssertEqual(try store.history().first?.active, 180)
        let lines = try Data(contentsOf: audit.file).split(separator: 10).map {
            try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0)) as? [String: Any])
        }
        XCTAssertEqual(lines.first?["event"] as? String, "checkout_begin")
        XCTAssertEqual(lines.last?["event"] as? String, "checkout_end")
        XCTAssertTrue(lines.contains { $0["phase"] as? String == "paused" })
        XCTAssertTrue(lines.contains { $0["acknowledged"] as? String == "84 W" })
        XCTAssertTrue(lines.filter { $0["event"] as? String == "ride_sample" }.count >= 180)
        audit.setEnabled(true)
        audit.beginCheckout()
        audit.endCheckout()
        XCTAssertTrue(audit.enabled)
        await audit.flush()
    }

    @MainActor func testLocalAuditOnOffCommandsAndRotation() async throws {
        let id = UUID().uuidString
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(id)
        let defaults = UserDefaults(suiteName: id)!
        defer {
            defaults.removePersistentDomain(forName: id)
            try? FileManager.default.removeItem(at: folder)
        }
        let audit = RideAudit(folder: folder, defaults: defaults, limit: 16000)
        audit.write("disabled_probe")
        await audit.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: audit.file.path))
        audit.setEnabled(true)
        var now = 0.0
        let engine = SessionEngine(trainer: SimulatedTrainer(clock: { now }), store: try RideStore(path: ":memory:"), clock: { now })
        engine.onChange = { audit.observe($0, source: .simulated, now: now) }
        engine.onAuditEvent = { kind, elapsed, command, id in
            audit.write("control", ["kind": kind, "elapsed_s": elapsed, "procedure": id as Any,
                                    "command": command?.description as Any])
        }
        engine.scan()
        let preset = try XCTUnwrap(Preset.bundled().first { $0.id == "easy-fixed-watts" })
        try engine.start(preset.plan(ftp: nil))
        for _ in 0..<52 { now += 0.25; engine.update() }
        audit.setEnabled(false)
        audit.write("disabled_probe")
        await audit.flush()
        func rows(_ file: URL) throws -> [[String: Any]] {
            try Data(contentsOf: file).split(separator: 10).map {
                try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0)) as? [String: Any])
            }
        }
        let previous = folder.appendingPathComponent("ride.previous.jsonl")
        let lines = try rows(audit.file)
        XCTAssertTrue(lines.contains { $0["event"] as? String == "ride_sample" && $0["source"] as? String == "simulated" })
        let ack = try XCTUnwrap(lines.last { $0["kind"] as? String == "acknowledged" })
        XCTAssertEqual(ack["command"] as? String, "60 W")
        XCTAssertTrue(lines.contains { $0["kind"] as? String == "send" && $0["procedure"] as? Int == ack["procedure"] as? Int })
        XCTAssertFalse(lines.contains { $0["event"] as? String == "disabled_probe" })
        XCTAssertEqual(lines.last?["event"] as? String, "audit_off")
        audit.setEnabled(true)
        for i in 0..<400 { audit.write("rotation_probe", ["sequence": i]) }
        audit.setEnabled(false)
        await audit.flush()
        XCTAssertTrue(try rows(previous).contains { $0["event"] as? String == "rotation_probe" })
        XCTAssertEqual(try rows(audit.file).last?["event"] as? String, "audit_off")
        XCTAssertTrue(audit.failure == nil)
    }
}
