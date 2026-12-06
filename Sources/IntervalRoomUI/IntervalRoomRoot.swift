import AppKit
import Combine
import IntervalRoomCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
public struct IntervalRoomRoot: View {
    @StateObject private var startup = Startup()

    public init() {}

    public var body: some View {
        Group {
            if let model = startup.model {
                RoomView(model: model)
            } else if let startupError = startup.error {
                VStack(alignment: .leading, spacing: 24) {
                    MenuHeading("Interval Room", symbol: "mountain.2")
                    MenuPanel {
                        Text("History could not open").font(.title2)
                        Text(startupError).foregroundStyle(RideColors.sage)
                        Button("Try Again", action: startup.load)
                            .buttonStyle(MenuButtonStyle(primary: true))
                    }
                    .padding(.horizontal, 30)
                    Spacer()
                }
            } else {
                ProgressView()
            }
        }
        .frame(minWidth: 675, minHeight: 530)
        .background(MenuColors.ground)
        .foregroundStyle(RideColors.ivory)
        .preferredColorScheme(.dark)
        .task { if startup.model == nil { startup.load() } }
    }
}

@MainActor
private final class Startup: ObservableObject {
    @Published var model: RoomModel?
    @Published var error: String?

    func load() {
        do { model = try RoomModel() } catch { self.error = error.localizedDescription }
    }
}

@MainActor
final class RoomModel: ObservableObject {
    let store: RideStore
    let engine: SessionEngine
    let presets: [Preset]

    @Published var session: SessionSnapshot
    @Published var selected = "easy-fixed-watts"
    @Published var ftpText = ""
    @Published var ceilingText = ""
    @Published var error: String?
    @Published var rides: [RideRecord] = []
    @Published var opened: SavedRide?
    @Published var ftpDecision: String?
    @Published var page: Page = .workouts
    @Published var trainerSheet = false
    @Published var useBluetooth = false
    @Published var test = FTPConfiguration(kind: .ramp)
    @Published var easyText = "60"
    @Published var moderateText = "90"
    @Published var cooldownText = "60"
    @Published var resistanceText = "10"
    @Published private(set) var settingsSaved = false
    private let clock: () -> TimeInterval

    enum Page: String, CaseIterable, Identifiable {
        case workouts = "Workouts"
        case trainer = "Trainer & Settings"
        case ftp = "FTP Tests"
        case history = "History"

        var id: Self { self }
        var icon: String {
            switch self {
            case .workouts: return "point.topleft.down.to.point.bottomright.curvepath"
            case .trainer: return "dot.radiowaves.left.and.right"
            case .ftp: return "gauge.with.dots.needle.50percent"
            case .history: return "book.closed"
            }
        }
    }

    convenience init() throws { try self.init(store: RideStore.applicationStore()) }

    init(store: RideStore) throws {
        self.store = store
        try store.recover()
        presets = try Preset.bundled()
        let origin = ContinuousClock.now
        let clock = {
            let elapsed = origin.duration(to: .now).components
            return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        }
        self.clock = clock
        engine = SessionEngine(trainer: SimulatedTrainer(clock: clock), store: store, clock: clock)
        session = engine.snapshot
        ftpText = try store.ftp().map { String($0.watts) } ?? ""
        ceilingText = UserDefaults.standard.string(forKey: "wattCeiling") ?? ""
        rides = try store.history()
        engine.onAuditEvent = { [weak self] kind, elapsed, command, procedureID in
            RideAudit.shared.write("control", ["kind": kind, "procedure": procedureID as Any, "elapsed_s": elapsed, "command": command?.description as Any,
                                               "source": self?.engine.trainer.source.rawValue as Any])
        }
        engine.onChange = { [weak self] snapshot in
            guard let self else { return }
            self.session = snapshot
            RideAudit.shared.observe(snapshot, source: self.engine.trainer.source, now: clock())
            if snapshot.phase == .finished && snapshot.canLeave { RideAudit.shared.endCheckout() }
        }
    }

    var preset: Preset? { presets.first { $0.id == selected } }
    var ceiling: Int? { Int(ceilingText) }
    var ftp: Int? { Int(ftpText) }
    var canStart: Bool { session.trainer.capabilities != nil && session.measuredWatts != nil && session.canLeave }

    func chooseSimulation() {
        useBluetooth = false
        if session.phase == .paused && engine.trainer.source == .simulated {
            engine.scan()
        } else {
            engine.use(SimulatedTrainer(clock: clock))
        }
    }

    func search() {
        useBluetooth = true
        if engine.trainer.source == .physical { engine.scan() } else { engine.use(BluetoothTrainer()) }
    }

    func connect(to id: UUID) {
        UserDefaults.standard.set(id.uuidString, forKey: "preferredTrainer")
        engine.connect(to: id)
    }

    func saveSettings() {
        perform {
            try validateCeiling()
            if !ftpText.isEmpty && ftp == nil { throw WorkoutError.missingFTP }
            if try store.ftp()?.watts != ftp { try store.setManualFTP(ftp) }
            UserDefaults.standard.set(ceilingText, forKey: "wattCeiling")
            settingsSaved = true
        }
    }

    func editSettings() { if settingsSaved { settingsSaved = false } }

    func startWorkout() {
        perform {
            guard let preset else { return }
            try validateCeiling()
            let plan = try preset.plan(ftp: ftp)
            if preset.id == Preset.checkoutID { RideAudit.shared.beginCheckout() }
            do {
                try engine.start(plan, ceiling: ceiling)
            } catch {
                if preset.id == Preset.checkoutID { RideAudit.shared.endCheckout() }
                throw error
            }
            trainerSheet = false
        }
    }

    func startTest() {
        perform {
            try validateCeiling()
            guard let capabilities = session.trainer.capabilities,
                  let easy = Int(easyText), let cooldown = Int(cooldownText) else { throw WorkoutError.testSettings }
            var configuration = test
            configuration.easyWatts = easy
            configuration.cooldownWatts = cooldown
            if test.kind == .twentyMinute {
                guard let moderate = Int(moderateText), let resistance = Double(resistanceText),
                      resistance.isFinite, (0...3276.7).contains(resistance) else { throw WorkoutError.testSettings }
                configuration.moderateWatts = moderate
                configuration.manualResistance = Int((resistance * 10).rounded())
            }
            try engine.start(configuration.plan(ftp: ftp, capabilities: capabilities, ceiling: ceiling), ceiling: ceiling)
            trainerSheet = false
        }
    }

    func reloadHistory() { perform { rides = try store.history() } }

    func open(_ id: UUID) {
        perform {
            opened = try store.ride(id)
            ftpDecision = try store.ftpDecision(for: id)
        }
    }

    func reviewFinished() {
        guard let id = session.record?.id, session.canLeave else { return }
        engine.resetFinished()
        page = .history
        reloadHistory()
        open(id)
    }

    func decide(_ accept: Bool, id: UUID) {
        perform {
            try store.decideFTP(for: id, accept: accept)
            ftpText = try store.ftp().map { String($0.watts) } ?? ""
            ftpDecision = try store.ftpDecision(for: id)
        }
    }

    func export(_ ride: SavedRide) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "\(ride.record.plan.id).csv"
        if panel.runModal() == .OK, let url = panel.url { perform { try ride.export(to: url) } }
    }

    private func validateCeiling() throws {
        if !ceilingText.isEmpty, !(ceiling.map { (1...32767).contains($0) } ?? false) {
            throw WorkoutError.powerRange
        }
    }

    private func perform(_ operation: () throws -> Void) {
        do { try operation() } catch { self.error = error.localizedDescription }
    }
}

struct RoomView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var model: RoomModel
    @AppStorage("instrumentsOnly") private var instrumentsOnly = false
    @AppStorage("largeType") private var largeType = false
    @AppStorage("landscapeMotion") private var landscapeMotion = true
    private let refresh = Timer.publish(every: 0.15, on: .main, in: .common).autoconnect()
    private let workspace = NSWorkspace.shared.notificationCenter

    var body: some View {
        Group {
            if model.session.phase != .idle, model.session.record != nil {
                ride
            } else {
                RoomMenu(model: model, largeType: $largeType)
            }
        }
        .preferredColorScheme(.dark)
        .onReceive(refresh) { _ in model.engine.update() }
        .onReceive(workspace.publisher(for: NSWorkspace.willSleepNotification).receive(on: RunLoop.main)) { _ in
            model.engine.sleep()
        }
        .onChange(of: model.page) { _, page in if page == .history { model.reloadHistory() } }
        .onChange(of: model.ftpText) { _, _ in model.editSettings() }
        .onChange(of: model.ceilingText) { _, _ in model.editSettings() }
        .sheet(isPresented: $model.trainerSheet) {
            TrainerSheet(model: model, largeType: $largeType)
        }
        .alert("Interval Room", isPresented: Binding(get: { model.error != nil }, set: {
            if !$0 { model.error = nil }
        })) { Button("OK", role: .cancel) {} } message: {
            Text(model.error ?? "")
        }
    }

    private var ride: some View {
        VStack(spacing: 0) {
            GeometryReader { viewport in
                ScrollView {
                    RideDashboard(session: model.session, instrumentsOnly: instrumentsOnly, largeType: largeType,
                              landscapeMotion: landscapeMotion, reduceMotion: reduceMotion, viewportHeight: viewport.size.height, openSavedRide: model.reviewFinished)
                }
            }
            Divider()
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 16) { rideActions; Spacer(); viewActions }
                VStack(alignment: .leading, spacing: 12) {
                    HStack { rideActions }
                    HStack { viewActions }
                }
            }
            .padding(14)
            .background(RideColors.pine)
        }
        .background(RideColors.pine)
    }

    @ViewBuilder private var rideActions: some View {
        if model.session.phase == .finished {
            if model.session.storageError { Button("Retry Save", action: model.engine.retrySave) }
        } else {
            if model.session.phase == .paused {
                Button("Resume", action: model.engine.resume).disabled(!model.session.canResume)
                if model.session.storageError { Button("Retry Save", action: model.engine.retrySave) }
            } else {
                Button("Pause", action: model.engine.pause).keyboardShortcut("p", modifiers: .command)
            }
            if model.session.canEndEffort {
                Button("End Effort", action: model.engine.endRampEffort).buttonStyle(.borderedProminent)
            }
            let testing = model.session.record?.plan.test != nil && model.session.testResult == nil
            Button(testing ? "Abort Test" : "End Ride", role: .destructive, action: model.engine.end)
            if model.session.record?.plan.test == nil {
                HStack(spacing: 8) {
                    Text("Difficulty")
                    effortButton(increase: false)
                    Text("\(model.session.intensity)%")
                        .font(.title3.weight(.semibold)).monospacedDigit()
                        .accessibilityLabel("Current difficulty \(model.session.intensity) percent")
                    effortButton(increase: true)
                }
                .disabled(model.session.phase != .riding && model.session.phase != .pending)
            }
        }
    }

    private func effortButton(increase: Bool) -> some View {
        Button { model.engine.adjustIntensity(by: increase ? 5 : -5) } label: {
            Label(increase ? "+5%" : "−5%", systemImage: increase ? "arrow.up" : "arrow.down")
                .frame(minWidth: 58, minHeight: 25)
        }
        .buttonStyle(MenuButtonStyle(primary: true))
        .keyboardShortcut(increase ? .upArrow : .downArrow, modifiers: [])
        .accessibilityLabel(increase ? "Increase difficulty by five percentage points" : "Decrease difficulty by five percentage points")
        .disabled(increase ? model.session.intensity >= 200 : model.session.intensity <= 5)
    }

    @ViewBuilder private var viewActions: some View {
        Button(instrumentsOnly ? "Show Landscape" : "Instruments Only") { instrumentsOnly.toggle() }
            .keyboardShortcut("i", modifiers: [.command, .shift])
        if model.session.phase == .paused { Button("Trainer") { model.trainerSheet = true } }
    }

}

func rideTime(_ seconds: Double) -> String {
    let second = max(0, Int(seconds.rounded(.down)))
    return "\(second / 60):" + String(format: "%02d", second % 60)
}

func wattsText(_ watts: Double?) -> String {
    watts.map { "\(Int($0.rounded())) W" } ?? "—"
}
