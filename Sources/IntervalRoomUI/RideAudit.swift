import AppKit
import Foundation
import IntervalRoomCore

/// Local newline-delimited JSON. Only fixed event names and selected numerical ride fields enter this file.
@MainActor
final class RideAudit: ObservableObject {
    static let shared = RideAudit()
    let file: URL
    @Published private(set) var enabled: Bool
    @Published private(set) var failure: String?
    private let defaults: UserDefaults
    private let queue = DispatchQueue(label: "IntervalRoom.audit", qos: .utility)
    private var checkout = false
    private var lastSample = -Double.infinity
    private var lastPhase: RidePhase?
    private let limit: Int

    init(folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("IntervalRoom/Audits"), defaults: UserDefaults = .standard, limit: Int = 2_000_000) {
        self.defaults = defaults
        self.limit = limit
        file = folder.appendingPathComponent("ride.jsonl")
        enabled = defaults.bool(forKey: "localRideAudit")
        if enabled { write("audit_open") }
    }

    func setEnabled(_ value: Bool) {
        guard value != enabled else { return }
        if enabled { write("audit_off") }
        enabled = value
        defaults.set(value, forKey: "localRideAudit")
        lastPhase = nil
        lastSample = -.infinity
        if enabled { failure = nil; write("audit_on") }
    }

    func beginCheckout() {
        checkout = true
        enabled = true
        failure = nil
        lastSample = -.infinity
        lastPhase = nil
        write("checkout_begin")
    }

    func endCheckout() {
        guard checkout else { return }
        write("checkout_end")
        checkout = false
        enabled = defaults.bool(forKey: "localRideAudit")
    }

    func observe(_ snapshot: SessionSnapshot, source: RideSource, now: Double) {
        guard enabled, snapshot.record != nil else { return }
        guard lastPhase != snapshot.phase || now - lastSample >= (checkout ? 1 : 5) else { return }
        lastSample = now
        lastPhase = snapshot.phase
        write("ride_sample", ["source": source.rawValue, "phase": String(describing: snapshot.phase),
            "difficulty_pct": snapshot.intensity, "step": snapshot.step + 1, "power_w": snapshot.measuredWatts as Any,
            "cadence_rpm": snapshot.cadence as Any, "requested": snapshot.requested?.description as Any,
            "sent": snapshot.sent?.description as Any, "acknowledged": snapshot.acknowledged?.description as Any,
            "active_s": snapshot.record?.active as Any, "checkpoint_s": snapshot.durableElapsed,
            "storage_error": snapshot.storageError, "load_warning": snapshot.loadWarning])
    }

    func write(_ event: String, _ fields: [String: Any] = [:]) {
        guard enabled else { return }
        var entry = fields
        entry["event"] = event
        entry["schema"] = 1
        entry["unix_s"] = Date().timeIntervalSince1970
        let file = self.file, limit = self.limit
        let row = entry
        queue.async {
            do {
                let fm = FileManager.default
                var line = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
                line.append(10)
                try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                if fm.fileExists(atPath: file.path) {
                    let attributes = try fm.attributesOfItem(atPath: file.path)
                    let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
                    if size + line.count > limit {
                        let previous = file.deletingPathExtension().appendingPathExtension("previous.jsonl")
                        if fm.fileExists(atPath: previous.path) { try fm.removeItem(at: previous) }
                        try fm.moveItem(at: file, to: previous)
                    }
                }
                if fm.fileExists(atPath: file.path) {
                    let handle = try FileHandle(forWritingTo: file)
                    defer { try? handle.close() }
                    try handle.seekToEnd()
                    try handle.write(contentsOf: line)
                } else {
                    try line.write(to: file, options: .atomic)
                }
            } catch {
                DispatchQueue.main.async { self.failure = "Audit log could not be written." }
            }
        }
    }

    func flush() async {
        await withCheckedContinuation { done in queue.async { done.resume() } }
    }

    func reveal() {
        queue.async { [file] in
            DispatchQueue.main.async { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        }
    }
}
