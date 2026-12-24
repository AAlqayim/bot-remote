import SwiftUI
import CoreBluetooth

struct SetupView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var ble: BLEManager
    var firstRun: Bool
    var onDone: () -> Void = {}

    @State private var appeared = false
    @State private var picked: Discovered?
    @State private var name = ""
    @State private var symbol = "lightbulb.fill"
    @State private var colorIndex = 0
    @State private var testing: UUID?

    private var candidates: [Discovered] {
        ble.discovered.values
            .filter { !store.devices.map(\.id).contains($0.id) }
            .filter { $0.advert != nil || $0.name.lowercased().contains("switchbot") }
            .sorted { $0.rssi > $1.rssi }
    }

    private var btProblem: (String, String)? {
        switch ble.state {
        case .poweredOff: return ("Bluetooth is off", "Turn on Bluetooth in Control Center.")
        case .unauthorized: return ("Bluetooth access needed", "Allow Bluetooth for LiveContainer (or Bot Remote) in the Settings app.")
        case .unsupported: return ("Bluetooth unavailable", "This device can't use Bluetooth Low Energy.")
        default: return nil
        }
    }

    private var title: String {
        if let p = btProblem { return p.0 }
        return candidates.isEmpty ? (firstRun ? "Let's find your Bot" : "Looking for Bots") : "Bots nearby"
    }

    var body: some View {
        VStack(spacing: 0) {
            if let p = picked {
                nameStep(p)
                    .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                            removal: .move(edge: .trailing).combined(with: .opacity)))
            } else {
                scanStep
                    .transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity),
                                            removal: .move(edge: .leading).combined(with: .opacity)))
            }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.86), value: picked)
        .onAppear {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.8)) { appeared = true }
            ble.publishNearby = true
            ble.startScan()
            colorIndex = store.devices.count % Theme.palettes.count
        }
        .onDisappear { ble.publishNearby = false; if !AppSettings.liveStatus { ble.stopScan() } }
    }

    // MARK: Step 1 — scan

    private var scanStep: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 16)
            Radar(active: ble.scanning && btProblem == nil)
                .frame(height: 230)
                .scaleEffect(appeared ? 1 : 0.8)
                .opacity(appeared ? 1 : 0)

            VStack(spacing: 10) {
                Text(title)
                    .font(Theme.rounded(30, .bold))
                    .id(title)
                    .transition(.opacity.combined(with: .offset(y: 6)))
                Text(btProblem?.1 ?? "Hold your phone near the Bot and close the SwitchBot app. Tap Test to make a Bot press so you know which is which.")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 32)

            ScrollView(showsIndicators: false) {
                VStack(spacing: 10) {
                    ForEach(Array(candidates.enumerated()), id: \.element.id) { i, d in
                        CandidateRow(device: d, best: i == 0, testing: testing == d.id) {
                            test(d)
                        } onPick: {
                            Haptic.select()
                            name = suggestName()
                            picked = d
                        }
                        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
            }
            .animation(.spring(response: 0.5, dampingFraction: 0.82), value: candidates.map(\.id))

            if !firstRun {
                Button("Cancel") { onDone() }
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.bottom, 16)
            }
        }
        .animation(.easeInOut(duration: 0.3), value: title)
    }

    private func suggestName() -> String {
        let n = store.devices.count + 1
        return n == 1 ? "My Bot" : "Bot \(n)"
    }

    private func test(_ d: Discovered) {
        testing = d.id
        Haptic.tap()
        Task {
            let r = try? await BLEManager.shared.request(d.id, Data(BotProtocol.command(for: .press)!))
            await MainActor.run {
                testing = nil
                if r != nil { Haptic.success() } else { Haptic.error() }
            }
        }
    }

    // MARK: Step 2 — name it

    private func nameStep(_ d: Discovered) -> some View {
        let pal = Theme.palette(colorIndex)
        return ScrollView(showsIndicators: false) {
            VStack(spacing: 22) {
                HStack {
                    Button { picked = nil } label: {
                        Label("Back", systemImage: "chevron.left").font(.system(size: 16, weight: .semibold))
                    }
                    Spacer()
                }
                .padding(.top, 8)

                ZStack {
                    Circle().fill(pal.main.opacity(0.15)).frame(width: 130, height: 130)
                        .blur(radius: 10)
                    RoundedRectangle(cornerRadius: 32, style: .continuous)
                        .fill(Theme.gradient(pal))
                        .frame(width: 96, height: 96)
                        .shadow(color: pal.main.opacity(0.5), radius: 22, y: 8)
                    Image(systemName: symbol)
                        .font(.system(size: 40, weight: .semibold))
                        .foregroundStyle(.black.opacity(0.8))
                        .contentTransition(.symbolEffect(.replace))
                }
                .animation(.spring(response: 0.4, dampingFraction: 0.7), value: colorIndex)

                VStack(spacing: 6) {
                    Text("Name your Bot").font(Theme.rounded(26, .bold))
                    Text("What does it switch?").font(.system(size: 15)).foregroundStyle(Theme.textSecondary)
                }

                TextField("Bedroom Light", text: $name)
                    .font(Theme.rounded(20, .semibold))
                    .multilineTextAlignment(.center)
                    .padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.stroke))
                    .submitLabel(.done)

                SymbolGrid(selection: $symbol, tint: pal.main)
                ColorRow(selection: $colorIndex)

                Button {
                    let dev = BotDevice(id: d.id, name: name.trimmingCharacters(in: .whitespaces).isEmpty ? suggestName() : name,
                                        symbol: symbol, colorIndex: colorIndex)
                    Haptic.success()
                    store.add(dev)
                    picked = nil
                    onDone()
                } label: { Text("Add Bot") }
                .buttonStyle(PrimaryButtonStyle())
                .padding(.top, 4)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 30)
        }
    }
}

struct CandidateRow: View {
    let device: Discovered
    let best: Bool
    let testing: Bool
    let onTest: () -> Void
    let onPick: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onPick) {
                HStack(spacing: 12) {
                    IconBadge(symbol: "switch.2", size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(device.name).font(Theme.rounded(16, .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                            if best { Pill(text: "Closest").fixedSize() }
                        }
                        HStack(spacing: 8) {
                            Text("ID " + String(device.id.uuidString.prefix(8)))
                                .font(.system(size: 12, design: .monospaced))
                            if let b = device.advert?.battery { BatteryView(level: b) }
                        }
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textTertiary)
                    }
                    Spacer(minLength: 4)
                    SignalBars(rssi: device.rssi)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle(scale: 0.98))

            Button(action: onTest) {
                Group {
                    if testing { ProgressView().tint(Theme.accent) }
                    else { Text("Test").font(.system(size: 13, weight: .semibold)) }
                }
                .foregroundStyle(Theme.accent)
                .frame(width: 56, height: 32)
                .background(Capsule().fill(Theme.accent.opacity(0.14)))
            }
            .buttonStyle(PressableStyle())
            .disabled(testing)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
            .stroke(best ? Theme.accent.opacity(0.35) : Theme.stroke, lineWidth: 1))
    }
}

struct Radar: View {
    let active: Bool
    @State private var animate = false
    @State private var sweep = false

    var body: some View {
        ZStack {
            ForEach([110.0, 170.0, 230.0], id: \.self) { d in
                Circle().stroke(Color.white.opacity(0.05), lineWidth: 1).frame(width: d, height: d)
            }
            ForEach(0..<3, id: \.self) { i in
                Circle()
                    .stroke(Theme.accent.opacity(0.55), lineWidth: 1.5)
                    .frame(width: 230, height: 230)
                    .scaleEffect(animate ? 1 : 0.3)
                    .opacity(active ? (animate ? 0 : 0.9) : 0)
                    .animation(.easeOut(duration: 2.4).repeatForever(autoreverses: false).delay(Double(i) * 0.8), value: animate)
            }
            Circle()
                .fill(AngularGradient(colors: [Theme.accent.opacity(0.28), .clear, .clear, .clear], center: .center))
                .frame(width: 230, height: 230)
                .rotationEffect(.degrees(sweep ? 360 : 0))
                .opacity(active ? 1 : 0)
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

struct SymbolGrid: View {
    @Binding var selection: String
    var tint: Color
    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 8) {
            ForEach(BotDevice.symbols, id: \.self) { s in
                let on = s == selection
                Button { Haptic.select(); selection = s } label: {
                    Image(systemName: s)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(on ? Color.black.opacity(0.8) : .white.opacity(0.8))
                        .frame(maxWidth: .infinity).frame(height: 50)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(on ? AnyShapeStyle(tint) : AnyShapeStyle(Theme.surface)))
                }
                .buttonStyle(PressableStyle(scale: 0.9))
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: selection)
    }
}

struct ColorRow: View {
    @Binding var selection: Int
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Theme.palettes) { p in
                Button { Haptic.select(); selection = p.id } label: {
                    ZStack {
                        Circle().fill(Theme.gradient(p)).frame(width: 30, height: 30)
                        Circle().stroke(Color.white, lineWidth: 2.5).frame(width: 38, height: 38)
                            .opacity(selection == p.id ? 1 : 0)
                            .scaleEffect(selection == p.id ? 1 : 0.7)
                    }
                    .frame(maxWidth: .infinity).frame(height: 44)
                }
                .buttonStyle(PressableStyle(scale: 0.85))
                .accessibilityLabel(p.name)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: selection)
    }
}
