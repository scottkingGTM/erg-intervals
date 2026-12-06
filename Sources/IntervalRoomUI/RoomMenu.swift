import IntervalRoomCore
import SwiftUI

struct RoomMenu: View {
    @ObservedObject var model: RoomModel
    @Binding var largeType: Bool

    var body: some View {
        GeometryReader { geometry in
            let compactRail = geometry.size.width < 910
            let railWidth: CGFloat = compactRail ? 62 : 198
            let wideContent = geometry.size.width - railWidth >= 805

            HStack(spacing: 0) {
                navigation(compact: compactRail)
                    .frame(width: railWidth)
                    .frame(maxHeight: .infinity)
                    .background(alignment: .bottom) {
                        MenuContours()
                            .frame(height: 270)
                            .clipped()
                    }
                    .background(MenuColors.rail)
                    .overlay(alignment: .trailing) { Rectangle().fill(MenuColors.line).frame(width: 1) }

                VStack(spacing: 0) {
                    ScrollView {
                        VStack(spacing: 0) {
                            MenuHeading(model.page.rawValue, symbol: model.page.icon, compact: !wideContent)
                            page(wide: wideContent)
                                .padding(.horizontal, wideContent ? 28 : 20)
                                .padding(.bottom, 24)
                                .frame(maxWidth: 1180)
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                    }
                    .id(model.page)

                    if model.page == .workouts || model.page == .ftp {
                        actionBar(compact: !wideContent)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(RideColors.ivory)
        .background(MenuColors.ground)
    }

    private func navigation(compact: Bool) -> some View {
        VStack(alignment: compact ? .center : .leading, spacing: 0) {
            HStack(alignment: .center, spacing: 9) {
                Image(systemName: "mountain.2")
                    .font(.system(size: compact ? 20 : 16, weight: .medium))
                    .foregroundStyle(RideColors.amber)
                    .accessibilityHidden(true)
                if !compact {
                    Text("ERG Intervals")
                        .font(.system(size: 21, design: .serif))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
            }
            .padding(.top, 24)
            .padding(.bottom, 26)
            .accessibilityLabel("ERG Intervals")

            Rectangle().fill(MenuColors.line).frame(height: 1)
                .padding(.bottom, 16)
                .accessibilityHidden(true)

            let pages = RoomModel.Page.allCases
            ForEach(pages.indices, id: \.self) { index in
                let page = pages[index]
                let selected = model.page == page
                Button { model.page = page } label: {
                    HStack(spacing: 9) {
                        Image(systemName: page.icon)
                            .font(.system(size: 16, weight: selected ? .semibold : .regular))
                            .frame(width: 19)
                            .foregroundStyle(selected ? RideColors.amber : RideColors.sage)
                        if !compact {
                            Text(page.rawValue)
                                .font(.system(size: 13, weight: selected ? .semibold : .medium))
                                .lineLimit(1)
                        }
                    }
                }
                .buttonStyle(MenuChoiceStyle(selected: selected))
                .accessibilityLabel(page.rawValue)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .help(page.rawValue)
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
                .padding(.bottom, 5)
            }

            Spacer(minLength: 24)

            if model.page == .trainer || model.page == .history {
                if compact {
                    Image(systemName: connectionSymbol)
                        .foregroundStyle(connectionTint)
                        .accessibilityLabel(model.session.trainer.description)
                        .help(model.session.trainer.description)
                } else {
                    HStack(spacing: 8) {
                        Image(systemName: connectionSymbol).foregroundStyle(connectionTint).accessibilityHidden(true)
                        Text(connectionName)
                            .font(.caption)
                            .foregroundStyle(RideColors.sage)
                            .lineLimit(2)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(.horizontal, compact ? 10 : 15)
        .padding(.bottom, 24)
    }

    @ViewBuilder private func page(wide: Bool) -> some View {
        switch model.page {
        case .workouts: WorkoutMenu(model: model, wide: wide)
        case .trainer: TrainerMenu(model: model, largeType: $largeType, wide: wide)
        case .ftp: FTPMenu(model: model, wide: wide)
        case .history: HistoryMenu(model: model, wide: wide)
        }
    }

    private var connectionSymbol: String {
        switch model.session.trainer {
        case .ready: return "checkmark.circle.fill"
        case .unavailable, .dataOnly: return "exclamationmark.circle"
        case .idle: return "circle"
        default: return "circle.dotted"
        }
    }

    private var connectionTint: Color {
        switch model.session.trainer {
        case .idle, .ready: return RideColors.sage
        default: return RideColors.amber
        }
    }

    private var connectionName: String {
        if model.session.trainer == .idle { return "No trainer connected" }
        return model.session.trainer.capabilities?.model ?? model.session.trainer.description
    }

    private func actionBar(compact: Bool) -> some View {
        let testing = model.page == .ftp
        let hasTrainer = model.session.trainer.capabilities != nil
        return HStack(spacing: 11) {
            Image(systemName: connectionSymbol)
                .foregroundStyle(connectionTint)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(connectionName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                if hasTrainer {
                    Text(model.session.measuredWatts.map { "\($0) W live" } ?? "Pedal for live power")
                        .font(.caption)
                        .foregroundStyle(RideColors.sage)
                        .monospacedDigit()
                }
            }
            Spacer(minLength: 8)
            if hasTrainer {
                Button("Trainer") { model.trainerSheet = true }
                    .buttonStyle(MenuButtonStyle())
                Button(action: testing ? model.startTest : model.startWorkout) {
                    actionLabel(testing ? "Start FTP Test" : "Start Ride")
                }
                .buttonStyle(MenuButtonStyle(primary: true))
                .disabled(!model.canStart || (testing ? !testAvailable : !workoutAvailable))
            } else {
                Button { model.trainerSheet = true } label: {
                    actionLabel("Choose Trainer")
                }
                .buttonStyle(MenuButtonStyle(primary: true))
            }
        }
        .padding(.horizontal, compact ? 20 : 28)
        .padding(.vertical, 12)
        .background(MenuColors.rail)
        .overlay(alignment: .top) { Rectangle().fill(MenuColors.line).frame(height: 1) }
    }

    private func actionLabel(_ title: String) -> some View {
        HStack(spacing: 9) {
            Text(title)
            Image(systemName: "arrow.right").accessibilityHidden(true)
        }
    }

    private var workoutAvailable: Bool {
        guard let preset = model.preset else { return false }
        return preset.unit == .watts || (model.ftp ?? 0) > 0
    }

    private var testAvailable: Bool {
        model.test.kind != .twentyMinute || model.session.trainer.capabilities?.resistance != nil
    }
}

private struct WorkoutMenu: View {
    @ObservedObject var model: RoomModel
    let wide: Bool

    var body: some View {
        if wide {
            HStack(alignment: .top, spacing: 18) {
                library.frame(width: 249)
                guide
            }
        } else {
            VStack(alignment: .leading, spacing: 16) {
                library
                guide
            }
        }
    }

    private var library: some View {
        let entries = model.presets.filter { $0.unit == .watts } + model.presets.filter { $0.unit != .watts }
        return MenuPanel(inset: 13) {
            MenuSectionLabel("Choose a workout")
                .padding(.horizontal, 3)
            if wide {
                VStack(spacing: 2) {
                    ForEach(entries) { workout in choice(workout) }
                }
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 5) {
                        ForEach(entries) { workout in choice(workout).frame(width: 152) }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func choice(_ workout: Preset) -> some View {
        let selected = model.selected == workout.id
        return Button { model.selected = workout.id } label: {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: selected ? "diamond.fill" : "diamond")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(selected ? RideColors.amber : RideColors.sage)
                    .accessibilityHidden(true)
                Text(workout.name)
                    .font(.system(.subheadline).weight(selected ? .semibold : .medium))
                    .lineLimit(wide ? 1 : 2)
                Spacer(minLength: 2)
                Text("\(workout.durationSeconds / 60)m")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(RideColors.sage)
            }
        }
        .buttonStyle(MenuChoiceStyle(selected: selected))
        .accessibilityLabel(workout.name)
        .accessibilityValue("\(workout.durationSeconds / 60) minutes")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var guide: some View {
        if let preset = model.preset {
            MenuPanel {
                VStack(alignment: .leading, spacing: 8) {
                    Text(preset.name)
                        .font(.system(size: 34, design: .serif))
                        .accessibilityAddTraits(.isHeader)
                    Text(description(for: preset.id))
                        .font(.subheadline)
                        .foregroundStyle(RideColors.sage)
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 14) {
                    MenuStat(title: "Duration", value: "\(preset.durationSeconds / 60) min")
                    MenuStat(title: "Intervals", value: String(preset.steps.count))
                    MenuStat(title: "Targets", value: preset.unit == .watts ? "Fixed watts" : "% of FTP")
                }
                if let plan = try? preset.plan(ftp: model.ftp) {
                    profile(plan)
                } else {
                    MenuLine()
                    Text("Set your cycling FTP to preview the watt targets.")
                        .font(.subheadline)
                        .foregroundStyle(RideColors.sage)
                    Button("Set Cycling FTP") { model.page = .trainer }
                        .buttonStyle(MenuButtonStyle())
                }
            }
        }
    }

    private func profile(_ plan: WorkoutPlan) -> some View {
        let capabilities = model.session.trainer.capabilities
        let targets = plan.steps.indices.map { index in
            capabilities.flatMap { plan.target(at: index, capabilities: $0, intensity: 100, ceiling: model.ceiling) }
        }
        let watts = plan.steps.enumerated().map { index, step in
            if let target = targets[index]?.watts { return Double(target) }
            if case .power(let prescribed) = step.load { return prescribed }
            return 0
        }
        return VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 7) {
                MenuSectionLabel("Power profile", symbol: "chart.bar.xaxis")
                PowerProfile(durations: plan.steps.map(\.seconds), targets: watts, samples: [], cursor: 0)
                    .frame(height: 61)
                HStack {
                    Text("0:00")
                    Spacer()
                    Text(rideTime(Double(plan.duration)))
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(RideColors.sage)
            }
            .padding(11)
            .background(MenuColors.well, in: RoundedRectangle(cornerRadius: 7))

            VStack(spacing: 0) {
                ForEach(plan.steps.indices, id: \.self) { index in
                    let step = plan.steps[index]
                    if index > 0 { MenuLine() }
                    HStack(spacing: 11) {
                        Image(systemName: "diamond.fill")
                            .font(.system(size: 6))
                            .foregroundStyle(index == 0 ? RideColors.amber : RideColors.planned)
                            .accessibilityHidden(true)
                        Text(step.name).font(.subheadline)
                        Spacer()
                        Text(rideTime(Double(step.seconds))).foregroundStyle(RideColors.sage)
                        if case .power(let prescribed) = step.load {
                            Text(targetLabel(prescribed: prescribed, effective: watts[index]))
                                .foregroundStyle(prescribed == watts[index] ? RideColors.ivory : RideColors.amber)
                                .frame(minWidth: 59, alignment: .trailing)
                        }
                    }
                    .font(.caption.monospacedDigit())
                    .padding(.vertical, 6)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func targetLabel(prescribed: Double, effective: Double) -> String {
        let label = "\(Int(effective.rounded())) W"
        return prescribed == effective ? label : "\(Int(prescribed.rounded())) → \(label)"
    }

    private func description(for id: String) -> String {
        switch id {
        case Preset.checkoutID: return "Check live watts, ERG changes, difficulty and Pause/Resume. Debug logging starts automatically for this ride."
        case "easy-fixed-watts": return "A gentle first ride. No cycling FTP needed."
        case "easy-spin": return "A light spin with gradually easing resistance."
        case "aerobic-base": return "A steady ride at a conversational effort."
        case "aerobic-base-long": return "An extended steady effort for aerobic endurance."
        case "tempo-3x8": return "Three sustained tempo efforts with easy recoveries."
        case "threshold-3x8": return "Three efforts just below threshold."
        case "over-unders-3x9": return "Alternate short surges with controlled efforts below threshold."
        case "aerobic-power-4x4": return "Four hard efforts with three-minute recoveries."
        default: return "Follow the intervals in the power profile."
        }
    }
}

struct MenuLine: View {
    var body: some View {
        Rectangle().fill(MenuColors.line).frame(height: 1).accessibilityHidden(true)
    }
}
