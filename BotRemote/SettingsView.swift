import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var ble: BLEManager
    @AppStorage("accentIndex") private var accentIndex = 0
    @AppStorage("haptics") private var haptics = true
    @AppStorage("retries") private var retries = 1
    @AppStorage("keepAlive") private var keepAlive = 8.0
    @AppStorage("returnHome") private var returnHome = true
    @AppStorage("liveStatus") private var liveStatus = true
    @AppStorage("lowBattery") private var lowBattery = 20
    @State private var editingDevice: UUID?
    @State private var showAdd = false
    @State private var showLinks = false
    @State private var showRemote = false
    @State private var showBridgeMode = false
    @ObservedObject private var bridge = Bridge.shared

    private var version: String {
        let v = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "3.0"
        return v
    }

    var body: some View {
        ZStack {
            AppBackground()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 24) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("SETTINGS").font(.system(size: 12, weight: .semibold)).tracking(2.2).foregroundStyle(Theme.textTertiary)
                        Text("Make it yours").font(Theme.rounded(30, .bold))
                    }
                    .padding(.top, 6)

                    devices
                    remote
                    appearance
                    control
                    shortcuts
                    about
                    TabBarSpacer()
                }
                .padding(.horizontal, 20)
            }
        }
        .sheet(item: Binding(get: { editingDevice.map { IDBox(id: $0) } }, set: { editingDevice = $0?.id })) { box in
            DeviceSettingsView(deviceID: box.id)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(32)
        }
        .sheet(isPresented: $showAdd) {
            ZStack { AppBackground(); SetupView(firstRun: false) { showAdd = false } }
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(32)
        }
        .onAppear {
            switch DebugArgs.value("-sheet") {
            case "links": DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showLinks = true }
            case "remote": DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showRemote = true }
            case "bridgemode": DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showBridgeMode = true }
            default: break
            }
        }
        .sheet(isPresented: $showRemote) {
            RemoteAccessView()
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(32)
        }
        .fullScreenCover(isPresented: $showBridgeMode) { BridgeModeView() }
        .sheet(isPresented: $showLinks) {
            LinkBuilderView()
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(32)
        }
    }

    // MARK: Sections

    private var devices: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Your Bots", trailing: AnyView(
                Text("\(store.devices.count)").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textTertiary)))
            Card {
                ForEach(Array(store.devices.enumerated()), id: \.element.id) { i, d in
                    if i > 0 { RowDivider() }
                    let pal = Theme.palette(d.colorIndex)
                    let live = store.live[d.id]
                    Button { Haptic.select(); editingDevice = d.id } label: {
                        HStack(spacing: 12) {
                            IconBadge(symbol: d.symbol, tint: pal.main, filled: true)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(d.name).font(.system(size: 16, weight: .medium)).foregroundStyle(.white)
                                HStack(spacing: 8) {
                                    Text(store.isOn(d.id) ? "On" : "Off")
                                    if let b = live?.battery { BatteryView(level: b) }
                                    if ble.connected.contains(d.id) { Text("Connected").foregroundStyle(pal.main) }
                                }
                                .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                            }
                            Spacer()
                            if live?.isFresh == true { SignalBars(rssi: live?.rssi, tint: pal.main) }
                            Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textTertiary)
                        }
                        .padding(14)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle(scale: 0.98))
                }
                RowDivider(inset: store.devices.isEmpty ? 0 : 60)
                Button { Haptic.select(); showAdd = true } label: {
                    HStack(spacing: 12) {
                        IconBadge(symbol: "plus")
                        Text("Add a Bot").font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.accent)
                        Spacer()
                    }
                    .padding(14)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle(scale: 0.98))
            }
        }
    }

    private var remote: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Away from home")
            Button { Haptic.select(); showRemote = true } label: {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Theme.gradient(Theme.palette(Theme.accentIndex)))
                            .frame(width: 48, height: 48)
                        Image(systemName: bridge.isHost ? "house.fill" : "globe")
                            .font(.system(size: 22, weight: .semibold)).foregroundStyle(.black.opacity(0.8))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(bridge.isHost ? "This device is the Home Bridge" : (bridge.isClient ? "Connected to \(bridge.remoteName ?? "Home Bridge")" : "Control from anywhere"))
                            .font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                        Text(remoteSubtitle).font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textTertiary)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(LinearGradient(colors: [Theme.accent.opacity(0.14), Theme.surface], startPoint: .topLeading, endPoint: .bottomTrailing)))
                .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.accent.opacity(0.25)))
            }
            .buttonStyle(PressableStyle(scale: 0.98))
            if bridge.isHost {
                Button { showBridgeMode = true } label: { Label("Open bridge mode", systemImage: "rectangle.inset.filled") }
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
    }

    private var remoteSubtitle: String {
        if bridge.isHost { return bridge.hostOnline ? "Online · keep Bot Remote open on this device" : "Connecting…" }
        if bridge.isClient { return bridge.remoteFresh ? "Online · \(bridge.remoteDevices.count) Bots at home" : "Bridge not heard from recently" }
        return "Use a spare iPhone or iPad at home as a bridge"
    }

    private var appearance: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "App colour")
            Card(padding: 14) {
                ColorRow(selection: $accentIndex)
                Text(Theme.palette(accentIndex).name)
                    .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textTertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 4)
            }
        }
    }

    private var control: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Control")
            Card {
                toggleRow("Live status", "Read each Bot's state and battery from its broadcasts while the app is open",
                          symbol: "dot.radiowaves.left.and.right", isOn: $liveStatus)
                    .onChange(of: liveStatus) { _, v in v ? ble.startScan() : ble.stopScan() }
                RowDivider()
                stepRow("Auto-retry", "Try again if the Bot doesn't answer", symbol: "arrow.clockwise",
                        value: "\(retries)×") { Stepper("", value: $retries, in: 0...3).labelsHidden() }
                RowDivider()
                stepRow("Stay connected", "Keeps the Bot connected after an action so the next tap is instant",
                        symbol: "link", value: "\(Int(keepAlive))s") {
                    Stepper("", value: $keepAlive, in: 1...60, step: keepAlive < 10 ? 1 : 5).labelsHidden()
                }
                RowDivider()
                stepRow("Low battery alert", "Warn when a Bot's battery drops to this level", symbol: "battery.25",
                        value: "\(lowBattery)%") { Stepper("", value: $lowBattery, in: 5...50, step: 5).labelsHidden() }
                RowDivider()
                toggleRow("Haptics", "Vibration feedback on every action", symbol: "iphone.radiowaves.left.and.right", isOn: $haptics)
            }
        }
    }

    private var shortcuts: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Shortcuts & Control Center")
            Card {
                Button { Haptic.select(); showLinks = true } label: {
                    HStack(spacing: 12) {
                        IconBadge(symbol: "link.badge.plus")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Link builder").font(.system(size: 16, weight: .medium)).foregroundStyle(.white)
                            Text("Make a link for any Bot, action or routine").font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.textTertiary)
                    }
                    .padding(14).contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle(scale: 0.98))
                RowDivider()
                toggleRow("Return to Home Screen", "After a link runs, leave the app automatically", symbol: "arrow.uturn.backward", isOn: $returnHome)
            }
        }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "About")
            Card {
                HStack {
                    Text("Version").font(.system(size: 16, weight: .medium))
                    Spacer()
                    Text(version).foregroundStyle(Theme.textSecondary)
                }
                .padding(16)
                RowDivider(inset: 16)
                HStack(alignment: .top, spacing: 12) {
                    IconBadge(symbol: "lock.shield.fill")
                    Text("Talks to your Bots directly over Bluetooth. No hub, no account, no cloud, no tracking.")
                        .font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
            }
        }
    }

    // MARK: Rows

    private func toggleRow(_ t: String, _ sub: String, symbol: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 12) {
                IconBadge(symbol: symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t).font(.system(size: 16, weight: .medium))
                    Text(sub).font(.system(size: 12)).foregroundStyle(Theme.textTertiary).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
    }

    private func stepRow<C: View>(_ t: String, _ sub: String, symbol: String, value: String,
                                  @ViewBuilder control: () -> C) -> some View {
        HStack(spacing: 12) {
            IconBadge(symbol: symbol)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(t).font(.system(size: 16, weight: .medium))
                    Text(value).font(Theme.rounded(14, .bold)).foregroundStyle(Theme.accent).contentTransition(.numericText())
                }
                Text(sub).font(.system(size: 12)).foregroundStyle(Theme.textTertiary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            control()
        }
        .padding(14)
    }
}

struct IDBox: Identifiable { let id: UUID }

// MARK: - Link builder

struct LinkBuilderView: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var target = 0 // 0 bot, 1 routine
    @State private var deviceID: UUID?
    @State private var action: BotAction = .toggle
    @State private var hold = 3
    @State private var routineID: UUID?
    @State private var copied = false

    private var link: String? {
        if target == 0 {
            guard let d = store.device(deviceID ?? store.selected?.id) else { return nil }
            return Links.liveContainer(Links.inner(device: d, action: action, hold: hold))
        }
        guard let r = store.routines.first(where: { $0.id == (routineID ?? store.routines.first?.id) }) else { return nil }
        return Links.liveContainer(Links.inner(routine: r))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        Picker("", selection: $target) {
                            Text("Bot action").tag(0)
                            Text("Routine").tag(1)
                        }
                        .pickerStyle(.segmented)

                        if target == 0 { botPicker } else { routinePicker }

                        if let l = link {
                            VStack(alignment: .leading, spacing: 10) {
                                SectionHeader(title: "Your link")
                                Text(l)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(Theme.textSecondary)
                                    .lineLimit(3)
                                    .padding(12)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.3)))
                                Button {
                                    UIPasteboard.general.string = l
                                    Haptic.success()
                                    withAnimation(.spring) { copied = true }
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { withAnimation { copied = false } }
                                } label: {
                                    Label(copied ? "Copied" : "Copy link", systemImage: copied ? "checkmark" : "doc.on.doc")
                                        .contentTransition(.symbolEffect(.replace))
                                }
                                .buttonStyle(PrimaryButtonStyle())
                            }
                        }

                        howTo
                    }
                    .padding(20)
                }
            }
            .navigationTitle("Link builder")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
        }
        .onAppear { deviceID = store.selected?.id; routineID = store.routines.first?.id }
    }

    private var botPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Bot")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(store.devices) { d in
                        let sel = d.id == deviceID
                        let pal = Theme.palette(d.colorIndex)
                        Button { Haptic.select(); deviceID = d.id } label: {
                            Label(d.name, systemImage: d.symbol)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(sel ? .black : .white.opacity(0.85))
                                .padding(.horizontal, 12).frame(height: 36)
                                .background(Capsule().fill(sel ? AnyShapeStyle(Theme.gradient(pal)) : AnyShapeStyle(Theme.surface)))
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
            }
            SectionHeader(title: "Action").padding(.top, 6)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(BotAction.allCases) { a in
                    Button { Haptic.select(); action = a } label: {
                        VStack(spacing: 5) {
                            Image(systemName: a.symbol).font(.system(size: 16, weight: .semibold))
                            Text(a.short).font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(action == a ? .black : .white.opacity(0.85))
                        .frame(maxWidth: .infinity).frame(height: 58)
                        .background(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(action == a ? AnyShapeStyle(Theme.gradient(Theme.palette(Theme.accentIndex))) : AnyShapeStyle(Theme.surface)))
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            if action == .hold {
                Card(padding: 14) {
                    Stepper("Hold for \(hold)s", value: $hold, in: 1...60).font(.system(size: 15, weight: .medium))
                }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: action)
    }

    private var routinePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Routine")
            if store.routines.isEmpty {
                Text("Make a routine in the Routines tab first.").font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
            }
            ForEach(store.routines) { r in
                let pal = Theme.palette(r.colorIndex)
                Button { Haptic.select(); routineID = r.id } label: {
                    HStack(spacing: 12) {
                        IconBadge(symbol: r.symbol, tint: pal.main, filled: true)
                        Text(r.name).font(.system(size: 16, weight: .medium)).foregroundStyle(.white)
                        Spacer()
                        if (routineID ?? store.routines.first?.id) == r.id {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(pal.main)
                        }
                    }
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
                }
                .buttonStyle(PressableStyle(scale: 0.98))
            }
        }
    }

    private var howTo: some View {
        Card(padding: 16) {
            Text("Put it in Control Center").font(.system(size: 15, weight: .semibold)).padding(.bottom, 10)
            ForEach(Array(["Copy the link above.",
                           "In Shortcuts, make a new shortcut with LiveContainer's “Launch App” action and paste the link as its Launch URL.",
                           "Open Control Center, hold an empty spot, tap Add a Control → Shortcut and pick it."].enumerated()), id: \.offset) { i, t in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(i + 1)").font(Theme.rounded(12, .bold)).foregroundStyle(.black)
                        .frame(width: 20, height: 20).background(Circle().fill(Theme.accent))
                    Text(t).font(.system(size: 13)).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.bottom, 8)
            }
        }
    }
}
