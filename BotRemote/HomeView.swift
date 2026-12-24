import SwiftUI

struct HomeView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var engine: Engine
    @EnvironmentObject var ble: BLEManager
    @State private var showDevice = false
    @State private var showTimer = false
    @State private var showSchedules = false
    @ObservedObject private var bridge = Bridge.shared
    @State private var showAdd = false
    @State private var confirmOff: BotAction?
    @State private var appeared = false

    var body: some View {
        if let dev = store.selected {
            content(dev)
        }
    }

    private func content(_ dev: BotDevice) -> some View {
        let pal = Theme.palette(dev.colorIndex)
        let on = store.isOn(dev.id)
        let working = engine.isWorking(dev.id)
        let live = store.live[dev.id]

        return ZStack {
            AppBackground(glow: on ? pal.main : nil)
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    header(dev, pal)
                        .padding(.horizontal, 22)
                        .padding(.top, 6)

                    if store.devices.count > 1 {
                        DeviceStrip(showAdd: $showAdd)
                            .padding(.top, 14)
                    }

                    banners(dev, live)
                        .padding(.horizontal, 22)
                        .padding(.top, 10)

                    PowerDial(isOn: on, working: working, failed: isFailed(dev.id), palette: pal) {
                        request(.toggle, dev)
                    }
                    .padding(.top, 2)
                    .scaleEffect(appeared ? 1 : 0.86)
                    .opacity(appeared ? 1 : 0)
                    .id(dev.id)
                    .transition(.asymmetric(insertion: .scale(scale: 0.9).combined(with: .opacity), removal: .opacity))

                    stateBlock(dev, on: on, working: working, live: live, pal: pal)
                        .padding(.top, 4)

                    QuickActions(device: dev, palette: pal, disabled: working) { action, hold in
                        request(action, dev, hold: hold)
                    } onTimer: {
                        showTimer = true
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 22)

                    StateSwitch(isOn: on, disabled: working, palette: pal) { v in
                        request(v ? .on : .off, dev)
                    }
                    .padding(.horizontal, 22)
                    .padding(.top, 14)

                    TabBarSpacer()
                }
            }
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.78), value: on)
        .animation(.spring(response: 0.5, dampingFraction: 0.85), value: store.selectedID)
        .onAppear {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.8).delay(0.05)) { appeared = true }
            if AppSettings.liveStatus { ble.startScan() }
            switch DebugArgs.value("-sheet") {
            case "device": DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showDevice = true }
            case "timer": DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showTimer = true }
            case "schedules": DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { showSchedules = true }
            default: break
            }
        }
        .sheet(isPresented: $showDevice) {
            DeviceSettingsView(deviceID: dev.id)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(32)
        }
        .sheet(isPresented: $showSchedules) {
            SchedulesView(deviceID: dev.id)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(32)
        }
        .sheet(isPresented: $showTimer) {
            TimerSheet(device: dev)
                .presentationDetents([.height(600), .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(32)
        }
        .sheet(isPresented: $showAdd) {
            ZStack { AppBackground(); SetupView(firstRun: false) { showAdd = false } }
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(32)
        }
        .confirmationDialog("Turn off \(dev.name)?", isPresented: Binding(get: { confirmOff != nil }, set: { if !$0 { confirmOff = nil } }),
                            titleVisibility: .visible) {
            Button("Turn off", role: .destructive) {
                let a = confirmOff ?? .off
                confirmOff = nil
                Task { await engine.perform(a, on: dev.id) }
            }
        }
    }

    private func request(_ action: BotAction, _ dev: BotDevice, hold: Int? = nil) {
        let resolvesOff = action == .off || (action == .toggle && store.isOn(dev.id))
        if dev.confirmOff && resolvesOff { confirmOff = action; Haptic.select(); return }
        Task { await engine.perform(action, on: dev.id, hold: hold) }
    }

    private func isFailed(_ id: UUID) -> Bool {
        if case .failure = engine.phase(id) { return true }
        return false
    }

    // MARK: Header

    private func header(_ dev: BotDevice, _ pal: Palette) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("BOT REMOTE")
                    .font(.system(size: 12, weight: .semibold))
                    .tracking(2.2)
                    .foregroundStyle(Theme.textTertiary)
                Menu {
                    ForEach(store.devices) { d in
                        Button {
                            store.selectedID = d.id
                        } label: {
                            Label(d.name, systemImage: d.id == dev.id ? "checkmark" : d.symbol)
                        }
                    }
                    Divider()
                    Button { showAdd = true } label: { Label("Add a Bot", systemImage: "plus") }
                } label: {
                    HStack(spacing: 6) {
                        Text(dev.name)
                            .font(Theme.rounded(30, .bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(Theme.textTertiary)
                    }
                }
                StatusPill(phase: engine.phase(dev.id), connected: ble.connected.contains(dev.id), palette: pal)
            }
            Spacer()
            Button {
                Haptic.select()
                showDevice = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(Theme.surface))
                    .overlay(Circle().stroke(Theme.stroke))
            }
            .buttonStyle(PressableStyle(scale: 0.9))
            .accessibilityLabel("Bot settings")
        }
    }

    // MARK: Banners

    @ViewBuilder
    private func banners(_ dev: BotDevice, _ live: LiveStatus?) -> some View {
        VStack(spacing: 8) {
            if let t = engine.timer, t.deviceID == dev.id {
                TimerBanner(timer: t) { engine.cancelTimer() }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if let run = engine.routineRun, let r = store.routines.first(where: { $0.id == run.routineID }) {
                RoutineBanner(run: run, routine: r) { engine.cancelRoutine() }
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
            if let b = live?.battery, b <= AppSettings.lowBattery {
                HStack(spacing: 10) {
                    Image(systemName: "battery.25").foregroundStyle(Theme.danger)
                    Text("Battery low (\(b)%). The Bot uses a CR2 battery.")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.85))
                    Spacer()
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.danger.opacity(0.12)))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.danger.opacity(0.25)))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: engine.timer)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: engine.routineRun)
    }

    // MARK: State

    private func stateBlock(_ dev: BotDevice, on: Bool, working: Bool, live: LiveStatus?, pal: Palette) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 16) {
                BotFigure(pressed: on, inverse: live?.info?.inverse ?? false, tint: pal.main, size: 78)
                Text(on ? "On" : "Off")
                    .font(Theme.rounded(52, .bold))
                    .foregroundStyle(on ? pal.main : .white)
                    .contentTransition(.interpolate)
                    .shadow(color: pal.main.opacity(on ? 0.35 : 0), radius: 16)
                    .frame(minWidth: 96, alignment: .leading)
            }
            .padding(.trailing, 30)
            HStack(spacing: 12) {
                if store.isLive(dev.id) {
                    Pill(text: "LIVE", color: pal.main, symbol: "dot.radiowaves.left.and.right")
                } else {
                    Pill(text: "LAST SET", color: Theme.textSecondary)
                }
                BatteryView(level: live?.battery)
                if live?.isFresh == true { SignalBars(rssi: live?.rssi, tint: pal.main) }
                if let m = live?.advert?.switchMode {
                    Text(m ? "Switch mode" : "Press mode")
                }
            }
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Theme.textSecondary)
            infoChips(dev, pal: pal)
        }
        .animation(.easeInOut(duration: 0.25), value: working)
    }
}

extension HomeView {
    @ViewBuilder
    func infoChips(_ dev: BotDevice, pal: Palette) -> some View {
        let next = store.schedules[dev.id]?.next()
        HStack(spacing: 8) {
            Button { Haptic.select(); showSchedules = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "calendar.badge.clock")
                    if let n = next {
                        Text("\(n.0.jobAction.short) at \(n.0.timeText)")
                        Text(n.1.formatted(.relative(presentation: .named))).foregroundStyle(Theme.textTertiary)
                    } else {
                        Text(store.schedules[dev.id] == nil ? "Schedules" : "No schedules")
                    }
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 12).frame(height: 30)
                .background(Capsule().fill(Theme.surface))
                .overlay(Capsule().stroke(Theme.stroke))
            }
            .buttonStyle(PressableStyle())
            if bridge.isClient {
                let reach = bridge.canReach(dev)
                HStack(spacing: 6) {
                    Circle().fill(bridge.remoteFresh ? Theme.accent : Theme.warning).frame(width: 6, height: 6)
                    Image(systemName: bridge.forceRemote ? "airplane" : "house.fill")
                    Text(reach ? (bridge.forceRemote ? "Away mode" : "Home Bridge") : "Not on bridge")
                }
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(reach ? .white.opacity(0.85) : Theme.textTertiary)
                .padding(.horizontal, 12).frame(height: 30)
                .background(Capsule().fill(Theme.surface))
                .overlay(Capsule().stroke(Theme.stroke))
            }
        }
        .padding(.top, 4)
    }
}

// MARK: - Device strip

struct DeviceStrip: View {
    @EnvironmentObject var store: Store
    @Binding var showAdd: Bool

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(store.devices) { d in
                    let sel = d.id == store.selectedID
                    let pal = Theme.palette(d.colorIndex)
                    let on = store.isOn(d.id)
                    Button {
                        Haptic.select()
                        store.selectedID = d.id
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: d.symbol).font(.system(size: 13, weight: .semibold))
                            Text(d.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            Circle().fill(on ? pal.main : Color.white.opacity(0.2)).frame(width: 6, height: 6)
                        }
                        .foregroundStyle(sel ? Color.black : .white.opacity(0.85))
                        .padding(.horizontal, 13).frame(height: 36)
                        .background(Capsule().fill(sel ? AnyShapeStyle(Theme.gradient(pal)) : AnyShapeStyle(Theme.surface)))
                        .overlay(Capsule().stroke(sel ? .clear : Theme.stroke))
                    }
                    .buttonStyle(PressableStyle(scale: 0.94))
                }
                Button { showAdd = true } label: {
                    Image(systemName: "plus").font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(Theme.surface))
                        .overlay(Circle().stroke(Theme.stroke))
                }
                .buttonStyle(PressableStyle(scale: 0.9))
            }
            .padding(.horizontal, 22)
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.8), value: store.selectedID)
    }
}

// MARK: - Status pill

struct StatusPill: View {
    let phase: Engine.Phase
    let connected: Bool
    let palette: Palette
    @State private var pulse = false

    private var info: (String, Color) {
        switch phase {
        case .idle: return (connected ? "Connected" : (Bridge.shared.forceRemote && Bridge.shared.isClient ? "Away · Home Bridge" : "Ready · Bluetooth"), palette.main)
        case .working(let a): return ("\(a.title)…", Theme.warning)
        case .success(let m): return (m, palette.main)
        case .failure(let m): return (m, Theme.danger)
        }
    }

    private var working: Bool { if case .working = phase { return true }; return false }

    var body: some View {
        let (text, color) = info
        HStack(spacing: 7) {
            ZStack {
                Circle().fill(color.opacity(0.35)).frame(width: 14, height: 14)
                    .scaleEffect(pulse ? 1.25 : 0.6)
                    .opacity(working || connected ? (pulse ? 0 : 1) : 0)
                Circle().fill(color).frame(width: 7, height: 7)
            }
            .frame(width: 14, height: 14)
            Text(text)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(2)
                .id(text)
                .transition(.opacity.combined(with: .offset(y: 4)))
        }
        .padding(.leading, 8).padding(.trailing, 12).padding(.vertical, 6)
        .background(Capsule().fill(color.opacity(0.10)))
        .overlay(Capsule().stroke(color.opacity(0.22), lineWidth: 1))
        .animation(.easeInOut(duration: 0.3), value: text)
        .onAppear { withAnimation(.easeOut(duration: 1.1).repeatForever(autoreverses: false)) { pulse = true } }
    }
}

// MARK: - Power dial

struct PowerDial: View {
    let isOn: Bool
    let working: Bool
    let failed: Bool
    let palette: Palette
    let action: () -> Void

    @State private var breathe = false
    @State private var spin = false
    @State private var shake: CGFloat = 0
    @State private var ripple = false

    private let ring: CGFloat = 214
    private let core: CGFloat = 164

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [palette.main.opacity(isOn ? 0.30 : 0.0), .clear],
                                     center: .center, startRadius: 30, endRadius: 180))
                .frame(width: 360, height: 360)
                .scaleEffect(breathe ? 1.05 : 0.92)

            // ripple on success
            Circle()
                .stroke(palette.main.opacity(ripple ? 0 : 0.6), lineWidth: 2)
                .frame(width: ring, height: ring)
                .scaleEffect(ripple ? 1.45 : 1)

            ForEach(0..<60, id: \.self) { i in
                Capsule()
                    .fill(Color.white.opacity(i % 5 == 0 ? 0.16 : 0.07))
                    .frame(width: 2, height: i % 5 == 0 ? 8 : 4)
                    .offset(y: -(ring / 2 + 18))
                    .rotationEffect(.degrees(Double(i) * 6))
            }

            Circle().stroke(Color.white.opacity(0.06), lineWidth: 9).frame(width: ring, height: ring)

            Circle()
                .trim(from: 0, to: isOn ? 1 : 0)
                .stroke(AngularGradient(colors: [palette.deep, palette.main, palette.deep], center: .center),
                        style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .frame(width: ring, height: ring)
                .shadow(color: palette.main.opacity(isOn ? 0.55 : 0), radius: 12)
                .animation(.spring(response: 0.8, dampingFraction: 0.85), value: isOn)

            Circle()
                .trim(from: 0, to: 0.18)
                .stroke(Color.white.opacity(0.9), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                .frame(width: ring, height: ring)
                .rotationEffect(.degrees(spin ? 360 : 0))
                .opacity(working ? 1 : 0)
                .animation(.easeInOut(duration: 0.2), value: working)

            Button(action: action) {
                ZStack {
                    Circle().fill(LinearGradient(colors: [Color(white: 0.21), Color(white: 0.085)], startPoint: .top, endPoint: .bottom))
                    Circle().stroke(LinearGradient(colors: [Color.white.opacity(0.28), Color.white.opacity(0.02)],
                                                   startPoint: .top, endPoint: .bottom), lineWidth: 1.2)
                    Circle().fill(RadialGradient(colors: [palette.main.opacity(isOn ? 0.18 : 0), .clear],
                                                 center: .center, startRadius: 0, endRadius: core / 2))
                    Image(systemName: "power")
                        .font(.system(size: 52, weight: .semibold))
                        .foregroundStyle(isOn ? palette.main : Color.white.opacity(0.5))
                        .shadow(color: palette.main.opacity(isOn ? 0.9 : 0), radius: 14)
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
        .frame(width: 300, height: 290)
        .modifier(ShakeEffect(travel: shake))
        .onAppear {
            withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: true)) { breathe = true }
            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) { spin = true }
        }
        .onChange(of: failed) { _, f in
            if f { withAnimation(.linear(duration: 0.45)) { shake += 1 } }
        }
        .onChange(of: working) { was, now in
            if was && !now && !failed {
                ripple = false
                withAnimation(.easeOut(duration: 0.8)) { ripple = true }
            }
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

// MARK: - Quick actions

struct QuickActions: View {
    let device: BotDevice
    let palette: Palette
    let disabled: Bool
    let onAction: (BotAction, Int?) -> Void
    let onTimer: () -> Void

    @State private var hold: Int = 2

    var body: some View {
        HStack(spacing: 10) {
            tile(.press, label: "Press")
            Menu {
                ForEach([1, 2, 3, 5, 8, 10, 15, 30], id: \.self) { s in
                    Button("Hold \(s)s") { hold = s; onAction(.hold, s) }
                }
            } label: {
                tileLabel(symbol: BotAction.hold.symbol, label: "Hold \(hold)s")
            } primaryAction: {
                onAction(.hold, hold)
            }
            .disabled(disabled)
            tile(.down, label: "Down")
            tile(.up, label: "Up")
            Button(action: onTimer) { tileLabel(symbol: "timer", label: "Timer") }
                .buttonStyle(PressableStyle(scale: 0.92))
        }
        .onAppear { hold = device.holdSeconds }
        .onChange(of: device.holdSeconds) { _, v in hold = v }
    }

    private func tile(_ a: BotAction, label: String) -> some View {
        Button { onAction(a, nil) } label: { tileLabel(symbol: a.symbol, label: label) }
            .buttonStyle(PressableStyle(scale: 0.92))
            .disabled(disabled)
    }

    private func tileLabel(symbol: String, label: String) -> some View {
        VStack(spacing: 7) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(palette.main)
                .frame(height: 22)
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.8))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 70)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.stroke))
        .opacity(disabled ? 0.55 : 1)
    }
}

// MARK: - On / Off switch

struct StateSwitch: View {
    let isOn: Bool
    let disabled: Bool
    let palette: Palette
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
            Haptic.select()
            onSelect(value)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).font(.system(size: 14, weight: .bold))
                Text(title).font(Theme.rounded(17, .semibold))
            }
            .foregroundStyle(selected ? (value ? Color.black : Color.white) : Theme.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: 52)
            .background {
                if selected {
                    Capsule()
                        .fill(value ? AnyShapeStyle(LinearGradient(colors: [palette.main, palette.deep], startPoint: .top, endPoint: .bottom))
                                    : AnyShapeStyle(Color.white.opacity(0.14)))
                        .shadow(color: value ? palette.main.opacity(0.4) : .clear, radius: 14, y: 6)
                        .matchedGeometryEffect(id: "selection", in: ns)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle(scale: 0.97))
        .disabled(disabled)
    }
}

// MARK: - Banners

struct TimerBanner: View {
    let timer: Engine.ScheduledTimer
    let cancel: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let total = max(1, timer.fireAt.timeIntervalSince(timer.started))
            let left = max(0, timer.fireAt.timeIntervalSince(ctx.date))
            HStack(spacing: 12) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.1), lineWidth: 3)
                    Circle().trim(from: 0, to: left / total)
                        .stroke(Theme.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(.linear(duration: 1), value: left)
                    Image(systemName: "timer").font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.accent)
                }
                .frame(width: 32, height: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(timer.kind.isPulse ? "Pulse running" : "\(timer.title) in")
                        .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textSecondary)
                    Text(Self.clock(left)).font(Theme.rounded(18, .bold)).monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                }
                Spacer()
                Button("Cancel", action: cancel)
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Capsule().fill(Theme.surfaceHigh))
                    .buttonStyle(PressableStyle())
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.accent.opacity(0.25)))
        }
    }

    static func clock(_ s: TimeInterval) -> String {
        let t = Int(s.rounded(.up))
        return String(format: "%d:%02d", t / 60, t % 60)
    }
}

struct RoutineBanner: View {
    let run: Engine.RoutineRun
    let routine: Routine
    let cancel: () -> Void
    var body: some View {
        let pal = Theme.palette(routine.colorIndex)
        HStack(spacing: 12) {
            IconBadge(symbol: routine.symbol, tint: pal.main, size: 32)
            VStack(alignment: .leading, spacing: 5) {
                Text(routine.name).font(.system(size: 14, weight: .semibold))
                Text(run.failed ?? run.label).font(.system(size: 12)).foregroundStyle(run.failed == nil ? Theme.textSecondary : Theme.danger)
                    .lineLimit(1)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule().fill(Theme.gradient(pal)).frame(width: g.size.width * run.progress)
                    }
                }
                .frame(height: 4)
            }
            Button(action: cancel) {
                Image(systemName: "xmark").font(.system(size: 12, weight: .bold))
                    .frame(width: 28, height: 28).background(Circle().fill(Theme.surfaceHigh))
            }
            .buttonStyle(PressableStyle())
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(pal.main.opacity(0.25)))
    }
}

// MARK: - Timer sheet

struct TimerSheet: View {
    let device: BotDevice
    @EnvironmentObject var engine: Engine
    @Environment(\.dismiss) private var dismiss
    @State private var mode = 0 // 0 delay, 1 pulse
    @State private var action: BotAction = .off
    @State private var minutes = 0
    @State private var seconds = 30

    private var total: Int { minutes * 60 + seconds }

    var body: some View {
        ZStack {
            AppBackground()
            VStack(alignment: .leading, spacing: 18) {
                Text("Timer").font(Theme.rounded(26, .bold))
                Picker("", selection: $mode) {
                    Text("Delay an action").tag(0)
                    Text("Pulse").tag(1)
                }
                .pickerStyle(.segmented)

                if mode == 0 {
                    HStack(spacing: 8) {
                        ForEach([BotAction.on, .off, .toggle, .press], id: \.self) { a in
                            Button { Haptic.select(); action = a } label: {
                                VStack(spacing: 5) {
                                    Image(systemName: a.symbol).font(.system(size: 16, weight: .semibold))
                                    Text(a.short).font(.system(size: 12, weight: .semibold))
                                }
                                .foregroundStyle(action == a ? Color.black : .white.opacity(0.85))
                                .frame(maxWidth: .infinity).frame(height: 58)
                                .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .fill(action == a ? AnyShapeStyle(Theme.gradient(Theme.palette(Theme.accentIndex))) : AnyShapeStyle(Theme.surface)))
                            }
                            .buttonStyle(PressableStyle())
                        }
                    }
                } else {
                    Text("Turns \(device.name) on, then off again after the time below.")
                        .font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
                }

                HStack(spacing: 0) {
                    Picker("Minutes", selection: $minutes) {
                        ForEach(0..<121) { Text("\($0) min").tag($0) }
                    }
                    Picker("Seconds", selection: $seconds) {
                        ForEach(0..<60) { Text("\($0) s").tag($0) }
                    }
                }
                .pickerStyle(.wheel)
                .frame(height: 130)

                Text("Keep Bot Remote open while a timer runs.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)

                Button {
                    engine.schedule(mode == 0 ? .delay(action) : .pulse(seconds: total), on: device.id, after: total)
                    Haptic.success()
                    dismiss()
                } label: {
                    Text(mode == 0 ? "Start · \(action.title) in \(Engine.fmt(Double(total)))" : "Start pulse · \(Engine.fmt(Double(total)))")
                }
                .buttonStyle(PrimaryButtonStyle(enabled: total > 0))
                .disabled(total == 0)
            }
            .padding(22)
            .padding(.top, 8)
        }
    }
}
