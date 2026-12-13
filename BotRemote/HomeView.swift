import SwiftUI

struct HomeView: View {
    @EnvironmentObject var bot: BotController
    @ObservedObject private var model = RemoteModel.shared
    @State private var showSettings = false
    @State private var appeared = false

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 24)
                .padding(.top, 8)

            Spacer(minLength: 8)

            PowerDial(isOn: bot.lastState, working: model.isWorking, failed: isFailed) {
                Task { await model.run("toggle") }
            }
            .scaleEffect(appeared ? 1 : 0.85)
            .opacity(appeared ? 1 : 0)

            stateText
                .padding(.top, 26)

            Spacer(minLength: 8)

            StateSwitch(isOn: bot.lastState, disabled: model.isWorking) { on in
                Task { await model.run(on ? "on" : "off") }
            }
            .padding(.horizontal, 24)
            .offset(y: appeared ? 0 : 30)
            .opacity(appeared ? 1 : 0)

            lastChangedText
                .padding(.top, 14)
                .padding(.bottom, 10)
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.75), value: bot.lastState)
        .onAppear {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.8).delay(0.05)) { appeared = true }
            // screenshot hook (launch argument -uiShowSettings YES)
            if UserDefaults.standard.bool(forKey: "uiShowSettings") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { showSettings = true }
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(32)
        }
    }

    private var isFailed: Bool {
        if case .failure = model.phase { return true }
        return false
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("BOT REMOTE")
                    .font(.system(size: 12, weight: .semibold))
                    .tracking(2.2)
                    .foregroundStyle(Theme.textTertiary)
                Text(model.name)
                    .font(Theme.rounded(30, .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                StatusPill(phase: model.phase)
            }
            Spacer()
            Button {
                Haptics.select()
                showSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(Theme.surface))
                    .overlay(Circle().stroke(Theme.stroke))
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .accessibilityLabel("Settings")
        }
    }

    // MARK: State

    private var stateText: some View {
        VStack(spacing: 6) {
            Text(bot.lastState ? "On" : "Off")
                .font(Theme.rounded(54, .bold))
                .foregroundStyle(bot.lastState ? Theme.accent : .white)
                .contentTransition(.interpolate)
                .shadow(color: Theme.accent.opacity(bot.lastState ? 0.35 : 0), radius: 16)
            Text(model.isWorking ? "Talking to your Bot…" : (bot.lastState ? "Tap to switch off" : "Tap to switch on"))
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.textSecondary)
                .contentTransition(.opacity)
        }
        .animation(.easeInOut(duration: 0.25), value: model.isWorking)
    }

    @ViewBuilder
    private var lastChangedText: some View {
        if let d = model.lastChanged {
            HStack(spacing: 5) {
                Image(systemName: "clock")
                Text("Changed ") + Text(d, style: .relative) + Text(" ago")
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.textTertiary)
        } else {
            Text("Ready when you are")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.textTertiary)
        }
    }
}

// MARK: - Status pill

struct StatusPill: View {
    let phase: RemoteModel.Phase
    @State private var pulse = false

    private var info: (String, Color) {
        switch phase {
        case .idle: return ("Ready · Bluetooth", Theme.accent)
        case .working: return ("Connecting…", Theme.warning)
        case .success(let m): return (m, Theme.accent)
        case .failure(let m): return (m, Theme.danger)
        }
    }

    var body: some View {
        let (text, color) = info
        HStack(spacing: 7) {
            ZStack {
                Circle().fill(color.opacity(0.35)).frame(width: 14, height: 14)
                    .scaleEffect(pulse ? 1.25 : 0.6)
                    .opacity(phase == .working ? (pulse ? 0 : 1) : 0)
                Circle().fill(color).frame(width: 7, height: 7)
            }
            .frame(width: 14, height: 14)
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.82))
                .lineLimit(2)
                .id(text)
                .transition(.opacity.combined(with: .offset(y: 4)))
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .padding(.vertical, 6)
        .background(Capsule().fill(color.opacity(0.10)))
        .overlay(Capsule().stroke(color.opacity(0.22), lineWidth: 1))
        .animation(.easeInOut(duration: 0.3), value: text)
        .onAppear {
            withAnimation(.easeOut(duration: 1.1).repeatForever(autoreverses: false)) { pulse = true }
        }
    }
}

// MARK: - Power dial

struct PowerDial: View {
    let isOn: Bool
    let working: Bool
    let failed: Bool
    let action: () -> Void

    @State private var breathe = false
    @State private var spin = false
    @State private var shake: CGFloat = 0

    private let ring: CGFloat = 240
    private let core: CGFloat = 186

    var body: some View {
        ZStack {
            // Breathing halo
            Circle()
                .fill(RadialGradient(colors: [Theme.accent.opacity(isOn ? 0.32 : 0.0), .clear],
                                     center: .center, startRadius: 30, endRadius: 200))
                .frame(width: 400, height: 400)
                .scaleEffect(breathe ? 1.05 : 0.92)
                .animation(.easeInOut(duration: 0.6), value: isOn)

            // Tick marks
            ForEach(0..<60, id: \.self) { i in
                Capsule()
                    .fill(Color.white.opacity(i % 5 == 0 ? 0.16 : 0.07))
                    .frame(width: 2, height: i % 5 == 0 ? 9 : 5)
                    .offset(y: -(ring / 2 + 20))
                    .rotationEffect(.degrees(Double(i) * 6))
            }

            // Track
            Circle()
                .stroke(Color.white.opacity(0.06), lineWidth: 10)
                .frame(width: ring, height: ring)

            // State ring sweep
            Circle()
                .trim(from: 0, to: isOn ? 1 : 0)
                .stroke(AngularGradient(colors: [Theme.accentDeep, Theme.accent, Theme.accentDeep],
                                        center: .center),
                        style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: ring, height: ring)
                .shadow(color: Theme.accent.opacity(isOn ? 0.55 : 0), radius: 12)
                .animation(.spring(response: 0.8, dampingFraction: 0.85), value: isOn)

            // Busy spinner
            Circle()
                .trim(from: 0, to: 0.18)
                .stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 10, lineCap: .round))
                .frame(width: ring, height: ring)
                .rotationEffect(.degrees(spin ? 360 : 0))
                .opacity(working ? 1 : 0)
                .animation(.easeInOut(duration: 0.2), value: working)

            // Core button
            Button(action: action) {
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [Color(white: 0.21), Color(white: 0.085)],
                                             startPoint: .top, endPoint: .bottom))
                    Circle()
                        .stroke(LinearGradient(colors: [Color.white.opacity(0.28), Color.white.opacity(0.02)],
                                               startPoint: .top, endPoint: .bottom), lineWidth: 1.2)
                    Circle()
                        .fill(RadialGradient(colors: [Theme.accent.opacity(isOn ? 0.18 : 0), .clear],
                                             center: .center, startRadius: 0, endRadius: core / 2))
                    Image(systemName: "power")
                        .font(.system(size: 58, weight: .semibold))
                        .foregroundStyle(isOn ? Theme.accent : Color.white.opacity(0.5))
                        .shadow(color: Theme.accent.opacity(isOn ? 0.9 : 0), radius: 14)
                        .symbolEffect(.bounce.down, value: isOn)
                }
                .frame(width: core, height: core)
                .shadow(color: .black.opacity(0.55), radius: 26, y: 16)
                .contentShape(Circle())
            }
            .buttonStyle(PressableStyle(scale: 0.93))
            .disabled(working)
            .accessibilityLabel(isOn ? "Turn off" : "Turn on")
        }
        .frame(width: 320, height: 320)
        .modifier(ShakeEffect(travel: shake))
        .onAppear {
            withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) { breathe = true }
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { spin = true }
        }
        .onChange(of: failed) { _, f in
            if f { withAnimation(.linear(duration: 0.45)) { shake += 1 } }
        }
    }
}

struct ShakeEffect: GeometryEffect {
    var travel: CGFloat
    var animatableData: CGFloat {
        get { travel }
        set { travel = newValue }
    }
    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 9 * sin(travel * .pi * 6), y: 0))
    }
}

// MARK: - On / Off switch

struct StateSwitch: View {
    let isOn: Bool
    let disabled: Bool
    let onSelect: (Bool) -> Void
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            segment("Off", symbol: "moon.fill", value: false)
            segment("On", symbol: "bolt.fill", value: true)
        }
        .padding(5)
        .background(Capsule().fill(Theme.surface))
        .overlay(Capsule().stroke(Theme.stroke, lineWidth: 1))
        .opacity(disabled ? 0.6 : 1)
        .animation(.spring(response: 0.42, dampingFraction: 0.78), value: isOn)
    }

    private func segment(_ title: String, symbol: String, value: Bool) -> some View {
        let selected = isOn == value
        return Button {
            Haptics.select()
            onSelect(value)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 14, weight: .bold))
                Text(title).font(Theme.rounded(17, .semibold))
            }
            .foregroundStyle(selected ? (value ? Color.black : Color.white) : Theme.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: 54)
            .background {
                if selected {
                    Capsule()
                        .fill(value
                              ? AnyShapeStyle(LinearGradient(colors: [Theme.accent, Theme.accentDeep],
                                                             startPoint: .top, endPoint: .bottom))
                              : AnyShapeStyle(Color.white.opacity(0.14)))
                        .shadow(color: value ? Theme.accent.opacity(0.4) : .clear, radius: 14, y: 6)
                        .matchedGeometryEffect(id: "selection", in: ns)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle(scale: 0.97))
        .disabled(disabled)
    }
}
