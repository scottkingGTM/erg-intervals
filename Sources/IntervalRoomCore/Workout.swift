import Foundation

public enum WorkoutError: LocalizedError {
    case catalog, missingFTP, powerRange, testSettings, manualResistance

    public var errorDescription: String? {
        switch self {
        case .catalog: return "The bundled workout catalog is invalid."
        case .missingFTP: return "Set your cycling FTP before starting this workout."
        case .powerRange: return "The trainer and watt ceiling have no usable power range."
        case .testSettings: return "Check your easy, moderate, and recovery targets."
        case .manualResistance: return "The trainer has not confirmed a usable manual-resistance mode."
        }
    }
}

public enum TargetUnit: String, Codable { case watts, percent_ftp }

public struct Preset: Codable, Identifiable {
    public struct Step: Codable {
        public let seconds: Int
        public let target: Int
    }

    public let id: String
    public let revision: Int
    public let unit: TargetUnit
    public let durationSeconds: Int
    public let steps: [Step]

    public static let checkoutID = "trainer-checkout"

    public var name: String {
        switch id {
        case Self.checkoutID: return "3-Minute Trainer Check"
        case "easy-spin": return "Easy Spin"
        case "aerobic-base": return "Aerobic Base"
        case "aerobic-base-long": return "Aerobic Base Long"
        case "tempo-3x8": return "Tempo 3 × 8"
        case "threshold-3x8": return "Threshold 3 × 8"
        case "over-unders-3x9": return "Over-Unders 3 × 9"
        case "aerobic-power-4x4": return "Aerobic Power 4 × 4"
        case "easy-fixed-watts": return "Easy Fixed Watts"
        default: return id.replacingOccurrences(of: "-", with: " ").capitalized
        }
    }

    private struct Catalog: Decodable {
        let schemaVersion: Int
        let workouts: [Preset]
    }

    public static func bundled() throws -> [Preset] {
        guard let url = Bundle.module.url(forResource: "catalog", withExtension: "json") else {
            throw WorkoutError.catalog
        }
        return try decodeCatalog(Data(contentsOf: url))
    }

    public static func decodeCatalog(_ data: Data) throws -> [Preset] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let catalog = try decoder.decode(Catalog.self, from: data)
        var ids = Set<String>()
        guard catalog.schemaVersion == 1, !catalog.workouts.isEmpty else { throw WorkoutError.catalog }
        for workout in catalog.workouts {
            guard workout.id.range(of: #"^[a-z0-9]+(?:-[a-z0-9]+)*$"#, options: .regularExpression) != nil,
                  ids.insert(workout.id).inserted, workout.revision > 0,
                  !workout.steps.isEmpty, workout.durationSeconds > 0 else { throw WorkoutError.catalog }
            var remaining = workout.durationSeconds
            for step in workout.steps {
                guard step.seconds > 0, step.seconds <= remaining, step.target > 0 else {
                    throw WorkoutError.catalog
                }
                remaining -= step.seconds
            }
            guard remaining == 0 else { throw WorkoutError.catalog }
        }
        return catalog.workouts
    }

    public func plan(ftp: Int?) throws -> WorkoutPlan {
        if unit == .percent_ftp, (ftp ?? 0) <= 0 { throw WorkoutError.missingFTP }
        let resolved = steps.enumerated().map { index, step in
            let watts = unit == .watts ? Double(step.target) : Double(ftp ?? 0) * Double(step.target) / 100
            let name: String
            if index == 0 {
                name = "Warm-up"
            } else if index == steps.count - 1 {
                name = "Cooldown"
            } else if unit == .percent_ftp && step.target <= 55 && steps.count > 3 {
                name = "Recovery"
            } else if id == "tempo-3x8" {
                name = "Tempo effort"
            } else if unit == .percent_ftp && step.target >= 100 {
                name = "Hard effort"
            } else {
                name = "Steady effort"
            }
            return WorkoutPlan.Step(name: name, seconds: step.seconds, load: .power(watts))
        }
        return WorkoutPlan(id: id, revision: revision, name: name, ftp: ftp, steps: resolved, test: nil)
    }
}

public struct TrainerRange: Codable, Equatable {
    /// Integer units on the wire: watts for power and tenths for resistance.
    public let minimum: Int
    public let maximum: Int
    public let increment: Int

    public init?(minimum: Int, maximum: Int, increment: Int) {
        guard (Int(Int16.min)...Int(Int16.max)).contains(minimum),
              (Int(Int16.min)...Int(Int16.max)).contains(maximum),
              maximum >= minimum, (1...Int(UInt16.max)).contains(increment) else { return nil }
        self.minimum = minimum
        self.maximum = maximum
        self.increment = increment
    }

    public func resolve(_ desired: Double, ceiling: Int? = nil, floor: Int? = nil) -> Int? {
        guard desired.isFinite else { return nil }
        let upper = min(maximum, ceiling ?? maximum)
        let lower = max(minimum, floor ?? minimum)
        guard lower <= upper else { return nil }
        let first = (lower - minimum + increment - 1) / increment
        let last = (upper - minimum) / increment
        guard first <= last else { return nil }
        let position = (desired - Double(minimum)) / Double(increment)
        let bounded = min(Double(last), max(Double(first), position))
        let rounded = (bounded - 0.5).rounded(.up)
        return minimum + Int(rounded) * increment
    }
}

public struct WorkoutPlan: Codable, Equatable {
    public enum Load: Codable, Equatable {
        case power(Double)
        case resistance(Int)
    }

    public enum Phase: String, Codable { case workout, preparation, ramp, timedEffort, cooldown }

    public struct Step: Codable, Equatable {
        public let name: String
        public let seconds: Int
        public let load: Load
        public var phase: Phase = .workout
    }

    public let id: String
    public let revision: Int
    public let name: String
    public let ftp: Int?
    public var steps: [Step]
    public let test: FTPConfiguration?
    public var duration: Int { steps.reduce(0) { $0 + $1.seconds } }

    public func target(at index: Int, capabilities: TrainerCapabilities, intensity: Int, ceiling: Int?) -> Command? {
        switch steps[index].load {
        case .power(let watts):
            let percent = test == nil ? intensity : 100
            return capabilities.power?.resolve(watts * Double(percent) / 100, ceiling: ceiling, floor: 0).map(Command.power)
        case .resistance(let value):
            return capabilities.resistance?.resolve(Double(value)).map(Command.resistance)
        }
    }
}
