import Foundation

public enum RidePhase: Equatable {
    case idle, starting, leadIn, pending, riding, paused, finished
}

public struct SessionSnapshot {
    public let phase: RidePhase
    public let record: RideRecord?
    public let step: Int
    public let remaining: Double
    public let intervalProgress: Double
    public let leadIn: Double
    public let intensity: Int
    public let measuredWatts: Int?
    public let cadence: Double?
    public let requested: Command?
    public let sent: Command?
    public let acknowledged: Command?
    public let profile: [Command?]
    public let profileScale: Double
    public let pendingStep: Int?
    public let trainer: TrainerStatus
    public let devices: [TrainerDevice]
    public let message: String?
    public let loadWarning: Bool
    public let storageError: Bool
    public let durableElapsed: Double
    public let canResume: Bool
    public let canLeave: Bool
    public let canEndEffort: Bool
    public let lapAverage: Double?
    public let samples: [RideSample]
    public let testResult: FTPResult?
}

@MainActor
public final class SessionEngine {
    private enum Purpose: Equatable { case easy(leadIn: TimeInterval), step(Int), intensity, unload }
    private struct Procedure {
        let id: UInt64
        let command: Command
        let purpose: Purpose
        let deadline: TimeInterval
    }

    private struct SampleBucket {
        let index: Int
        let active: Double?
        let step: Int?
        var requested: Int?
        var acknowledged: Int?
        var watts = PowerAccumulator()
        var cadence = PowerAccumulator()

        var row: RideSample {
            RideSample(elapsedSecond: index, activeSecond: active, stepIndex: step, requestedWatts: requested,
                       acknowledgedWatts: acknowledged, measuredWatts: watts.mean, cadence: cadence.mean)
        }
    }

    public var onAuditEvent: ((String, Double, Command?, UInt64?) -> Void)?
    public var onChange: ((SessionSnapshot) -> Void)?
    public private(set) var trainer: any Trainer
    private let store: RideStore
    private let clock: () -> TimeInterval
    private let wallClock: () -> Date

    private var status: TrainerStatus = .idle
    private var devices: [TrainerDevice] = []
    private var phase: RidePhase = .idle
    private var record: RideRecord?
    private var started: TimeInterval = 0
    private var updated: TimeInterval
    private var step = 0
    private var stepStart: Double = 0
    private var leadEnds: TimeInterval?
    private var intensity = 100
    private var ceiling: Int?
    private var easyWatts = 60
    private var profile: [Command?] = []
    private var profileScale: Double = 0
    private var lastPower: TimeInterval?
    private var measured: Int?
    private var cadence: Double?
    private var requested: Command?
    private var acknowledged: Command?
    private var procedure: Procedure?
    private var serial: UInt64 = 0
    private var needsUnload = false
    private var loadWarning = false
    private var message: String?
    private var storageError = false
    private var durableElapsed: Double = 0
    private var nextCheckpoint: Double = 5
    private var bucket: SampleBucket?
    private var samples: [RideSample] = []
    private var savedSampleCount = 0
    private var events: [RideEvent] = []
    private var savedEventCount = 0
    private var effort: EffortCapture?
    private var rampSteps = 0
    private var testResult: FTPResult?
    private var cooldownRedirect = false
    private var isAdvancing = false
    private var completedAdvanceAt: TimeInterval?
    private let epsilon = 0.000_000_1

    public init(trainer: any Trainer, store: RideStore, clock: @escaping () -> TimeInterval,
                wallClock: @escaping () -> Date = Date.init) {
        self.trainer = trainer
        self.store = store
        self.clock = clock
        self.wallClock = wallClock
        updated = clock()
        attach()
    }

    public var snapshot: SessionSnapshot {
        let length = record.map { Double($0.plan.steps[step].seconds) } ?? 0
        let progress = max(0, min(length, (record?.active ?? 0) - stepStart))
        let live = lastPower.map { clock() - $0 < 5 } ?? false
        let pendingStep: Int?
        if case .step(let index) = procedure?.purpose { pendingStep = index } else { pendingStep = nil }
        let scored = effort?.power(until: record?.elapsed ?? 0).compactMap { $0 } ?? []
        return SessionSnapshot(
            phase: phase, record: record, step: step, remaining: length - progress,
            intervalProgress: length > 0 ? progress / length : 0,
            leadIn: max(0, (leadEnds ?? updated) - updated), intensity: intensity, measuredWatts: live ? measured : nil,
            cadence: live ? cadence : nil, requested: requested, sent: procedure?.command, acknowledged: acknowledged,
            profile: profile, profileScale: profileScale, pendingStep: pendingStep, trainer: status, devices: devices, message: message,
            loadWarning: loadWarning, storageError: storageError, durableElapsed: durableElapsed,
            canResume: phase == .paused && procedure == nil && status.capabilities != nil && live && !storageError,
            canLeave: (phase == .idle || phase == .finished) && procedure == nil && !needsUnload && !storageError,
            canEndEffort: effort != nil && record?.plan.test?.kind != .twentyMinute &&
                (phase == .riding || phase == .pending),
            lapAverage: scored.isEmpty ? nil : scored.reduce(0, +) / Double(scored.count),
            samples: samples, testResult: testResult
        )
    }

    public func use(_ replacement: any Trainer) {
        guard snapshot.canLeave else { return }
        trainer.onEvent = nil
        trainer.invalidate()
        trainer = replacement
        status = .idle
        devices = []
        clearTelemetry()
        attach()
        trainer.scan()
        publish()
    }

    public func scan() {
        guard snapshot.canLeave || (phase == .paused && procedure == nil && !needsUnload) else { return }
        clearTelemetry()
        devices = []
        trainer.scan()
        publish()
    }

    public func connect(to id: UUID) {
        guard phase == .idle || phase == .paused || snapshot.canLeave else { return }
        trainer.connect(to: id)
        publish()
    }

    public func start(_ plan: WorkoutPlan, ceiling: Int? = nil) throws {
        guard snapshot.canLeave, let capabilities = status.capabilities,
              let lastPower, clock() - lastPower < 5 else {
            throw StoreError("Trainer control and fresh power are required. Pedal to start.")
        }
        let profile = plan.steps.indices.map { plan.target(at: $0, capabilities: capabilities, intensity: 100, ceiling: ceiling) }
        guard !profile.isEmpty, profile.allSatisfy({ $0 != nil }) else { throw WorkoutError.powerRange }

        let ride = RideRecord(id: UUID(), startedAt: wallClock(), source: trainer.source, plan: plan,
                              trainerModel: capabilities.model, trainerFirmware: capabilities.firmware,
                              state: .recording, elapsed: 0, active: 0)
        try store.checkpoint(ride, samples: [], events: [], test: nil)
        record = ride
        started = clock()
        updated = started
        completedAdvanceAt = nil
        step = 0
        stepStart = 0
        intensity = 100
        self.ceiling = ceiling
        easyWatts = plan.test?.easyWatts ?? 60
        self.profile = profile
        profileScale = 0
        expandProfileScale()
        requested = nil
        acknowledged = nil
        message = nil
        loadWarning = false
        storageError = false
        durableElapsed = 0
        nextCheckpoint = 5
        samples = []
        events = []
        savedSampleCount = 0
        savedEventCount = 0
        effort = nil
        rampSteps = 0
        testResult = nil
        cooldownRedirect = false
        phase = .starting
        bucket = makeBucket(index: 0)
        event("start", plan.name)
        prepareEasy(leadIn: 5)
        publish()
    }

    public func update() {
        let now = clock()
        advance(to: now)
        trainer.tick(now)
        publish()
    }

    public func pause() {
        advance(to: clock())
        guard record?.state == .recording, phase != .paused else { return }
        interrupt("Paused", clearPower: false)
        publish()
    }

    public func resume() {
        advance(to: clock())
        guard snapshot.canResume else { return }
        refreshProfile()
        guard profile.dropFirst(step).allSatisfy({ $0 != nil }) else {
            message = WorkoutError.powerRange.localizedDescription
            publish()
            return
        }
        message = nil
        phase = .starting
        event("resume", "Rider requested resume")
        prepareEasy(leadIn: 2)
        publish()
    }

    public func end() {
        advance(to: clock())
        guard record?.state == .recording else { return }
        finishEffort(reason: "The test ended before its scored effort was complete.")
        finish(.shortened)
        publish()
    }

    public func sleep() {
        if record?.state == .recording {
            interrupt("Mac went to sleep", clearPower: true)
            trainer.invalidate()
            lostConnection("Mac went to sleep")
        } else {
            clearTelemetry()
        }
        updated = clock()
        publish()
    }

    public func adjustIntensity(by amount: Int) {
        advance(to: clock())
        guard record?.state == .recording, record?.plan.test == nil, phase == .riding || phase == .pending else { return }
        let next = min(200, max(5, intensity + (amount.signum() * 5)))
        guard next != intensity else { return }
        intensity = next
        refreshProfile()
        let targetIndex: Int
        if case .step(let index) = procedure?.purpose { targetIndex = index } else { targetIndex = step }
        requested = profile[targetIndex]
        event("intensity", "\(intensity)%")
        if phase == .riding, procedure == nil { updateIntensity() }
        publish()
    }

    public func endRampEffort() {
        advance(to: clock())
        guard snapshot.canEndEffort, let ride = record,
              let cooldown = ride.plan.steps.last, cooldown.phase == .cooldown else { return }
        finishEffort(exhaustion: true)
        var steps = Array(ride.plan.steps.prefix(step + 1))
        steps[step] = WorkoutPlan.Step(name: steps[step].name,
                                       seconds: max(1, Int(ceil(ride.active - stepStart - epsilon))),
                                       load: steps[step].load, phase: steps[step].phase)
        steps.append(cooldown)
        record?.plan.steps = steps
        profile = Array(profile.prefix(step + 1)) + [legalTarget(for: steps.count - 1)]
        phase = .pending
        if procedure == nil {
            targetStep(steps.count - 1)
        } else {
            cooldownRedirect = true
            requested = profile.last ?? nil
        }
        persist()
        publish()
    }

    public func retrySave() {
        guard record != nil, storageError else { return }
        persist()
        publish()
    }

    public func resetFinished() {
        guard phase == .finished, snapshot.canLeave else { return }
        phase = .idle
        record = nil
        samples = []
        profile = []
        requested = nil
        testResult = nil
        publish()
    }

    private func attach() {
        trainer.onEvent = { [weak self] generation, event in
            guard let self, generation == self.trainer.generation else { return }
            self.receive(event)
        }
    }

    private func receive(_ event: TrainerEvent) {
        advance(to: clock())
        switch event {
        case .devices(let list):
            devices = list
        case .status(let value):
            status = value
            if case .unavailable(let reason) = value { lostConnection(reason) }
        case .telemetry(let watts, let cadence):
            if let watts {
                measured = watts
                lastPower = clock()
                if record?.state == .recording {
                    bucket?.watts.add(Double(watts))
                    if let elapsed = record?.elapsed { effort?.add(watts: watts, elapsed: elapsed) }
                }
            }
            self.cadence = cadence
            if let cadence, record?.state == .recording { bucket?.cadence.add(cadence) }
        case .response(let id, let success, let detail):
            handleResponse(id: id, success: success, detail: detail)
        case .lost(let reason):
            lostConnection(reason)
        }
        publish()
    }

    private func advance(to now: TimeInterval) {
        guard !isAdvancing, now >= updated else { return }
        if record?.state != .recording {
            if let procedure, now >= procedure.deadline { commandTimedOut(procedure) }
            return
        }
        if completedAdvanceAt == now { return }
        isAdvancing = true
        defer {
            isAdvancing = false
            completedAdvanceAt = now
        }
        while record?.state == .recording {
            guard let ride = record else { return }
            let nextBucket = started + Double((bucket?.index ?? Int(ride.elapsed)) + 1)
            let boundary = phase == .riding
                ? updated + max(0, stepStart + Double(ride.plan.steps[step].seconds) - ride.active)
                : .infinity
            let freshness = phase != .paused ? (lastPower.map { $0 + 5 } ?? .infinity) : .infinity
            let next = min(now, nextBucket, boundary, freshness, leadEnds ?? .infinity, procedure?.deadline ?? .infinity)
            let delta = max(0, next - updated)
            updated = max(updated, next)
            if phase == .riding { record?.active += delta }
            record?.elapsed = max(0, updated - started)

            if let pending = procedure, pending.deadline <= updated + epsilon {
                commandTimedOut(pending)
            }
            if let lastPower, freshness <= updated + epsilon, lastPower + 5 <= updated + epsilon {
                interrupt("Power signal lost", clearPower: true)
            }
            if let leadEnds, leadEnds <= updated + epsilon, phase == .leadIn {
                self.leadEnds = nil
                targetStep(indexAtResume())
            }
            if phase == .riding, boundary <= updated + epsilon {
                finishStep()
            }
            if record?.state == .recording, nextBucket <= updated + epsilon {
                sealBucket()
                bucket = makeBucket(index: Int((updated - started).rounded()))
                if updated - started + epsilon >= nextCheckpoint, nextBucket + 1 > now, !storageError { persist() }
            }
            if updated >= now - epsilon { break }
        }
    }

    private func prepareEasy(leadIn: TimeInterval) {
        guard let range = status.capabilities?.power,
              let watts = range.resolve(Double(easyWatts), ceiling: ceiling, floor: 0) else {
            interrupt(WorkoutError.powerRange.localizedDescription, clearPower: false)
            return
        }
        requested = .power(watts)
        send(.power(watts), purpose: .easy(leadIn: leadIn))
    }

    private func indexAtResume() -> Int {
        guard let ride = record, step + 1 < ride.plan.steps.count,
              ride.active >= stepStart + Double(ride.plan.steps[step].seconds) - epsilon else { return step }
        return step + 1
    }

    private func targetStep(_ index: Int) {
        guard let target = legalTarget(for: index) else {
            interrupt("The next target is outside the usable trainer range.", clearPower: false)
            return
        }
        profile[index] = target
        requested = target
        if target == acknowledged {
            activateStep(index)
        } else if procedure == nil {
            phase = .pending
            send(target, purpose: .step(index))
        } else {
            phase = .pending
        }
    }

    private func activateStep(_ index: Int) {
        guard let ride = record, ride.state == .recording else { return }
        if index != step { stepStart = ride.active }
        step = index
        phase = .riding
        event("interval", "\(index + 1) · \(ride.plan.steps[index].name)")
        let role = ride.plan.steps[index].phase
        if (role == .ramp || role == .timedEffort), effort == nil, testResult == nil {
            effort = EffortCapture(start: ride.elapsed)
        }
        updateEmptyBucket()
    }

    private func finishStep() {
        guard let ride = record else { return }
        let current = ride.plan.steps[step]
        if current.phase == .ramp { rampSteps += 1 }
        if current.phase == .timedEffort { finishEffort() }
        if step + 1 == ride.plan.steps.count {
            finish(.completed)
            return
        }
        if current.phase == .ramp, ride.plan.steps[step + 1].phase == .cooldown {
            finishEffort(reason: "The next ramp target exceeded the trainer limit or watt ceiling.")
        }
        targetStep(step + 1)
    }

    private func legalTarget(for index: Int) -> Command? {
        guard let capabilities = status.capabilities, let plan = record?.plan else { return nil }
        return plan.target(at: index, capabilities: capabilities, intensity: intensity, ceiling: ceiling)
    }

    private func refreshProfile() {
        guard let plan = record?.plan else { return }
        for index in step..<plan.steps.count { profile[index] = legalTarget(for: index) }
        expandProfileScale()
    }

    private func expandProfileScale() {
        let peak = profile.compactMap { $0?.watts }.max() ?? 0
        profileScale = max(profileScale, ceil((Double(peak) + 10) / 50) * 50)
    }

    private func updateIntensity() {
        guard let target = legalTarget(for: step), target != acknowledged else { return }
        requested = target
        send(target, purpose: .intensity)
    }

    private func send(_ command: Command, purpose: Purpose) {
        guard procedure == nil else { return }
        serial &+= 1
        let id = serial
        procedure = Procedure(id: id, command: command, purpose: purpose, deadline: clock() + 3)
        event("send", command.description, command: command, procedureID: id)
        trainer.send(command, id: id)
    }

    private func handleResponse(id: UInt64, success: Bool, detail: String) {
        guard let completed = procedure, completed.id == id else { return }
        procedure = nil
        event(success ? "acknowledged" : "rejected", "\(completed.command.description) · \(detail)", command: completed.command, procedureID: id)

        if completed.purpose == .unload {
            acknowledged = nil
            loadWarning = !success
            if record?.state != .recording || !storageError { persist() }
            return
        }
        if phase == .paused || phase == .finished {
            unloadIfPossible()
            return
        }
        guard success else {
            interrupt("Trainer rejected \(completed.command.description): \(detail)", clearPower: true)
            return
        }
        acknowledged = completed.command
        if cooldownRedirect {
            cooldownRedirect = false
            if let index = record?.plan.steps.indices.last { targetStep(index) }
            return
        }
        switch completed.purpose {
        case .easy(let leadIn):
            loadWarning = false
            phase = .leadIn
            leadEnds = updated + leadIn
        case .step(let index):
            if let target = legalTarget(for: index), target != acknowledged {
                targetStep(index)
            } else {
                activateStep(index)
            }
        case .intensity:
            if phase == .pending {
                targetStep(indexAtResume())
            } else {
                updateIntensity()
            }
        case .unload:
            break
        }
    }

    private func commandTimedOut(_ timedOut: Procedure) {
        procedure = nil
        needsUnload = false
        event("timeout", timedOut.command.description, command: timedOut.command, procedureID: timedOut.id)
        if record?.state == .recording {
            interrupt("Trainer command timed out. Reconnect before resuming.", clearPower: true, unload: false)
        }
        acknowledged = nil
        loadWarning = true
        status = .idle
        trainer.invalidate()
        if record?.state != .recording { persist() }
    }

    private func interrupt(_ reason: String, clearPower: Bool, unload: Bool = true) {
        guard record?.state == .recording else { return }
        if effort != nil || requested.map({ if case .resistance = $0 { return true }; return false }) == true {
            finishEffort(reason: reason)
        }
        phase = .paused
        leadEnds = nil
        cooldownRedirect = false
        requested = nil
        message = reason
        if clearPower { clearTelemetry() }
        event("paused", reason)
        needsUnload = unload
        if !storageError { persist() }
        unloadIfPossible()
    }

    private func lostConnection(_ reason: String) {
        clearTelemetry()
        let mayBeLoaded = acknowledged != nil || procedure != nil || needsUnload
        procedure = nil
        needsUnload = false
        if record?.state == .recording { interrupt(reason, clearPower: true, unload: false) }
        acknowledged = nil
        loadWarning = loadWarning || mayBeLoaded
    }

    private func clearTelemetry() {
        lastPower = nil
        measured = nil
        cadence = nil
    }

    private func unloadIfPossible() {
        guard needsUnload, procedure == nil else { return }
        needsUnload = false
        if status.capabilities != nil {
            send(.stop, purpose: .unload)
        } else {
            loadWarning = true
        }
    }

    private func finishEffort(exhaustion: Bool = false, reason: String? = nil) {
        guard testResult == nil, let ride = record, let config = ride.plan.test else { return }
        let start = effort?.start
        let end = start == nil ? nil : ride.elapsed
        testResult = FTPScorer.evaluate(configuration: config, start: start, end: end,
                                        power: effort?.power(until: ride.elapsed) ?? [],
                                        completedRampSteps: rampSteps, exhaustion: exhaustion, interruption: reason)
        event("test", testResult?.invalidReason ?? "Scored")
        effort = nil
    }

    private func finish(_ state: RideState) {
        guard let ride = record, ride.state == .recording else { return }
        if ride.elapsed > Double(bucket?.index ?? 0) + epsilon { sealBucket() }
        bucket = nil
        record?.state = state
        phase = .finished
        leadEnds = nil
        cooldownRedirect = false
        requested = nil
        event("end", state.rawValue)
        needsUnload = true
        persist()
        unloadIfPossible()
    }

    private func makeBucket(index: Int) -> SampleBucket {
        SampleBucket(index: index, active: phase == .riding ? record?.active : nil,
                     step: phase == .riding ? step : nil, requested: requested?.watts, acknowledged: acknowledged?.watts)
    }

    private func updateEmptyBucket() {
        guard let bucket, bucket.watts.count == 0, bucket.cadence.count == 0,
              abs((record?.elapsed ?? 0) - Double(bucket.index)) < epsilon else { return }
        self.bucket = makeBucket(index: bucket.index)
    }

    private func sealBucket() {
        if let bucket { samples.append(bucket.row) }
        bucket = nil
    }

    private func event(_ kind: String, _ detail: String, command: Command? = nil, procedureID: UInt64? = nil) {
        guard let record else { return }
        onAuditEvent?(kind, record.elapsed, command, procedureID)
        events.append(RideEvent(sequence: events.count, elapsed: record.elapsed, kind: kind, detail: detail))
        if bucket?.watts.count == 0 {
            bucket?.requested = requested?.watts
            bucket?.acknowledged = acknowledged?.watts
        }
    }

    private func persist() {
        guard let record else { return }
        do {
            try store.checkpoint(record, samples: Array(samples.dropFirst(savedSampleCount)),
                                 events: Array(events.dropFirst(savedEventCount)), test: testResult)
            savedSampleCount = samples.count
            savedEventCount = events.count
            durableElapsed = record.elapsed
            nextCheckpoint = (floor(record.elapsed / 5) + 1) * 5
            if storageError {
                storageError = false
                message = phase == .paused ? "Recording recovered. Resume when ready." : nil
            }
        } catch {
            if !storageError {
                storageError = true
                let reason = "Recording unavailable. Saved through \(Int(durableElapsed)) seconds."
                if record.state == .recording { interrupt(reason, clearPower: false) } else { message = reason }
            }
        }
    }

    private func publish() { onChange?(snapshot) }
}
