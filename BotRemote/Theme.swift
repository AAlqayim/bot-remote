import SwiftUI

/// Launch arguments used only for automated screenshots.
enum DebugArgs {
    static func value(_ key: String) -> String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: key), i + 1 < a.count else { return nil }
        return a[i + 1]
    }
}

struct Palette: Identifiable {
    let id: Int
    let name: String
    let main: Color
    let deep: Color
}

enum Theme {
    static let palettes: [Palette] = [
        Palette(id: 0, name: "Mint", main: Color(red: 0.24, green: 0.95, blue: 0.65), deep: Color(red: 0.12, green: 0.76, blue: 0.50)),
        Palette(id: 1, name: "Ocean", main: Color(red: 0.35, green: 0.70, blue: 1.00), deep: Color(red: 0.18, green: 0.50, blue: 0.95)),
        Palette(id: 2, name: "Amber", main: Color(red: 1.00, green: 0.76, blue: 0.30), deep: Color(red: 0.95, green: 0.56, blue: 0.16)),
        Palette(id: 3, name: "Rose", main: Color(red: 1.00, green: 0.47, blue: 0.62), deep: Color(red: 0.90, green: 0.27, blue: 0.47)),
        Palette(id: 4, name: "Violet", main: Color(red: 0.68, green: 0.56, blue: 1.00), deep: Color(red: 0.50, green: 0.36, blue: 0.95)),
        Palette(id: 5, name: "Lime", main: Color(red: 0.78, green: 0.95, blue: 0.30), deep: Color(red: 0.56, green: 0.80, blue: 0.14)),
        Palette(id: 6, name: "Coral", main: Color(red: 1.00, green: 0.55, blue: 0.40), deep: Color(red: 0.92, green: 0.36, blue: 0.24)),
        Palette(id: 7, name: "Ice", main: Color(red: 0.62, green: 0.92, blue: 1.00), deep: Color(red: 0.36, green: 0.76, blue: 0.92)),
    ]

    static func palette(_ i: Int) -> Palette { palettes[((i % palettes.count) + palettes.count) % palettes.count] }

    static var accentIndex: Int { UserDefaults.standard.integer(forKey: "accentIndex") }
    static var accent: Color { palette(accentIndex).main }
    static var accentDeep: Color { palette(accentIndex).deep }

    static let bgTop = Color(red: 0.090, green: 0.102, blue: 0.129)
    static let bgBottom = Color(red: 0.035, green: 0.040, blue: 0.052)
    static let danger = Color(red: 1.0, green: 0.42, blue: 0.42)
    static let warning = Color(red: 1.0, green: 0.76, blue: 0.30)
    static let surface = Color.white.opacity(0.06)
    static let surfaceHigh = Color.white.opacity(0.10)
    static let stroke = Color.white.opacity(0.08)
    static let textSecondary = Color.white.opacity(0.58)
    static let textTertiary = Color.white.opacity(0.34)

    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }

    static func gradient(_ p: Palette) -> LinearGradient {
        LinearGradient(colors: [p.main, p.deep], startPoint: .topLeading, endPoint: .bottomTrailing)
    }
}

/// Springy press-down effect used across the app.
struct PressableStyle: ButtonStyle {
    var scale: CGFloat = 0.94
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? scale : 1)
            .brightness(configuration.isPressed ? -0.03 : 0)
            .animation(.spring(response: 0.28, dampingFraction: 0.62), value: configuration.isPressed)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    var enabled = true
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.rounded(17, .semibold))
            .foregroundStyle(enabled ? Color.black : Theme.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: 56)
            .background(
                Capsule().fill(enabled
                               ? AnyShapeStyle(LinearGradient(colors: [Theme.accent, Theme.accentDeep],
                                                              startPoint: .top, endPoint: .bottom))
                               : AnyShapeStyle(Theme.surfaceHigh))
            )
            .shadow(color: Theme.accent.opacity(enabled ? 0.35 : 0), radius: 18, y: 8)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.7), value: configuration.isPressed)
    }
}

struct AppBackground: View {
    var glow: Color? = nil
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.bgTop, Theme.bgBottom], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [(glow ?? .clear).opacity(glow == nil ? 0 : 0.16), .clear],
                           center: .init(x: 0.5, y: 0.36), startRadius: 10, endRadius: 440)
                .animation(.easeInOut(duration: 0.8), value: glow)
            LinearGradient(colors: [Color.white.opacity(0.035), .clear], startPoint: .top, endPoint: .center)
        }
        .ignoresSafeArea()
    }
}

/// Rounded glass card container.
struct Card<Content: View>: View {
    var padding: CGFloat = 0
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(padding)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
    }
}

struct IconBadge: View {
    let symbol: String
    var tint: Color = Theme.accent
    var size: CGFloat = 34
    var filled = false
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(filled ? AnyShapeStyle(LinearGradient(colors: [tint, tint.opacity(0.75)], startPoint: .top, endPoint: .bottom))
                         : AnyShapeStyle(tint.opacity(0.16)))
            .frame(width: size, height: size)
            .overlay(Image(systemName: symbol)
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(filled ? Color.black.opacity(0.8) : tint))
    }
}

struct SectionHeader: View {
    let title: String
    var trailing: AnyView? = nil
    var body: some View {
        HStack {
            Text(title.uppercased())
                .font(.system(size: 12, weight: .semibold))
                .tracking(1.6)
                .foregroundStyle(Theme.textTertiary)
            Spacer()
            trailing
        }
        .padding(.horizontal, 6)
    }
}

struct RowDivider: View {
    var inset: CGFloat = 60
    var body: some View { Rectangle().fill(Theme.stroke).frame(height: 1).padding(.leading, inset) }
}

struct BatteryView: View {
    let level: Int?
    static func symbol(_ l: Int) -> String {
        if l > 75 { return "battery.100" }
        if l > 50 { return "battery.75" }
        if l > 25 { return "battery.50" }
        if l > 10 { return "battery.25" }
        return "battery.0"
    }
    var body: some View {
        if let l = level {
            HStack(spacing: 4) {
                Image(systemName: Self.symbol(l))
                Text("\(l)%")
            }
            .foregroundStyle(l <= AppSettings.lowBattery ? Theme.danger : Theme.textSecondary)
        }
    }
}

struct SignalBars: View {
    let rssi: Int?
    var tint: Color = Theme.accent
    private var level: Int {
        guard let r = rssi else { return 0 }
        switch r {
        case (-62)...: return 4
        case (-72)...: return 3
        case (-82)...: return 2
        default: return 1
        }
    }
    var body: some View {
        HStack(alignment: .bottom, spacing: 2.5) {
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.2)
                    .fill(i < level ? tint : Color.white.opacity(0.14))
                    .frame(width: 3.5, height: CGFloat(5 + i * 3.5))
            }
        }
        .animation(.easeInOut(duration: 0.3), value: level)
        .accessibilityLabel("Signal \(level) of 4")
    }
}

/// Small pill used for status labels.
struct Pill: View {
    let text: String
    var color: Color = Theme.accent
    var symbol: String? = nil
    var body: some View {
        HStack(spacing: 4) {
            if let s = symbol { Image(systemName: s).font(.system(size: 9, weight: .bold)) }
            Text(text).font(.system(size: 11, weight: .bold))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 7).padding(.vertical, 3)
        .background(Capsule().fill(color.opacity(0.14)))
    }
}
