import SwiftUI

enum MenuColors {
    static let ground = Color(red: 15 / 255, green: 34 / 255, blue: 34 / 255)
    static let rail = Color(red: 12 / 255, green: 29 / 255, blue: 29 / 255)
    static let surface = Color(red: 25 / 255, green: 49 / 255, blue: 48 / 255)
    static let well = Color(red: 17 / 255, green: 39 / 255, blue: 39 / 255)
    static let line = RideColors.sage.opacity(0.22)
}

struct MenuHeading: View {
    let title: String
    let symbol: String
    var compact = false

    init(_ title: String, symbol: String, compact: Bool = false) {
        self.title = title
        self.symbol = symbol
        self.compact = compact
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            GeometryReader { geometry in
                if let landscape = RidgelineArtwork.landscape {
                    Image(nsImage: landscape)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geometry.size.width, height: geometry.size.height, alignment: .top)
                        .clipped()
                }
            }
            .accessibilityHidden(true)

            LinearGradient(colors: [MenuColors.rail.opacity(0.75), MenuColors.rail.opacity(0.1)],
                           startPoint: .leading, endPoint: .trailing)
            LinearGradient(colors: [.clear, MenuColors.ground.opacity(0.14), MenuColors.ground],
                           startPoint: .top, endPoint: .bottom)

            HStack(alignment: .center, spacing: 13) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(RideColors.amber)
                    .frame(width: 33, height: 33)
                    .background(MenuColors.rail.opacity(0.7), in: RoundedRectangle(cornerRadius: 7))
                    .overlay {
                        RoundedRectangle(cornerRadius: 7)
                            .strokeBorder(RideColors.amber.opacity(0.45))
                    }
                    .accessibilityHidden(true)
                Text(title)
                    .font(.system(size: compact ? 38 : 51, design: .serif))
                    .foregroundStyle(RideColors.ivory)
                    .accessibilityAddTraits(.isHeader)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, compact ? 24 : 30)
            .padding(.bottom, compact ? 18 : 26)
        }
        .frame(height: compact ? 130 : 174)
        .clipped()
    }
}

struct MenuPanel<Content: View>: View {
    var inset: CGFloat
    @ViewBuilder let content: Content

    init(inset: CGFloat = 19, @ViewBuilder content: () -> Content) {
        self.inset = inset
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) { content }
            .padding(inset)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(MenuColors.surface, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(MenuColors.line)
                    .allowsHitTesting(false)
            }
    }
}

struct MenuSectionLabel: View {
    let title: String
    let symbol: String?

    init(_ title: String, symbol: String? = nil) {
        self.title = title
        self.symbol = symbol
    }

    var body: some View {
        HStack(spacing: 9) {
            if let symbol {
                Image(systemName: symbol)
                    .foregroundStyle(RideColors.amber)
                    .accessibilityHidden(true)
            }
            Text(title)
                .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                .tracking(1.25)
                .textCase(.uppercase)
                .accessibilityAddTraits(.isHeader)
        }
        .foregroundStyle(RideColors.sage)
    }
}

struct MenuButtonStyle: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(.body).weight(.semibold))
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .foregroundStyle(primary && enabled ? MenuColors.rail : RideColors.ivory.opacity(enabled ? 1 : 0.52))
            .background(fill(pressed: configuration.isPressed), in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(focused ? RideColors.ivory : (primary && enabled ? RideColors.amber : MenuColors.line))
                    .allowsHitTesting(false)
            }
            .contentShape(.rect)
    }

    private func fill(pressed: Bool) -> Color {
        if primary && enabled { return RideColors.amber.opacity(pressed ? 0.82 : 1) }
        return MenuColors.well.opacity(pressed ? 0.58 : 1)
    }
}

struct MenuChoiceStyle: ButtonStyle {
    let selected: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.isFocused) private var focused

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.vertical, 9)
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(RideColors.ivory)
            .background(fill(pressed: configuration.isPressed), in: RoundedRectangle(cornerRadius: 7))
            .overlay {
                RoundedRectangle(cornerRadius: 7)
                    .strokeBorder(border)
                    .allowsHitTesting(false)
            }
            .contentShape(.rect)
            .opacity(enabled ? 1 : 0.48)
    }

    private var border: Color {
        if focused { return RideColors.ivory.opacity(0.8) }
        return selected ? RideColors.amber.opacity(0.58) : .clear
    }

    private func fill(pressed: Bool) -> Color {
        if selected { return RideColors.amber.opacity(pressed ? 0.2 : 0.11) }
        return pressed ? RideColors.sage.opacity(0.13) : .clear
    }
}

struct MenuValueField: View {
    let title: String
    let hint: String
    let unit: String?
    @Binding var value: String
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(RideColors.ivory)
                .accessibilityHidden(true)
            HStack {
                TextField(title, text: $value, prompt: Text(hint).foregroundStyle(RideColors.sage.opacity(0.8)))
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .monospacedDigit()
                    .focused($focused)
                if let unit {
                    Text(unit)
                        .font(.subheadline.monospaced())
                        .foregroundStyle(RideColors.sage)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 10)
            .background(MenuColors.well, in: RoundedRectangle(cornerRadius: 6))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(focused ? RideColors.amber : MenuColors.line)
                    .allowsHitTesting(false)
            }
        }
    }
}

struct MenuStat: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption).foregroundStyle(RideColors.sage)
            Text(value)
                .font(.system(.title3, design: .rounded).weight(.semibold).monospacedDigit())
                .foregroundStyle(RideColors.ivory)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A quiet elevation-line motif in the rail and empty views.
struct MenuContours: View {
    var body: some View {
        Canvas { context, size in
            for line in 0..<9 {
                let path = Path { path in
                    for index in 0...60 {
                        let x = Double(index) / 60
                        let base = Double(line) * 0.107 + 0.12
                        let slope = 0.19 * sin(x * 5.2 + Double(line) * 0.16)
                        let ridge = 0.12 * cos(x * 9 - Double(line) * 0.27)
                        let point = CGPoint(x: x * size.width, y: (base + slope + ridge) * size.height)
                        if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                    }
                }
                context.stroke(path, with: .color(RideColors.sage.opacity(line == 3 ? 0.18 : 0.09)), lineWidth: 1)
            }
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
