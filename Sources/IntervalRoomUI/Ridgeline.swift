import AppKit
import IntervalRoomCore
import SwiftUI

enum RideColors {
    static let pine = Color(red: 24 / 255, green: 51 / 255, blue: 52 / 255)
    static let ivory = Color(red: 246 / 255, green: 239 / 255, blue: 218 / 255)
    static let sage = Color(red: 190 / 255, green: 203 / 255, blue: 187 / 255)
    static let amber = Color(red: 243 / 255, green: 205 / 255, blue: 137 / 255)
    static let planned = Color(red: 117 / 255, green: 150 / 255, blue: 122 / 255)
}

enum RidgelineArtwork {
    static let landscape = Bundle.module.url(forResource: "Ridgeline", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }
}

private final class RideViewDirection: ObservableObject {
    @Published var reversed = false
}

/// Reserve the instruments' measured height, then give the scenery the rest of the window.
private struct RideColumn: Layout {
    let viewport: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 900
        let natural = subviews.map { $0.sizeThatFits(.init(width: width, height: nil)).height }
        return CGSize(width: width, height: max(viewport, natural.reduce(0, +)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let panel = subviews[1].sizeThatFits(.init(width: bounds.width, height: nil)).height
        let scene = bounds.height - panel
        subviews[0].place(at: bounds.origin, anchor: .topLeading, proposal: .init(width: bounds.width, height: scene))
        subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + scene), anchor: .topLeading,
                          proposal: .init(width: bounds.width, height: panel))
    }
}

struct RideDashboard: View {
    let session: SessionSnapshot
    let instrumentsOnly: Bool
    let largeType: Bool
    var landscapeMotion = false
    var scenicStill: NSImage? = ScenicRoad.poster
    var reduceMotion = false
    var viewportHeight: CGFloat = 0
    var openSavedRide: (() -> Void)?
    @StateObject private var direction = RideViewDirection()
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var usesLargeLayout: Bool { largeType || dynamicTypeSize.isAccessibilitySize }
    private var typeScale: Double { usesLargeLayout ? 2 : 1 }
    private var showsRoad: Bool { !instrumentsOnly && !usesLargeLayout }

    var body: some View {
        if let ride = session.record {
            RideColumn(viewport: showsRoad ? viewportHeight : 0) {
                overlook(ride)
                VStack(alignment: .leading, spacing: 12) {
                    if ride.plan.id == Preset.checkoutID, session.phase == .riding {
                        Text(checkoutCue(active: ride.active))
                            .font(.headline).foregroundStyle(RideColors.amber)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if session.loadWarning {
                        Label("Trainer load unknown — stop pedaling", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(RideColors.amber)
                    }
                    if session.phase != .finished {
                        if usesLargeLayout {
                            VStack(alignment: .leading, spacing: 14) { instruments(ride) }
                        } else {
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .top, spacing: 28) { instruments(ride) }
                                VStack(alignment: .leading, spacing: 14) { instruments(ride) }
                            }
                        }
                    }
                    HStack {
                        Text("Workout profile").font(.headline)
                        Spacer()
                        Text("Planned").foregroundStyle(RideColors.planned)
                        Text("Measured").foregroundStyle(RideColors.ivory)
                    }
                    PowerProfile(durations: ride.plan.steps.map(\.seconds), targets: targets,
                                 samples: session.samples, cursor: reduceMotion ? floor(ride.active) : ride.active,
                                 activeStep: session.step,
                                 minimumScale: session.profileScale)
                        .frame(height: showsRoad ? 64 : 104)
                    HStack {
                        Text("0:00")
                        Spacer()
                        Text("\(rideTime(ride.active)) active").foregroundStyle(RideColors.amber)
                        Spacer()
                        Text(rideTime(Double(ride.plan.duration)))
                    }
                    .foregroundStyle(RideColors.sage)
                    .monospacedDigit()
                }
                .padding(.horizontal, 36)
                .padding(.vertical, 16)
            }
            .background(RideColors.pine)
            .foregroundStyle(RideColors.ivory)
            .onChange(of: transitionDescription) { _, text in
                if !text.isEmpty {
                    AccessibilityNotification.Announcement(text).post()
                }
            }
            .id(ride.id)
            .transaction { if reduceMotion { $0.animation = nil } }
        }
    }

    private func checkoutCue(active: Double) -> String {
        switch active {
        case ..<30: return "Pedal steadily. Compare live watts with the acknowledged target."
        case ..<60: return "Try Look back, then Face forward. Switch to Instruments Only and back."
        case ..<85: return "Hold the same gear and cadence. Feel for the rise to 80 W."
        case ..<100: return "Tap +5% once. Watch the acknowledged target change."
        case ..<120: return "Return difficulty to 100% and keep pedaling."
        case ..<145: return "Feel for the return to 60 W. Check the measured power."
        case ..<165: return "Pause once. Check that the clock stops and the trainer eases, then Resume."
        default: return "Ride to the finish. Open the saved ride to check its trace."
        }
    }

    private var transitionDescription: String {
        guard let ride = session.record else { return "" }
        if session.phase == .riding { return "\(ride.plan.steps[session.step].name), interval \(session.step + 1)" }
        return phaseText
    }

    private var phaseText: String {
        switch session.phase {
        case .idle, .riding: return ""
        case .starting: return "Setting easy load"
        case .leadIn: return "Get ready"
        case .pending: return "Target pending"
        case .paused: return session.message ?? "Paused"
        case .finished:
            if let message = session.message { return message }
            let saved = session.canLeave ? "Ride saved" : "Unloading trainer"
            return session.record?.state == .completed ? "Ride complete · \(saved)" : saved
        }
    }

    private var targets: [Double] { session.profile.map { Double($0?.watts ?? 0) } }

    private func overlook(_ ride: RideRecord) -> some View {
        let label = ride.plan.steps[session.step].name
        return ZStack(alignment: .topLeading) {
            if showsRoad { roadBackground }
            if session.phase == .finished {
                finishCard(ride)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity.combined(with: .scale(scale: 0.93)).combined(with: .offset(y: 18)))
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text(ride.plan.name)
                        .font(.system(size: 40 * typeScale, design: .serif))
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 10) {
                        Text("\(label) / \(session.step + 1) of \(ride.plan.steps.count)")
                        if ride.source == .simulated { Text("· Simulated") }
                    }
                    .font(.system(size: 20 * typeScale))
                    Text(rideTime(ceil(session.phase == .leadIn ? session.leadIn : session.remaining)))
                        .font(.system(size: 88 * typeScale, weight: .semibold))
                        .monospacedDigit()
                        .accessibilityLabel("Time remaining")
                        .accessibilityValue(rideTime(ceil(session.phase == .leadIn ? session.leadIn : session.remaining)))
                    Text(phaseText.isEmpty ? "LEFT IN INTERVAL" : phaseText)
                        .font(.system(size: 15 * typeScale, weight: .semibold))
                        .foregroundStyle(phaseText.isEmpty ? RideColors.ivory : RideColors.amber)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 36)
                .padding(.top, 22)
                .frame(maxWidth: showsRoad ? 520 : .infinity, alignment: .leading)
                .shadow(color: .black.opacity(showsRoad ? 0.48 : 0), radius: 7)

                if showsRoad && landscapeMotion && !reduceMotion {
                    Button(direction.reversed ? "Face forward" : "Look back") { direction.reversed.toggle() }
                        .keyboardShortcut("r", modifiers: [.option])
                        .padding(16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
                if showsRoad {
                    let seconds = Double(ride.plan.steps[session.step].seconds)
                    let progress = reduceMotion ? floor(session.intervalProgress * seconds) / seconds : session.intervalProgress
                    IntervalTrail(progress: progress, destination: nextDestination(ride))
                        .padding(.trailing, 26)
                        .padding(.bottom, 19)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
        }
        .animation(reduceMotion ? nil : .spring(duration: 0.55, bounce: 0.12), value: session.phase == .finished)
        .frame(minHeight: showsRoad ? 400 : usesLargeLayout ? 315 : 225)
    }

    private func finishCard(_ ride: RideRecord) -> some View {
        let power = session.samples.filter { $0.activeSecond != nil }.compactMap(\.measuredWatts)
        let average = power.isEmpty ? nil : power.reduce(0, +) / Double(power.count)
        return VStack(spacing: 12) {
            Image(systemName: "flag.checkered.2.crossed")
                .font(.system(size: 34)).foregroundStyle(RideColors.amber)
                .accessibilityHidden(true)
            Text(ride.state == .completed ? "Ride complete" : "Ride ended")
                .font(.system(size: 38, weight: .medium, design: .serif))
            Text(ride.plan.name + (ride.source == .simulated ? " · Simulated" : ""))
                .foregroundStyle(RideColors.sage)
            MenuLine()
            HStack(spacing: 18) {
                MenuStat(title: "Active time", value: rideTime(ride.active))
                MenuStat(title: "Average power", value: wattsText(average))
                MenuStat(title: "Peak power", value: wattsText(power.max()))
            }
            if session.loadWarning {
                Label("Trainer load unknown — stop pedaling", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(RideColors.amber)
            }
            if session.storageError { Text("Save interrupted · Retry Save below") }
            else if !session.canLeave { Text("Finishing trainer unload…") }
            else if let openSavedRide {
                Button("Open Saved Ride", action: openSavedRide).buttonStyle(MenuButtonStyle(primary: true))
            }
        }
        .padding(24)
        .frame(maxWidth: usesLargeLayout ? 580 : 420)
        .background(MenuColors.rail.opacity(0.96), in: RoundedRectangle(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(RideColors.amber.opacity(0.7)) }
        .padding(12)
    }

    private var roadBackground: some View {
        ZStack {
            GeometryReader { geometry in
                if let image = scenicStill ?? RidgelineArtwork.landscape {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height)
                        .clipped()
                }
            }
            if landscapeMotion, !reduceMotion {
                let speed = session.phase == .riding
                    ? AlpineTravel.estimate(watts: session.measuredWatts, cadence: session.cadence)
                    : nil
                AlpineDrive(speed: speed, lookingBack: direction.reversed)
            }
            LinearGradient(stops: [
                .init(color: .black.opacity(0.78), location: 0),
                .init(color: .black.opacity(0.38), location: 0.31),
                .init(color: .clear, location: 0.65)
            ], startPoint: .leading, endPoint: .trailing)
            LinearGradient(stops: [
                .init(color: .clear, location: 0.70),
                .init(color: RideColors.pine.opacity(0.55), location: 1)
            ], startPoint: .top, endPoint: .bottom)
        }
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func instruments(_ ride: RideRecord) -> some View {
        metric("Measured power", wattsText(session.measuredWatts.map { Double($0) }),
               detail: session.cadence.map { "\(Int($0.rounded())) rpm" })
        if ride.plan.steps[session.step].phase == .timedEffort {
            metric("Lap average", wattsText(session.lapAverage), detail: session.acknowledged?.description, color: RideColors.amber)
        } else {
            let heading = session.acknowledged?.watts != nil ? "ERG · Acknowledged target" : "Acknowledged target"
            metric(heading, session.acknowledged?.description ?? "—",
                   detail: session.sent != nil && session.requested != session.acknowledged
                    ? session.requested.map { "Pending \($0.description)" } : nil,
                   color: RideColors.amber)
        }
        let upcoming = session.step + 1
        if ride.plan.steps.indices.contains(upcoming) {
            let next = ride.plan.steps[upcoming]
            metric("Up ahead · \(next.name)", session.profile[upcoming]?.description ?? "—",
                   detail: rideTime(Double(next.seconds)))
        } else {
            metric("Up ahead", "Finish")
        }
    }

    private func nextDestination(_ ride: RideRecord) -> String {
        let upcoming = session.step + 1
        return ride.plan.steps.indices.contains(upcoming) ? "\(ride.plan.steps[upcoming].name) ahead" : "Finish ahead"
    }

    private func metric(_ title: String, _ value: String, detail: String? = nil, color: Color = RideColors.ivory) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title.uppercased())
                .font(.system(size: 13 * typeScale))
                .foregroundStyle(RideColors.sage)
            Text(value)
                .font(.system(size: (value.count > 13 ? 25 : 42) * typeScale, weight: .semibold))
                .foregroundStyle(color)
                .monospacedDigit()
                .fixedSize(horizontal: false, vertical: true)
            if let detail { Text(detail).font(.system(size: 15 * typeScale)).foregroundStyle(RideColors.sage) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct IntervalTrail: View {
    let progress: Double
    let destination: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(destination)
                .font(.subheadline.weight(.semibold))
            Canvas { context, size in
                func location(_ fraction: Double) -> CGPoint {
                    CGPoint(x: 5 + (size.width - 19) * fraction,
                            y: 15 - 5 * fraction + 3 * sin(2 * .pi * fraction))
                }
                var route = Path()
                route.move(to: location(0))
                for index in 1...48 { route.addLine(to: location(Double(index) / 48)) }
                context.stroke(route, with: .color(RideColors.sage.opacity(0.72)), style: StrokeStyle(lineWidth: 1.2, dash: [3, 4]))
                let end = location(1)
                let flag = Path { path in
                    path.move(to: end)
                    path.addLine(to: CGPoint(x: end.x, y: end.y - 10))
                    path.addLine(to: CGPoint(x: end.x + 11, y: end.y - 7))
                    path.addLine(to: CGPoint(x: end.x, y: end.y - 4))
                }
                context.fill(flag, with: .color(RideColors.ivory))
                let marker = location(progress)
                let dot = Path(ellipseIn: CGRect(x: marker.x - 4, y: marker.y - 4, width: 8, height: 8))
                context.fill(dot, with: .color(RideColors.amber))
                context.stroke(dot, with: .color(RideColors.pine), lineWidth: 1)
            }
            .frame(height: 19)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(width: 198)
        .background(MenuColors.rail.opacity(0.86), in: RoundedRectangle(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(RideColors.amber.opacity(0.31)) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Interval progress")
        .accessibilityValue("\(progress.formatted(.percent.precision(.fractionLength(0)))), \(destination)")
        .allowsHitTesting(false)
    }
}

struct PowerProfile: View {
    let durations: [Int]
    let targets: [Double]
    let samples: [RideSample]
    let cursor: Double
    var activeStep: Int? = nil
    var minimumScale: Double = 0
    var showAcknowledged = false

    var body: some View {
        let duration = Double(max(1, durations.reduce(0, +)))
        Canvas { context, size in
            let acknowledgedMax = showAcknowledged ? samples.compactMap(\.acknowledgedWatts).max().map(Double.init) ?? 0 : 0
            let measuredMax = showAcknowledged ? samples.compactMap(\.measuredWatts).max() ?? 0 : 0
            let upper = max(50, minimumScale, ceil((max(targets.max() ?? 0, acknowledgedMax, measuredMax) + 10) / 50) * 50)
            func x(_ second: Double) -> Double { size.width * min(1, max(0, second / duration)) }
            func y(_ watts: Double) -> Double { size.height * (1 - min(1, max(0, watts / upper))) }
            var offset = 0.0
            for (index, duration) in durations.enumerated() {
                let start = x(offset)
                offset += Double(duration)
                let height = y(targets.indices.contains(index) ? targets[index] : 0)
                let box = CGRect(x: start, y: height, width: max(0, x(offset) - start - 1), height: size.height - height)
                context.fill(Path(box), with: .color(RideColors.planned.opacity(index == activeStep ? 0.62 : 0.28)))
                if box.height > 0 {
                    let edge = CGRect(x: box.minX, y: box.minY, width: box.width, height: 1)
                    context.fill(Path(edge), with: .color(index == activeStep ? RideColors.amber : RideColors.planned))
                }
            }
            func series(_ value: (RideSample) -> Double?) -> Path {
                var path = Path()
                var previous: Int?
                for sample in samples {
                    guard let at = sample.activeSecond, at <= cursor, let watts = value(sample) else {
                        previous = nil
                        continue
                    }
                    let point = CGPoint(x: x(at), y: y(watts))
                    if previous == sample.elapsedSecond - 1 { path.addLine(to: point) } else { path.move(to: point) }
                    previous = sample.elapsedSecond
                }
                return path
            }
            if showAcknowledged {
                context.stroke(series { $0.acknowledgedWatts.map(Double.init) }, with: .color(RideColors.amber),
                               style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
            }
            context.stroke(series(\.measuredWatts), with: .color(RideColors.ivory), lineWidth: 1.4)
            if cursor > 0 {
                let marker = Path { path in
                    path.move(to: CGPoint(x: x(cursor), y: 0))
                    path.addLine(to: CGPoint(x: x(cursor), y: size.height))
                }
                context.stroke(marker, with: .color(RideColors.amber), lineWidth: 2)
                context.fill(Path(ellipseIn: CGRect(x: x(cursor) - 3, y: 0, width: 6, height: 6)),
                             with: .color(RideColors.amber))
            }
        }
        .accessibilityLabel("Workout profile")
        .accessibilityValue("\(rideTime(cursor)) active of \(rideTime(duration))")
    }
}
