#if DEBUG
import AppKit
import IntervalRoomCore
import SwiftUI

@MainActor
public enum WorkedFrame {
    public static func write(to destination: URL, largeType: Bool = false) throws {
        var now = 0.0
        let clock = { now }
        let trainer = SimulatedTrainer(clock: clock)
        let store = try RideStore(path: ":memory:")
        let engine = SessionEngine(trainer: trainer, store: store, clock: clock)
        guard let preset = try Preset.bundled().first(where: { $0.id == "tempo-3x8" }) else {
            throw WorkoutError.catalog
        }
        engine.scan()
        try engine.start(preset.plan(ftp: 200))
        while (engine.snapshot.record?.active ?? 0) < 1308, now < 1320 {
            now += 0.25
            engine.update()
        }
        let frame = engine.snapshot
        guard frame.step == 3, frame.remaining == 312, frame.acknowledged == .power(164) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let dashboard = RideDashboard(session: frame, instrumentsOnly: false, largeType: largeType)
            .preferredColorScheme(.dark)
            .frame(width: largeType ? 675 : 1200, alignment: .top)
            .frame(minHeight: largeType ? 0 : 660, alignment: .top)
            .background(RideColors.pine)
        let renderer = ImageRenderer(content: dashboard)
        renderer.scale = 2
        guard let image = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try png.write(to: destination, options: .atomic)
    }
}
#endif
