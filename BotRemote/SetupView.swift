import SwiftUI
import CoreBluetooth

struct SetupView: View {
    @EnvironmentObject var bot: BotController
    var onDone: () -> Void = {}
    @State private var appeared = false

    private var btProblem: (String, String)? {
        switch bot.btState {
        case .poweredOff: return ("Bluetooth is off", "Turn on Bluetooth in Control Center, then scan again.")
        case .unauthorized: return ("Bluetooth access needed", "Allow Bluetooth for LiveContainer (or Bot Remote) in the Settings app, then scan again.")
        case .unsupported: return ("Bluetooth unavailable", "This device can't use Bluetooth Low Energy.")
        default: return nil
        }
    }

    private var title: String {
        if let p = btProblem { return p.0 }
        if !bot.found.isEmpty { return "Select your Bot" }
        return bot.scanning ? "Looking for your Bot" : "No Bot found"
    }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 20)

            Radar(active: bot.scanning)
                .frame(height: 250)
                .scaleEffect(appeared ? 1 : 0.8)
                .opacity(appeared ? 1 : 0)

            VStack(spacing: 10) {
                Text(title)
                    .font(Theme.rounded(30, .bold))
                    .contentTransition(.opacity)
                    .id(title)
                    .transition(.opacity.combined(with: .offset(y: 6)))
                Text(btProblem?.1 ?? "Hold your phone close to the Bot and make sure the SwitchBot app is closed.")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 36)
            .padding(.top, 4)
            .opacity(appeared ? 1 : 0)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 10) {
                    ForEach(Array(bot.found.enumerated()), id: \.element.id) { index, f in
                        DeviceRow(device: f, best: index == 0) {
                            Haptics.success()
                            bot.save(f.id)
                            bot.stopScan()
                            onDone()
                        }
                        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                                removal: .opacity))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
            }
            .frame(maxHeight: 280)

            Spacer(minLength: 0)

            Button {
                Haptics.tap()
                bot.startScan()
            } label: {
                HStack(spacing: 8) {
                    if bot.scanning { ProgressView().tint(Theme.textSecondary) }
                    Text(bot.scanning ? "Scanning…" : "Scan again")
                }
            }
            .buttonStyle(PrimaryButtonStyle(enabled: !bot.scanning))
            .disabled(bot.scanning)
            .padding(.horizontal, 24)
            .padding(.bottom, 14)
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.82), value: bot.found)
        .animation(.easeInOut(duration: 0.3), value: title)
        .onAppear {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.8)) { appeared = true }
            bot.startScan()
        }
        .onDisappear { bot.stopScan() }
    }
}

struct Radar: View {
    let active: Bool
    @State private var animate = false
    @State private var sweep = false

    var body: some View {
        ZStack {
            // static guide rings
            ForEach([110.0, 170.0, 230.0], id: \.self) { d in
                Circle().stroke(Color.white.opacity(0.05), lineWidth: 1).frame(width: d, height: d)
            }
            // expanding pulses
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .stroke(Theme.accent.opacity(0.55), lineWidth: 1.5)
                    .frame(width: 230, height: 230)
                    .scaleEffect(animate ? 1 : 0.3)
                    .opacity(active ? (animate ? 0 : 0.9) : 0)
                    .animation(.easeOut(duration: 2.4).repeatForever(autoreverses: false).delay(Double(i) * 0.8),
                               value: animate)
            }
            // sweep beam
            Circle()
                .fill(AngularGradient(colors: [Theme.accent.opacity(0.28), .clear, .clear, .clear],
                                      center: .center))
                .frame(width: 230, height: 230)
                .rotationEffect(.degrees(sweep ? 360 : 0))
                .opacity(active ? 1 : 0)
                .animation(.easeInOut(duration: 0.4), value: active)
            // core
            Circle().fill(Theme.accent.opacity(0.14)).frame(width: 96, height: 96)
            Circle()
                .fill(LinearGradient(colors: [Theme.accent, Theme.accentDeep], startPoint: .top, endPoint: .bottom))
                .frame(width: 66, height: 66)
                .shadow(color: Theme.accent.opacity(0.6), radius: 18)
            Image(systemName: "dot.radiowaves.left.and.right")
                .font(.system(size: 25, weight: .bold))
                .foregroundStyle(.black.opacity(0.85))
                .symbolEffect(.variableColor.iterative, isActive: active)
        }
        .onAppear {
            animate = true
            withAnimation(.linear(duration: 3).repeatForever(autoreverses: false)) { sweep = true }
        }
    }
}

struct DeviceRow: View {
    let device: FoundBot
    let best: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                IconBadge(symbol: "switch.2", size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(device.name).font(Theme.rounded(17, .semibold)).foregroundStyle(.white)
                        if best {
                            Text("Closest")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Theme.accent)
                                .padding(.horizontal, 7).padding(.vertical, 3)
                                .background(Capsule().fill(Theme.accent.opacity(0.14)))
                        }
                    }
                    Text("ID " + String(device.id.uuidString.prefix(8)))
                        .font(.system(size: 13, design: .monospaced))
                        .foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                SignalBars(rssi: device.rssi)
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(best ? Theme.accent.opacity(0.35) : Theme.stroke, lineWidth: 1))
        }
        .buttonStyle(PressableStyle(scale: 0.97))
    }
}

struct SignalBars: View {
    let rssi: Int
    private var level: Int {
        switch rssi {
        case (-60)...: return 4
        case (-70)...: return 3
        case (-80)...: return 2
        default: return 1
        }
    }
    var body: some View {
        HStack(alignment: .bottom, spacing: 3) {
            ForEach(0..<4, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(i < level ? Theme.accent : Color.white.opacity(0.14))
                    .frame(width: 4, height: CGFloat(6 + i * 4))
            }
        }
        .animation(.easeInOut(duration: 0.3), value: level)
        .accessibilityLabel("Signal \(level) of 4")
    }
}
