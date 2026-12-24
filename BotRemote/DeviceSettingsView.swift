import SwiftUI

struct DeviceSettingsView: View {
    let deviceID: UUID
    @EnvironmentObject var store: Store
    @EnvironmentObject var engine: Engine
    @EnvironmentObject var ble: BLEManager
    @Environment(\.dismiss) private var dismiss

    @State private var dev: BotDevice?
    @State private var password = ""
    @State private var hasPassword = false
    @State private var busy: String?
    @State private var message: (String, Bool)?
    @State private var switchMode = true
    @State private var inverse = false
    @State private var holdDevice = 0
    @State private var confirmForget = false
    @State private var showSchedules = false
    @State private var previewPressed = false
    @ObservedObject private var bridge = Bridge.shared

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                if let d = dev {
                    ScrollView(showsIndicators: false) {
                        VStack(alignment: .leading, spacing: 24) {
                            hero(d)
                            if let m = message { messageView(m) }
                            schedulesRow
                            appearance
                            hardware(d)
                            behaviour
                            security
                            if bridge.isClient { bridgeLink(d) }
                            links(d)
                            danger
                        }
                        .padding(.horizontal, 20)
                        .padding(.bottom, 30)
                    }
                }
            }
            .navigationTitle("Bot settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { save(); dismiss() }.fontWeight(.semibold)
                }
            }
            .confirmationDialog("Forget \(dev?.name ?? "this Bot")?", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("Forget Bot", role: .destructive) {
                    Haptic.heavy()
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { store.remove(deviceID) }
                }
            } message: { Text("Its routines steps and saved password will be removed.") }
            .sheet(isPresented: $showSchedules) {
                SchedulesView(deviceID: deviceID)
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(32)
            }
        }
        .onAppear(perform: load)
        .onDisappear(perform: save)
    }

    private func load() {
        dev = store.device(deviceID)
        let pw = Keychain.get(deviceID) ?? ""
        password = pw
        hasPassword = !pw.isEmpty
        if let info = store.live[deviceID]?.info {
            switchMode = info.switchMode; inverse = info.inverse; holdDevice = info.holdSeconds
        } else if let ad = store.live[deviceID]?.advert {
            switchMode = ad.switchMode
        }
    }

    private func save() {
        if let d = dev { store.update(d) }
    }

    private var binding: Binding<BotDevice> {
        Binding(get: { dev ?? BotDevice(id: deviceID, name: "") }, set: { dev = $0; save() })
    }

    // MARK: Hero

    private func hero(_ d: BotDevice) -> some View {
        let pal = Theme.palette(d.colorIndex)
        let live = store.live[deviceID]
        let info = live?.info
        return Card(padding: 16) {
            HStack(spacing: 14) {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Theme.gradient(pal))
                    .frame(width: 64, height: 64)
                    .overlay(Image(systemName: d.symbol).font(.system(size: 28, weight: .semibold)).foregroundStyle(.black.opacity(0.8)))
                    .shadow(color: pal.main.opacity(0.45), radius: 14, y: 6)
                VStack(alignment: .leading, spacing: 4) {
                    Text(d.name).font(Theme.rounded(22, .bold)).lineLimit(1)
                    Text("ID " + String(d.id.uuidString.prefix(8))).font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(Theme.textTertiary)
                    HStack(spacing: 10) {
                        BatteryView(level: live?.battery)
                        if live?.isFresh == true { SignalBars(rssi: live?.rssi, tint: pal.main) }
                        if let f = info?.firmware { Text("FW \(String(format: "%.1f", f))") }
                    }
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(Theme.textSecondary)
                }
                Spacer()
            }
            RowDivider(inset: 0).padding(.vertical, 14)
            HStack(spacing: 0) {
                stat("Mode", info.map { $0.switchMode ? "Switch" : "Press" } ?? live?.advert.map { $0.switchMode ? "Switch" : "Press" } ?? "—")
                stat("Hold", info.map { "\($0.holdSeconds)s" } ?? "—")
                stat("Timers", info.map { "\($0.timers)" } ?? "—")
                stat("Strength", info.map { "\($0.strength)%" } ?? "—")
            }
            Button {
                run("Reading") { _ = try await engine.readInfo(deviceID); load(); return "Info updated" }
            } label: {
                HStack {
                    if busy == "Reading" { ProgressView().tint(.black) }
                    Text(busy == "Reading" ? "Reading…" : "Read from Bot")
                }
            }
            .buttonStyle(PrimaryButtonStyle(enabled: busy == nil))
            .disabled(busy != nil)
            .padding(.top, 14)
        }
    }

    private func stat(_ t: String, _ v: String) -> some View {
        VStack(spacing: 3) {
            Text(v).font(Theme.rounded(17, .bold)).contentTransition(.numericText())
            Text(t).font(.system(size: 11, weight: .medium)).foregroundStyle(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity)
    }

    private func messageView(_ m: (String, Bool)) -> some View {
        HStack(spacing: 10) {
            Image(systemName: m.1 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(m.1 ? Theme.accent : Theme.danger)
            Text(m.0).font(.system(size: 14, weight: .medium))
            Spacer()
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill((m.1 ? Theme.accent : Theme.danger).opacity(0.1)))
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private func run(_ label: String, _ work: @escaping () async throws -> String) {
        busy = label
        Haptic.tap()
        Task {
            do {
                let m = try await work()
                Haptic.success()
                withAnimation(.spring) { message = (m, true) }
            } catch {
                Haptic.error()
                withAnimation(.spring) { message = (error.localizedDescription, false) }
            }
            busy = nil
        }
    }

    // MARK: Sections

    private var schedulesRow: some View {
        let s = store.schedules[deviceID]
        let next = s?.next()
        return Button { Haptic.select(); showSchedules = true } label: {
            HStack(spacing: 12) {
                IconBadge(symbol: "calendar.badge.clock", size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Schedules").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                    Group {
                        if let n = next { Text("Next: \(n.0.jobAction.title) at \(n.0.timeText)") }
                        else if let s { Text(s.timers.isEmpty ? "None on the Bot" : "\(s.timers.count) on the Bot") }
                        else { Text("Read and edit the timers stored on the Bot") }
                    }
                    .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                if let s { Text("\(s.timers.count)/5").font(Theme.rounded(15, .bold)).foregroundStyle(Theme.accent) }
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textTertiary)
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.stroke))
        }
        .buttonStyle(PressableStyle(scale: 0.98))
    }

    private func bridgeLink(_ d: BotDevice) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Home Bridge")
            Card(padding: 14) {
                HStack(spacing: 12) {
                    IconBadge(symbol: "house.fill")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Same Bot on the bridge").font(.system(size: 16, weight: .medium))
                        Text("Used when you're away from home").font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                    }
                    Spacer()
                    Menu {
                        Button("Not linked") { dev?.bridgeID = nil; save() }
                        ForEach(bridge.remoteDevices) { r in
                            Button { dev?.bridgeID = r.id; save() } label: { Label(r.name, systemImage: r.symbol) }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(bridge.remoteDevices.first { $0.id == d.bridgeID }?.name ?? (d.bridgeID == nil ? "Choose" : "Linked"))
                                .lineLimit(1)
                            Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .bold))
                        }
                        .font(.system(size: 14, weight: .semibold))
                    }
                }
            }
        }
    }

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Appearance")
            Card(padding: 14) {
                TextField("Name", text: binding.name)
                    .font(Theme.rounded(18, .semibold))
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
                    .padding(.bottom, 12)
                SymbolGrid(selection: binding.symbol, tint: Theme.palette(dev?.colorIndex ?? 0).main)
                ColorRow(selection: binding.colorIndex).padding(.top, 8)
            }
        }
    }

    private func hardware(_ d: BotDevice) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "On the Bot")
            Card {
                HStack(spacing: 16) {
                    BotFigure(pressed: previewPressed, inverse: inverse, tint: Theme.palette(d.colorIndex).main, size: 104)
                        .onTapGesture {
                            Haptic.tap()
                            if switchMode { previewPressed.toggle() } else {
                                previewPressed = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { previewPressed = false }
                            }
                        }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Arm direction").font(.system(size: 15, weight: .semibold))
                        Label(inverse ? "Swings up to act" : "Swings down to act", systemImage: inverse ? "arrow.up.right" : "arrow.down.right")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.palette(d.colorIndex).main)
                        Text(switchMode ? "Switch mode: the arm stays out while on. Tap the Bot to preview." : "Press mode: the arm taps and comes back. Tap the Bot to preview.")
                            .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(14)
                RowDivider(inset: 0)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        IconBadge(symbol: "switch.2")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Mode").font(.system(size: 16, weight: .medium))
                            Text(switchMode ? "Arm stays down when on (for rocker switches)" : "Arm presses and returns (for push buttons)")
                                .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                        }
                    }
                    Picker("", selection: $switchMode) {
                        Text("Press").tag(false)
                        Text("Switch").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                .padding(14)
                RowDivider()
                Toggle(isOn: $inverse) {
                    HStack(spacing: 12) {
                        IconBadge(symbol: "arrow.up.arrow.down")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Reverse direction").font(.system(size: 16, weight: .medium))
                            Text("Swap which way the arm moves").font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                        }
                    }
                }
                .padding(14)
                Button {
                    run("Mode") { try await engine.applyMode(deviceID, switchMode: switchMode, inverse: inverse); return "Mode saved to the Bot" }
                } label: {
                    HStack { if busy == "Mode" { ProgressView().tint(.black) }; Text("Apply to Bot") }
                }
                .buttonStyle(PrimaryButtonStyle(enabled: busy == nil))
                .disabled(busy != nil)
                .padding([.horizontal, .bottom], 14)
                RowDivider()
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        IconBadge(symbol: "hand.point.down.fill")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Press duration").font(.system(size: 16, weight: .medium))
                            Text("How long every press holds, stored on the Bot").font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                        }
                        Spacer()
                        Text("\(holdDevice)s").font(Theme.rounded(17, .bold)).monospacedDigit().contentTransition(.numericText())
                    }
                    Slider(value: Binding(get: { Double(holdDevice) }, set: { holdDevice = Int($0) }), in: 0...60, step: 1)
                    Button {
                        run("Hold") { try await engine.applyHold(deviceID, seconds: holdDevice); return "Press duration saved" }
                    } label: {
                        HStack { if busy == "Hold" { ProgressView().tint(.black) }; Text("Apply to Bot") }
                    }
                    .buttonStyle(PrimaryButtonStyle(enabled: busy == nil))
                    .disabled(busy != nil)
                }
                .padding(14)
            }
        }
    }

    private var behaviour: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "In the app")
            Card {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        IconBadge(symbol: "timer")
                        Text("Long press button").font(.system(size: 16, weight: .medium))
                        Spacer()
                        Stepper("\(dev?.holdSeconds ?? 2)s", value: binding.holdSeconds, in: 1...60)
                            .fixedSize()
                            .font(Theme.rounded(16, .semibold))
                    }
                }
                .padding(14)
                RowDivider()
                Toggle(isOn: binding.invertState) {
                    HStack(spacing: 12) {
                        IconBadge(symbol: "arrow.left.arrow.right")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Swap On and Off").font(.system(size: 16, weight: .medium))
                            Text("If On and Off do the opposite of what you expect").font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                        }
                    }
                }
                .padding(14)
                RowDivider()
                Toggle(isOn: binding.confirmOff) {
                    HStack(spacing: 12) {
                        IconBadge(symbol: "hand.raised.fill")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Confirm before turning off").font(.system(size: 16, weight: .medium))
                            Text("Good for PCs and things you don't want to cut").font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                        }
                    }
                }
                .padding(14)
            }
        }
    }

    private var security: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Password")
            Card(padding: 14) {
                HStack(spacing: 12) {
                    IconBadge(symbol: "lock.fill")
                    SecureField("Bot password (if you set one)", text: $password)
                        .textContentType(.password)
                        .submitLabel(.done)
                    if !password.isEmpty || hasPassword {
                        Button(hasPassword && password == (Keychain.get(deviceID) ?? "") ? "Saved" : "Save") {
                            Keychain.set(password.isEmpty ? nil : password, for: deviceID)
                            hasPassword = !password.isEmpty
                            Haptic.success()
                        }
                        .font(.system(size: 14, weight: .semibold))
                    }
                }
                Text("Only needed if you set a password in the SwitchBot app. It's stored on this phone only.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                    .padding(.top, 10)
            }
        }
    }

    private func links(_ d: BotDevice) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Shortcut links")
            Card {
                ForEach(Array([BotAction.toggle, .on, .off, .press, .hold].enumerated()), id: \.element) { i, a in
                    if i > 0 { RowDivider() }
                    CopyLinkRow(title: a.title, subtitle: a == .hold ? "Holds for \(d.holdSeconds)s" : nil,
                                symbol: a.symbol, link: Links.liveContainer(Links.inner(device: d, action: a, hold: d.holdSeconds)))
                }
            }
        }
    }

    private var danger: some View {
        Button(role: .destructive) { confirmForget = true } label: {
            HStack { Image(systemName: "trash.fill"); Text("Forget this Bot") }
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.danger)
                .frame(maxWidth: .infinity).frame(height: 52)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.danger.opacity(0.1)))
        }
        .buttonStyle(PressableStyle(scale: 0.98))
    }
}

struct CopyLinkRow: View {
    let title: String
    var subtitle: String? = nil
    let symbol: String
    let link: String
    var tint: Color = Theme.accent
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = link
            Haptic.success()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { copied = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { withAnimation(.easeInOut) { copied = false } }
        } label: {
            HStack(spacing: 12) {
                IconBadge(symbol: symbol, tint: tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16, weight: .medium)).foregroundStyle(.white)
                    if let s = subtitle { Text(s).font(.system(size: 12)).foregroundStyle(Theme.textTertiary) }
                }
                Spacer()
                HStack(spacing: 5) {
                    Image(systemName: copied ? "checkmark" : "doc.on.doc").contentTransition(.symbolEffect(.replace))
                    Text(copied ? "Copied" : "Copy")
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(copied ? .black : tint)
                .padding(.horizontal, 11).padding(.vertical, 7)
                .background(Capsule().fill(copied ? tint : tint.opacity(0.14)))
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.98))
    }
}
