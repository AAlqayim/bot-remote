import SwiftUI
import UIKit

enum Theme {
    static let bgTop = Color(red: 0.090, green: 0.102, blue: 0.129)
    static let bgBottom = Color(red: 0.035, green: 0.040, blue: 0.052)
    static let accent = Color(red: 0.24, green: 0.95, blue: 0.65)
    static let accentDeep = Color(red: 0.12, green: 0.76, blue: 0.50)
    static let danger = Color(red: 1.0, green: 0.42, blue: 0.42)
    static let warning = Color(red: 1.0, green: 0.76, blue: 0.30)
    static let surface = Color.white.opacity(0.06)
    static let surfaceHigh = Color.white.opacity(0.10)
    static let stroke = Color.white.opacity(0.08)
    static let textSecondary = Color.white.opacity(0.55)
    static let textTertiary = Color.white.opacity(0.32)

    static func rounded(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

enum Haptics {
    static func tap() { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
    static func heavy() { UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.9) }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func error() { UINotificationFeedbackGenerator().notificationOccurred(.error) }
    static func select() { UISelectionFeedbackGenerator().selectionChanged() }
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
    var glow: Bool = false
    var body: some View {
        ZStack {
            LinearGradient(colors: [Theme.bgTop, Theme.bgBottom], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Theme.accent.opacity(glow ? 0.16 : 0.0), .clear],
                           center: .init(x: 0.5, y: 0.38), startRadius: 10, endRadius: 420)
                .animation(.easeInOut(duration: 0.8), value: glow)
            // faint top sheen
            LinearGradient(colors: [Color.white.opacity(0.035), .clear], startPoint: .top, endPoint: .center)
        }
        .ignoresSafeArea()
    }
}

/// Rounded glass card container.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.stroke, lineWidth: 1))
    }
}

struct IconBadge: View {
    let symbol: String
    var tint: Color = Theme.accent
    var size: CGFloat = 34
    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
            .fill(tint.opacity(0.16))
            .frame(width: size, height: size)
            .overlay(Image(systemName: symbol)
                .font(.system(size: size * 0.46, weight: .semibold))
                .foregroundStyle(tint))
    }
}
