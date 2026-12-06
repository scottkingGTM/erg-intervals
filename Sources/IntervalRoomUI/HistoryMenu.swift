import IntervalRoomCore
import SwiftUI

struct HistoryMenu: View {
    @ObservedObject var model: RoomModel
    let wide: Bool

    var body: some View {
        if model.rides.isEmpty {
            emptyHistory
        } else if wide {
            HStack(alignment: .top, spacing: 18) {
                entries.frame(width: 262)
                detail
            }
        } else {
            VStack(alignment: .leading, spacing: 15) {
                entries
                detail
            }
        }
    }

    private var entries: some View {
        MenuPanel(inset: 13) {
            MenuSectionLabel("Saved rides")
                .padding(.horizontal, 3)
            if wide {
                LazyVStack(spacing: 4) {
                    ForEach(model.rides) { ride in choice(ride) }
                }
            } else {
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 4) {
                        ForEach(model.rides) { ride in choice(ride).frame(width: 193) }
                    }
                }
                .scrollIndicators(.hidden)
            }
        }
    }

    private func choice(_ ride: RideRecord) -> some View {
        let selected = model.opened?.record.id == ride.id
        return Button { model.open(ride.id) } label: {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: selected ? "diamond.fill" : "diamond")
                    .font(.system(size: 8))
                    .foregroundStyle(selected ? RideColors.amber : RideColors.sage)
                    .padding(.top, 4)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(ride.plan.name)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(RideColors.ivory)
                    Text(ride.startedAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                    Text("\(rideTime(ride.active)) active · \(ride.state.rawValue.capitalized)" +
                         (ride.source == .simulated ? " · Simulated" : ""))
                }
                .font(.caption)
                .foregroundStyle(RideColors.sage)
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(MenuChoiceStyle(selected: selected))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder private var detail: some View {
        if let ride = model.opened {
            MenuPanel {
                header(ride.record)
                HStack(spacing: 10) {
                    MenuStat(title: "Active", value: rideTime(ride.record.active))
                    MenuStat(title: "Elapsed", value: rideTime(ride.record.elapsed))
                    MenuStat(title: "Average", value: wattsText(ride.average()))
                    MenuStat(title: "Coverage", value: ride.coverage.formatted(.percent.precision(.fractionLength(0))))
                }
                chart(ride)
                intervalAverages(ride)
                if let test = ride.test { ftpResult(test, ride: ride.record) }
                Button { model.export(ride) } label: {
                    Label("Export CSV", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(MenuButtonStyle())
            }
        } else {
            empty(title: "Choose a saved ride", symbol: "book")
        }
    }

    private func header(_ ride: RideRecord) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(ride.plan.name)
                .font(.system(size: 34, design: .serif))
                .accessibilityAddTraits(.isHeader)
            Text((ride.source == .simulated ? "Simulated · " : "") + ride.state.rawValue.capitalized)
                .font(.subheadline)
                .foregroundStyle(RideColors.sage)
        }
    }

    private func chart(_ ride: SavedRide) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            MenuSectionLabel("Power trace", symbol: "chart.xyaxis.line")
            PowerProfile(durations: [max(1, Int(ceil(ride.record.active)))], targets: [0],
                         samples: ride.samples, cursor: ride.record.active, showAcknowledged: true)
                .frame(height: 110)
            HStack(spacing: 14) {
                Text("Acknowledged target").foregroundStyle(RideColors.amber)
                Text("Measured power").foregroundStyle(RideColors.ivory)
            }
            .font(.caption)
        }
        .padding(11)
        .background(MenuColors.well, in: RoundedRectangle(cornerRadius: 7))
    }

    @ViewBuilder private func intervalAverages(_ ride: SavedRide) -> some View {
        let recordedSteps = Set(ride.samples.compactMap(\.stepIndex))
        if !recordedSteps.isEmpty {
            MenuSectionLabel("Interval averages")
            VStack(spacing: 0) {
                ForEach(ride.record.plan.steps.indices.filter { recordedSteps.contains($0) }, id: \.self) { index in
                    MenuLine()
                    HStack {
                        Text("\(index + 1) · \(ride.record.plan.steps[index].name)")
                        Spacer()
                        Text(wattsText(ride.average(step: index))).monospacedDigit()
                    }
                    .font(.subheadline)
                    .padding(.vertical, 7)
                }
            }
        }
    }

    private func ftpResult(_ test: FTPResult, ride: RideRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            MenuLine()
            MenuSectionLabel("FTP estimate", symbol: "gauge.with.dots.needle.50percent")
            if let estimate = test.estimate {
                Text(wattsText(estimate)).font(.title)
            } else if let reason = test.invalidReason {
                Text(reason).foregroundStyle(RideColors.amber)
            }
            Text("\(test.validSeconds) of \(test.power.count) scored seconds measured")
                .font(.subheadline).foregroundStyle(RideColors.sage)
            if test.estimate != nil, ride.source == .physical, model.ftpDecision == nil {
                HStack {
                    Button("Accept FTP") { model.decide(true, id: ride.id) }
                        .buttonStyle(MenuButtonStyle(primary: true))
                    Button("Keep Current") { model.decide(false, id: ride.id) }
                        .buttonStyle(MenuButtonStyle())
                }
            } else if let decision = model.ftpDecision {
                Text(decision == "accepted" ? "Applied to future rides" : "Previous FTP kept")
            }
        }
    }

    private var emptyHistory: some View {
        MenuPanel {
            VStack(alignment: .leading, spacing: 12) {
                Image(systemName: "book.closed")
                    .font(.system(size: 23))
                    .foregroundStyle(RideColors.amber)
                    .accessibilityHidden(true)
                Text("No saved rides yet").font(.system(size: 32, design: .serif))
                Text("Completed, shortened and interrupted rides appear here.")
                    .font(.subheadline).foregroundStyle(RideColors.sage)
                Button("Browse Workouts") { model.page = .workouts }
                    .buttonStyle(MenuButtonStyle())
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(alignment: .trailing) { MenuContours().frame(maxWidth: 390).clipped() }
        }
    }

    private func empty(title: String, symbol: String) -> some View {
        MenuPanel {
            Label(title, systemImage: symbol)
                .font(.system(size: 22, design: .serif))
                .foregroundStyle(RideColors.ivory)
                .padding(.vertical, 20)
        }
    }
}
