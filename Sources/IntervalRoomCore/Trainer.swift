import Foundation

public enum RideSource: String, Codable { case simulated, physical }

public struct TrainerDevice: Identifiable, Equatable {
    public let id: UUID
    public let name: String
}

public struct TrainerCapabilities: Equatable {
    public let power: TrainerRange?
    public let resistance: TrainerRange?
    public let model: String?
    public let firmware: String?

    public init(power: TrainerRange?, resistance: TrainerRange?, model: String? = nil, firmware: String? = nil) {
        self.power = power
        self.resistance = resistance
        self.model = model
        self.firmware = firmware
    }
}

public enum TrainerStatus: Equatable {
    case idle, unavailable(String), searching, connecting, dataOnly(String), controlGranted
    case ready(TrainerCapabilities)

    public var description: String {
        switch self {
        case .idle: return "Choose a trainer"
        case .unavailable(let detail), .dataOnly(let detail): return detail
        case .searching: return "Searching for nearby trainers"
        case .connecting: return "Connecting to trainer"
        case .controlGranted: return "Control granted"
        case .ready: return "Trainer ready"
        }
    }

    public var capabilities: TrainerCapabilities? {
        if case .ready(let capabilities) = self { return capabilities }
        return nil
    }
}

public enum Command: Codable, Equatable, Sendable {
    case power(Int), resistance(Int), stop

    public var watts: Int? {
        if case .power(let watts) = self { return watts }
        return nil
    }

    public var description: String {
        switch self {
        case .power(let watts): return "\(watts) W"
        case .resistance(let raw): return "Manual resistance \(Double(raw) / 10)"
        case .stop: return "Unload"
        }
    }
}

public enum TrainerEvent {
    case status(TrainerStatus)
    case devices([TrainerDevice])
    case telemetry(watts: Int?, cadence: Double?)
    case response(id: UInt64, success: Bool, detail: String)
    case lost(String)
}

@MainActor
public protocol Trainer: AnyObject {
    var source: RideSource { get }
    var generation: UInt64 { get }
    var onEvent: ((UInt64, TrainerEvent) -> Void)? { get set }
    func scan()
    func connect(to id: UUID)
    func send(_ command: Command, id: UInt64)
    func invalidate()
    func tick(_ now: TimeInterval)
}

@MainActor
public final class SimulatedTrainer: Trainer {
    public let source: RideSource = .simulated
    public private(set) var generation: UInt64 = 0
    public var onEvent: ((UInt64, TrainerEvent) -> Void)?
    public var responseDelay: TimeInterval = 0.25
    public var suppressResponses = false
    public var suppressPower = false
    public var denyNextResponse = false
    public private(set) var sent: [Command] = []

    private let clock: () -> TimeInterval
    private var pending: (command: Command, id: UInt64, due: TimeInterval)?
    private var target: Command = .stop
    private var measured = 42.0
    private var nextSample: TimeInterval = 0
    private var ready = false

    public static let capabilities = TrainerCapabilities(
        power: TrainerRange(minimum: 0, maximum: 1500, increment: 1),
        resistance: TrainerRange(minimum: 0, maximum: 1000, increment: 1),
        model: "Simulated Trainer"
    )

    public init(clock: @escaping () -> TimeInterval) { self.clock = clock }

    public func scan() {
        invalidate()
        ready = true
        nextSample = clock()
        onEvent?(generation, .status(.ready(Self.capabilities)))
        tick(clock())
    }

    public func connect(to id: UUID) { scan() }

    public func send(_ command: Command, id: UInt64) {
        guard ready, pending == nil else {
            onEvent?(generation, .response(id: id, success: false, detail: "Simulator control unavailable"))
            return
        }
        sent.append(command)
        pending = (command, id, clock() + responseDelay)
    }

    public func invalidate() {
        generation &+= 1
        pending = nil
        ready = false
        target = .stop
        onEvent?(generation, .status(.idle))
    }

    public func disconnect() {
        invalidate()
        onEvent?(generation, .lost("Trainer disconnected"))
    }

    public func tick(_ now: TimeInterval) {
        guard ready else { return }
        if let response = pending, response.due <= now, !suppressResponses {
            pending = nil
            let success = !denyNextResponse
            denyNextResponse = false
            if success { target = response.command }
            onEvent?(generation, .response(id: response.id, success: success, detail: success ? "Accepted" : "Control denied"))
        }
        guard ready, now >= nextSample else { return }
        nextSample = now + 0.5
        var watts = 42.0
        if case .power(let value) = target { watts = Double(value) }
        if case .resistance(let value) = target { watts = 100 + Double(value) / 10 }
        measured += (watts - measured) * 0.45
        let cadence = 86 + 3 * sin(now * 0.15)
        let actual = Int((measured + 2 * sin(now * 0.81)).rounded())
        onEvent?(generation, .telemetry(watts: suppressPower ? nil : actual, cadence: cadence))
    }
}
