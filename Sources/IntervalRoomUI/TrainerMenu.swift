import IntervalRoomCore
import SwiftUI

struct TrainerSheet: View {
    @ObservedObject var model: RoomModel
    @Binding var largeType: Bool

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    MenuHeading("Choose Trainer", symbol: "dot.radiowaves.left.and.right", compact: true)
                    TrainerMenu(model: model, largeType: $largeType, wide: false)
                        .padding(.horizontal, 24)
                        .padding(.bottom, 22)
                }
            }
            MenuLine()
            HStack {
                Spacer()
                Button("Done") { model.trainerSheet = false }
                    .buttonStyle(MenuButtonStyle(primary: true))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.vertical, 12)
            .padding(.horizontal, 24)
        }
        .frame(width: 610, height: 590)
        .background(MenuColors.ground)
        .foregroundStyle(RideColors.ivory)
    }
}

struct TrainerMenu: View {
    @ObservedObject var model: RoomModel
    @Binding var largeType: Bool
    let wide: Bool
    @ObservedObject private var audit = RideAudit.shared
    @AppStorage("landscapeMotion") private var landscapeMotion = true

    var body: some View {
        if wide {
            HStack(alignment: .top, spacing: 18) {
                connection
                settings
            }
        } else {
            VStack(alignment: .leading, spacing: 15) {
                connection
                settings
            }
        }
    }

    private var connection: some View {
        let status = model.session.trainer
        return MenuPanel {
            MenuSectionLabel("Connection", symbol: "antenna.radiowaves.left.and.right")
            HStack(spacing: 9) {
                Image(systemName: status.capabilities == nil ? "circle.dotted" : "checkmark.circle.fill")
                    .foregroundStyle(status.capabilities == nil ? RideColors.amber : RideColors.sage)
                    .accessibilityHidden(true)
                Text(status.description)
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MenuColors.well, in: RoundedRectangle(cornerRadius: 7))
            VStack(spacing: 4) {
                source(title: "Simulated Trainer", detail: "Practice a ride without hardware", symbol: "waveform.path",
                       selected: !model.useBluetooth && status.capabilities != nil, action: model.chooseSimulation)
                    .disabled(model.session.phase == .paused && model.engine.trainer.source == .physical)
                source(title: "Search Bluetooth", detail: "Find a nearby FTMS trainer", symbol: "dot.radiowaves.left.and.right",
                       selected: model.useBluetooth, action: model.search)
                    .disabled(model.session.phase == .paused && model.engine.trainer.source == .simulated)
            }
            if model.useBluetooth, !model.session.devices.isEmpty {
                MenuLine()
                MenuSectionLabel("Nearby trainers")
                let preferred = UserDefaults.standard.string(forKey: "preferredTrainer")
                ForEach(model.session.devices) { device in
                    Button { model.connect(to: device.id) } label: {
                        HStack {
                            Label(device.name, systemImage: preferred == device.id.uuidString ? "star" : "circle")
                            Spacer()
                            Image(systemName: "arrow.right")
                                .foregroundStyle(RideColors.amber)
                                .accessibilityHidden(true)
                        }
                    }
                    .buttonStyle(MenuChoiceStyle(selected: false))
                    .disabled(status.capabilities != nil)
                }
            }
            if let capabilities = status.capabilities {
                MenuLine()
                if let name = capabilities.model { readout("Device", value: name) }
                if let firmware = capabilities.firmware { readout("Firmware", value: firmware) }
                if let range = capabilities.power { readout("Power range", value: "\(range.minimum)–\(range.maximum) W") }
                readout("Live power", value: model.session.measuredWatts.map { "\($0) W" } ?? "Pedal for live power")
            }
        }
    }

    private func source(title: String, detail: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 11) {
                Image(systemName: symbol)
                    .foregroundStyle(RideColors.amber)
                    .frame(width: 21)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(detail).font(.caption).foregroundStyle(RideColors.sage)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(RideColors.sage)
                    .accessibilityHidden(true)
            }
        }
        .buttonStyle(MenuChoiceStyle(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func readout(_ title: String, value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(RideColors.sage)
            Spacer()
            Text(value).monospacedDigit()
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }

    private var settings: some View {
        MenuPanel {
            MenuSectionLabel("Power targets", symbol: "slider.horizontal.3")
            MenuValueField(title: "Cycling FTP", hint: "Optional", unit: "W", value: $model.ftpText)
            MenuValueField(title: "Maximum target", hint: "No limit", unit: "W", value: $model.ceilingText)
            Text("Leave the ceiling blank to use the trainer’s full supported range.")
                .font(.caption)
                .foregroundStyle(RideColors.sage)
                .fixedSize(horizontal: false, vertical: true)
            MenuLine()
            MenuSectionLabel("Ride display", symbol: "textformat.size")
            Toggle("Large text on ride screen", isOn: $largeType)
                .toggleStyle(.switch)
                .tint(RideColors.planned)
            Toggle("Animated scenery", isOn: $landscapeMotion)
                .toggleStyle(.switch)
                .tint(RideColors.planned)
            MenuLine()
            Toggle("Debug audit logging", isOn: Binding(get: { audit.enabled }, set: audit.setEnabled))
                .toggleStyle(.switch)
            Text("Records trainer commands, ride samples and scenery timing locally.")
                .font(.caption).foregroundStyle(RideColors.sage)
            if audit.enabled || FileManager.default.fileExists(atPath: audit.file.path) {
                Button("Show Audit Log in Finder", action: audit.reveal)
            }
            if let failure = audit.failure { Text(failure).foregroundStyle(RideColors.amber) }
            HStack(spacing: 12) {
                Button("Save Settings", action: model.saveSettings)
                    .buttonStyle(MenuButtonStyle())
                if model.settingsSaved {
                    Label("Saved", systemImage: "checkmark")
                        .font(.caption)
                        .foregroundStyle(RideColors.sage)
                }
            }
        }
    }
}

struct FTPMenu: View {
    @ObservedObject var model: RoomModel
    let wide: Bool

    var body: some View {
        if wide {
            HStack(alignment: .top, spacing: 18) {
                protocols
                targets
            }
        } else {
            VStack(alignment: .leading, spacing: 15) {
                protocols
                targets
            }
        }
    }

    private var protocols: some View {
        MenuPanel {
            MenuSectionLabel("Choose a protocol", symbol: "flag")
            VStack(spacing: 5) {
                ForEach(FTPProtocol.allCases) { protocolType in
                    let selected = model.test.kind == protocolType
                    Button { model.test.kind = protocolType } label: {
                        HStack(spacing: 11) {
                            Image(systemName: protocolType == .twentyMinute ? "stopwatch" : "chart.line.uptrend.xyaxis")
                                .frame(width: 20)
                                .foregroundStyle(RideColors.amber)
                                .accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(protocolName(protocolType))
                                    .font(.subheadline.weight(.semibold))
                                Text(protocolDetail(protocolType)).font(.caption).foregroundStyle(RideColors.sage)
                            }
                            Spacer(minLength: 0)
                            if selected {
                                Image(systemName: "diamond.fill")
                                    .font(.system(size: 8))
                                    .foregroundStyle(RideColors.amber)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .buttonStyle(MenuChoiceStyle(selected: selected))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            MenuLine()
            Text(model.test.kind.durationDescription)
                .font(.subheadline.weight(.semibold))
            if model.test.kind == .twentyMinute {
                Text("Shift gears to pace both self-paced efforts. The scored effort lasts 20 minutes.")
                    .font(.subheadline)
                    .foregroundStyle(RideColors.sage)
                if model.session.trainer.capabilities?.resistance == nil {
                    Label("A trainer with manual resistance is required.", systemImage: "exclamationmark.circle")
                        .font(.subheadline)
                        .foregroundStyle(RideColors.amber)
                }
            } else {
                Text("Choose End Effort at exhaustion for a score. Abort saves the ride without a score.")
                    .font(.subheadline)
                    .foregroundStyle(RideColors.sage)
            }
        }
    }

    private var targets: some View {
        MenuPanel {
            MenuSectionLabel("Test targets", symbol: "slider.horizontal.3")
            MenuValueField(title: "Easy watts", hint: "60", unit: "W", value: $model.easyText)
            if model.test.kind == .twentyMinute {
                MenuValueField(title: "Moderate watts", hint: "90", unit: "W", value: $model.moderateText)
                MenuValueField(title: "Fixed resistance level", hint: "10", unit: nil, value: $model.resistanceText)
            }
            MenuValueField(title: "Cooldown watts", hint: "60", unit: "W", value: $model.cooldownText)
        }
    }

    private func protocolName(_ type: FTPProtocol) -> String {
        switch type {
        case .ramp: return "Ramp"
        case .gentleRamp: return "Gentle ramp"
        case .twentyMinute: return "Self-paced 20-minute test"
        }
    }

    private func protocolDetail(_ type: FTPProtocol) -> String {
        switch type {
        case .ramp: return "80 W start · +20 W/min"
        case .gentleRamp: return "60 W start · +15 W/min"
        case .twentyMinute: return "Pace your own scored effort"
        }
    }
}
