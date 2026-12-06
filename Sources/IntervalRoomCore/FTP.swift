import Foundation

public enum FTPProtocol: String, CaseIterable, Identifiable, Codable {
    case ramp, gentleRamp, twentyMinute
    public var id: Self { self }
    public var name: String {
        switch self {
        case .ramp: return "Ramp · 80 W start, +20 W/min"
        case .gentleRamp: return "Gentle ramp · 60 W start, +15 W/min"
        case .twentyMinute: return "Self-paced 20-minute test"
        }
    }
    public var durationDescription: String {
        self == .twentyMinute ? "55 minutes with cooldown" : "8-minute warm-up, ramp to exhaustion, 5-minute cooldown"
    }
}

public struct FTPConfiguration: Codable, Equatable {
    public var kind: FTPProtocol
    public var easyWatts: Int
    public var moderateWatts: Int
    public var cooldownWatts: Int
    /// Native FTMS resistance units in tenths, independent of power.
    public var manualResistance: Int
    public let version: Int

    public init(kind: FTPProtocol, easyWatts: Int = 60, moderateWatts: Int = 90,
                cooldownWatts: Int = 60, manualResistance: Int = 100) {
        self.kind = kind
        self.easyWatts = easyWatts
        self.moderateWatts = moderateWatts
        self.cooldownWatts = cooldownWatts
        self.manualResistance = manualResistance
        self.version = 1
    }

    public func plan(ftp: Int?, capabilities: TrainerCapabilities, ceiling: Int?) throws -> WorkoutPlan {
        guard easyWatts > 0, cooldownWatts > 0,
              kind != .twentyMinute || moderateWatts >= easyWatts else { throw WorkoutError.testSettings }
        guard let range = capabilities.power,
              range.resolve(Double(easyWatts), ceiling: ceiling, floor: 0) != nil else { throw WorkoutError.powerRange }
        func power(_ name: String, _ seconds: Int, _ watts: Int, _ phase: WorkoutPlan.Phase) -> WorkoutPlan.Step {
            WorkoutPlan.Step(name: name, seconds: seconds, load: .power(Double(watts)), phase: phase)
        }
        var steps: [WorkoutPlan.Step]
        if kind == .twentyMinute {
            guard let resistance = capabilities.resistance?.resolve(Double(manualResistance)) else {
                throw WorkoutError.manualResistance
            }
            let midpoint = easyWatts + (moderateWatts - easyWatts) / 2
            steps = [
                power("Easy warm-up", 300, easyWatts, .preparation),
                power("Build", 300, midpoint, .preparation),
                power("Moderate", 300, moderateWatts, .preparation),
                .init(name: "Hard preparation", seconds: 300, load: .resistance(resistance), phase: .preparation),
                power("Easy recovery", 600, easyWatts, .preparation),
                .init(name: "Self-paced effort", seconds: 1200, load: .resistance(resistance), phase: .timedEffort)
            ]
        } else {
            let start = kind == .ramp ? 80 : 60
            let increment = kind == .ramp ? 20 : 15
            let upper = min(range.maximum, ceiling ?? range.maximum)
            var previous: Int?
            steps = [power("Warm-up", 480, easyWatts, .preparation)]
            for target in stride(from: start, through: upper, by: increment) {
                guard target >= range.minimum,
                      let legal = range.resolve(Double(target), ceiling: ceiling, floor: 0),
                      previous.map({ legal > $0 }) ?? true else { break }
                steps.append(power("Ramp step \(steps.count)", 60, target, .ramp))
                previous = legal
            }
            guard steps.count >= 4 else { throw WorkoutError.testSettings }
        }
        steps.append(power("Cooldown", 300, cooldownWatts, .cooldown))
        return WorkoutPlan(id: "ftp-\(kind.rawValue)", revision: version, name: kind.name,
                           ftp: ftp, steps: steps, test: self)
    }
}

public struct FTPResult: Codable, Equatable {
    public let configuration: FTPConfiguration
    public let scoredStart: TimeInterval?
    public let scoredEnd: TimeInterval?
    public let power: [Double?]
    public let estimate: Double?
    public let invalidReason: String?

    public var validSeconds: Int { power.compactMap { $0 }.count }
}

public enum FTPScorer {
    public static func evaluate(configuration: FTPConfiguration, start: TimeInterval?, end: TimeInterval?,
                                power: [Double?], completedRampSteps: Int = 0, exhaustion: Bool = false,
                                interruption: String? = nil) -> FTPResult {
        func result(_ estimate: Double? = nil, _ reason: String? = nil) -> FTPResult {
            FTPResult(configuration: configuration, scoredStart: start, scoredEnd: end,
                      power: power, estimate: estimate, invalidReason: reason)
        }
        if let interruption { return result(nil, interruption) }
        guard start != nil, end != nil else { return result(nil, "The scored effort did not start.") }
        if configuration.kind == .twentyMinute {
            guard power.count == 1200 else { return result(nil, "Complete the full 20-minute effort.") }
            var gap = 0
            var count = 0
            var total = 0.0
            for value in power {
                if let value {
                    gap = 0
                    count += 1
                    total += value
                } else {
                    gap += 1
                    if gap == 4 { return result(nil, "Power was missing for four consecutive seconds.") }
                }
            }
            guard count >= 1140 else { return result(nil, "Power coverage was below 1,140 seconds.") }
            return result(0.95 * total / Double(count))
        }
        guard exhaustion else { return result(nil, "End the ramp at confirmed exhaustion to score it.") }
        guard completedRampSteps >= 3, power.count >= 60 else {
            return result(nil, "Complete at least three ramp steps.")
        }
        guard power.suffix(60).allSatisfy({ $0 != nil }) else {
            return result(nil, "Power coverage in the final minute was incomplete.")
        }
        var total = 0.0
        var missing = 0
        var best = -Double.infinity
        for (index, value) in power.enumerated() {
            total += value ?? 0
            if value == nil { missing += 1 }
            if index >= 60 {
                let earlier = power[index - 60]
                total -= earlier ?? 0
                if earlier == nil { missing -= 1 }
            }
            if index >= 59 && missing == 0 { best = max(best, total / 60) }
        }
        return result(0.75 * best)
    }
}

struct PowerAccumulator {
    var sum = 0.0
    var count = 0
    var mean: Double? { count == 0 ? nil : sum / Double(count) }
    mutating func add(_ watts: Double) {
        sum += watts
        count += 1
    }
}

struct EffortCapture {
    let start: TimeInterval
    private var buckets: [Int: PowerAccumulator] = [:]

    init(start: TimeInterval) { self.start = start }

    mutating func add(watts: Int, elapsed: TimeInterval) {
        let index = Int(floor(elapsed - start))
        guard index >= 0 else { return }
        buckets[index, default: PowerAccumulator()].add(Double(watts))
    }

    func power(until end: TimeInterval) -> [Double?] {
        (0..<max(0, Int(floor(end - start + 0.000_000_1)))).map { buckets[$0]?.mean }
    }
}
