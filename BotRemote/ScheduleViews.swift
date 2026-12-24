import SwiftUI

// MARK: - Schedules screen

struct SchedulesView: View {
    let deviceID: UUID
    @EnvironmentObject var store: Store
    @EnvironmentObject var engine: Engine
    @Environment(\.dismiss) private var dismiss

    @State private var timers: [BotTimer] = []
    @State private var dirty = false
    @State private var busy: String?
    @State private var message: (String, Bool)?
    @State private var editing: BotTimer?
    @State private var loaded = false
    /// Saving replaces all 5 slots, so it needs a good read first.
    @State private var fresh = false

    private var device: BotDevice? { store.device(deviceID) }
    private var state: ScheduleState? { store.schedules[deviceID] }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        ClockRing(timers: timers, palette: Theme.palette(device?.colorIndex ?? 0))
                            .frame(maxWidth: .infinity)
                            .padding(.top, 4)

                        if let m = message { banner(m) }
                        if dirty { unsavedBar }

                        clockCard

                        HStack {
                            SectionHeader(title: "On the Bot · \(timers.count) of \(BotProtocol.maxTimers)")
                            Button {
                                Haptic.select()
                                editing = BotTimer(hour: Calendar.current.component(.hour, from: Date()) + 1 > 23 ? 7 : Calendar.current.component(.hour, from: Date()) + 1)
                            } label: {
                                Label("Add", systemImage: "plus").font(.system(size: 14, weight: .semibold))
                            }
                            .disabled(!fresh || timers.count >= BotProtocol.maxTimers)
                        }

                        if timers.isEmpty {
                            Card(padding: 22) {
                                VStack(spacing: 10) {
                                    Image(systemName: "calendar.badge.clock").font(.system(size: 30)).foregroundStyle(Theme.accent)
                                    Text(state == nil ? "Read your schedules" : "No schedules").font(Theme.rounded(18, .bold))
                                    Text(state == nil ? "Tap Read from Bot to load the schedules you made in the SwitchBot app." :
                                            "Add up to 5. They're stored on the Bot and run even when your phone is away.")
                                        .font(.system(size: 14)).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
                                }
                                .frame(maxWidth: .infinity)
                            }
                        }

                        ForEach(timers) { t in
                            TimerCard(timer: t, palette: Theme.palette(device?.colorIndex ?? 0),
                                      enabled: Binding(get: { t.enabled }, set: { on in
                                          guard let i = timers.firstIndex(where: { $0.id == t.id }) else { return }
                                          timers[i].enabled = on; dirty = true; Haptic.select()
                                      }), canEdit: fresh) { if fresh { editing = t } }
                                .transition(.asymmetric(insertion: .scale(scale: 0.92).combined(with: .opacity), removal: .opacity))
                                .contextMenu {
                                    Button { editing = t } label: { Label("Edit", systemImage: "pencil") }
                                    Button {
                                        var c = t; c.id = UUID()
                                        if timers.count < BotProtocol.maxTimers { timers.append(c); dirty = true }
                                    } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
                                    Button(role: .destructive) { remove(t) } label: { Label("Delete", systemImage: "trash") }
                                }
                        }

                        Text("Schedules run on the Bot itself, with no phone or hub needed. Bot Remote reads and writes the same 5 slots as the SwitchBot app.")
                            .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                            .padding(.horizontal, 6)
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle("Schedules")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        read()
                    } label: {
                        if busy == "Reading" { ProgressView() } else { Image(systemName: "arrow.down.circle") }
                    }
                    .disabled(busy != nil)
                    .accessibilityLabel("Read from Bot")
                }
            }
            .sheet(item: $editing) { t in
                ScheduleEditor(timer: t, palette: Theme.palette(device?.colorIndex ?? 0),
                               isNew: !timers.contains { $0.id == t.id }) { saved in
                    if let i = timers.firstIndex(where: { $0.id == saved.id }) { timers[i] = saved } else { timers.append(saved) }
                    dirty = true
                } onDelete: { remove(t) }
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(32)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: timers)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: dirty)
        .onAppear {
            guard !loaded else { return }
            loaded = true
            timers = state?.timers ?? []
            if DebugArgs.value("-edit") == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { editing = timers.last }
            }
            if ProcessInfo.processInfo.arguments.contains("-demo") { fresh = true } else { read() }
        }
    }

    private func read() {
        run("Reading") {
            let s = try await engine.readSchedules(deviceID)
            timers = s.timers; dirty = false; fresh = true
            return "Up to date with the Bot"
        }
    }

    private func remove(_ t: BotTimer) {
        timers.removeAll { $0.id == t.id }
        dirty = true
        Haptic.select()
    }

    private func run(_ label: String, _ work: @escaping () async throws -> String) {
        busy = label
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

    private var unsavedBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "square.and.arrow.up.circle.fill").font(.system(size: 22)).foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text("Unsaved changes").font(.system(size: 15, weight: .semibold))
                Text("Send them to the Bot to make them active").font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Button {
                run("Saving") {
                    do { try await engine.writeSchedules(deviceID, timers) }
                    catch { fresh = false; throw error }
                    timers = state?.timers ?? timers
                    dirty = false
                    return "Saved, and checked on the Bot"
                }
            } label: {
                Group {
                    if busy == "Saving" { ProgressView().tint(.black) } else { Text("Save") }
                }
                .font(.system(size: 14, weight: .bold)).foregroundStyle(.black)
                .frame(width: 70, height: 36)
                .background(Capsule().fill(Theme.gradient(Theme.palette(Theme.accentIndex))))
            }
            .buttonStyle(PressableStyle())
            .disabled(busy != nil || !fresh)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.accent.opacity(0.1)))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.accent.opacity(0.3)))
        .transition(.move(edge: .top).combined(with: .opacity))
    }

    private var clockCard: some View {
        let drift = state?.drift ?? 0
        let ok = abs(drift) < 90
        return Card(padding: 14) {
            HStack(spacing: 12) {
                IconBadge(symbol: "clock.fill", tint: state == nil ? Theme.textSecondary : (ok ? Theme.accent : Theme.warning))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Bot clock").font(.system(size: 16, weight: .medium))
                    Text(state == nil ? "Not read yet" : (ok ? "In sync with your phone" : driftText(drift)))
                        .font(.system(size: 12)).foregroundStyle(ok ? Theme.textTertiary : Theme.warning)
                }
                Spacer()
                Button {
                    run("Syncing") { try await engine.syncClock(deviceID); return "Bot clock synced to your phone" }
                } label: {
                    Group {
                        if busy == "Syncing" { ProgressView() } else { Text("Sync") }
                    }
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.accent)
                    .frame(width: 64, height: 32)
                    .background(Capsule().fill(Theme.accent.opacity(0.14)))
                }
                .buttonStyle(PressableStyle())
                .disabled(busy != nil || !fresh)
            }
            Toggle(isOn: Binding(get: { device?.clockUTC ?? false }, set: { v in
                guard var d = device else { return }
                d.clockUTC = v; store.update(d); read()
            })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Times off by your time zone?").font(.system(size: 14, weight: .medium))
                    Text("Turn on if every time here is wrong by the same number of hours").font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                }
            }
            .disabled(busy != nil || dirty)
            .padding(.top, 12)
        }
    }

    private func driftText(_ d: Int) -> String {
        let m = abs(d) / 60
        let txt = m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(max(1, m)) min"
        return "Bot clock is \(txt) \(d > 0 ? "fast" : "slow"). Sync it"
    }

    private func banner(_ m: (String, Bool)) -> some View {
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
}

// MARK: - Timer card

struct TimerCard: View {
    let timer: BotTimer
    let palette: Palette
    @Binding var enabled: Bool
    let canEdit: Bool
    let onTap: () -> Void

    private var jobColor: Color {
        switch timer.job { case .on: return palette.main; case .off: return Color(red: 0.55, green: 0.6, blue: 1.0); case .press: return Theme.warning }
    }

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(timer.timeText).font(Theme.rounded(34, .bold)).monospacedDigit().foregroundStyle(.white).lineLimit(1).fixedSize()
                        if !timer.enabled {
                            Text("Off").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textTertiary)
                        } else if let n = timer.nextFire() {
                            Text(n.formatted(.relative(presentation: .named)))
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textTertiary)
                        }
                    }
                    HStack(spacing: 4) {
                        if timer.once {
                            Pill(text: "ONCE", color: Theme.textSecondary)
                        } else {
                            ForEach(0..<7, id: \.self) { i in
                                let on = timer.days & (1 << i) != 0
                                Text(BotTimer.dayLetters[i])
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(on ? Color.black : Theme.textTertiary)
                                    .frame(width: 20, height: 20)
                                    .background(Circle().fill(on ? jobColor : Color.white.opacity(0.06)))
                            }
                        }
                    }
                    if let r = timer.repeatText {
                        Label(r, systemImage: "repeat").font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 10) {
                    Toggle("", isOn: $enabled).labelsHidden().disabled(!canEdit)
                        .accessibilityLabel("Schedule on")
                    Label(timer.jobAction.short, systemImage: timer.jobAction.symbol)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(jobColor)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(Capsule().fill(jobColor.opacity(0.14)))
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.stroke))
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .opacity(timer.enabled ? 1 : 0.6)
    }
}

// MARK: - 24-hour ring

struct ClockRing: View {
    let timers: [BotTimer]
    let palette: Palette
    var size: CGFloat = 250

    private func point(_ minutes: Double, _ r: CGFloat) -> CGPoint {
        let a = minutes / 1440 * 2 * .pi
        return CGPoint(x: size / 2 + r * CGFloat(sin(a)), y: size / 2 - r * CGFloat(cos(a)))
    }

    private func color(_ j: BotTimer.Job) -> Color {
        switch j { case .on: return palette.main; case .off: return Color(red: 0.55, green: 0.6, blue: 1.0); case .press: return Theme.warning }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let cal = Calendar.current
            let nowMin = Double(cal.component(.hour, from: ctx.date) * 60 + cal.component(.minute, from: ctx.date))
            let r = size / 2 - 22
            ZStack {
                // day / night band
                Circle()
                    .stroke(AngularGradient(gradient: Gradient(colors: [
                        Color(red: 0.16, green: 0.18, blue: 0.42), Color(red: 0.95, green: 0.55, blue: 0.35),
                        Color(red: 1.0, green: 0.85, blue: 0.45), Color(red: 0.95, green: 0.45, blue: 0.40),
                        Color(red: 0.16, green: 0.18, blue: 0.42)]),
                                            center: .center, startAngle: .degrees(-90), endAngle: .degrees(270)),
                            lineWidth: 16)
                    .opacity(0.35)
                    .frame(width: r * 2, height: r * 2)

                // elapsed today
                Circle()
                    .trim(from: 0, to: nowMin / 1440)
                    .stroke(Color.white.opacity(0.10), style: StrokeStyle(lineWidth: 16, lineCap: .butt))
                    .rotationEffect(.degrees(-90))
                    .frame(width: r * 2, height: r * 2)

                // hour ticks and labels
                ForEach(0..<24, id: \.self) { h in
                    let p1 = point(Double(h * 60), r - 14)
                    Circle().fill(Color.white.opacity(h % 6 == 0 ? 0.5 : 0.15))
                        .frame(width: h % 6 == 0 ? 4 : 2.5, height: h % 6 == 0 ? 4 : 2.5)
                        .position(p1)
                }
                ForEach([0, 6, 12, 18], id: \.self) { h in
                    Text(String(format: "%02d", h)).font(.system(size: 10, weight: .bold)).foregroundStyle(Theme.textTertiary)
                        .position(point(Double(h * 60), r - 28))
                }

                // now needle
                let np = point(nowMin, r)
                Circle().fill(Color.white).frame(width: 10, height: 10)
                    .shadow(color: .white.opacity(0.8), radius: 6)
                    .position(np)

                // timer markers
                ForEach(timers) { t in
                    let p = point(Double(t.hour * 60 + t.minute), r)
                    ZStack {
                        Circle().fill(color(t.job)).frame(width: 26, height: 26)
                            .shadow(color: color(t.job).opacity(0.7), radius: 8)
                        Image(systemName: t.jobAction.symbol).font(.system(size: 11, weight: .bold)).foregroundStyle(.black.opacity(0.8))
                    }
                    .opacity(t.enabled ? 1 : 0.35)
                    .position(p)
                    .transition(.scale.combined(with: .opacity))
                }

                // centre
                VStack(spacing: 4) {
                    if let nx = ScheduleState(timers: timers, drift: 0, readAt: Date()).next(after: ctx.date) {
                        let t = nx.0, d = nx.1
                        Text("NEXT").font(.system(size: 11, weight: .bold)).tracking(1.5).foregroundStyle(Theme.textTertiary)
                        Text(t.timeText).font(Theme.rounded(36, .bold)).monospacedDigit()
                        Label(t.jobAction.title, systemImage: t.jobAction.symbol)
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(color(t.job))
                        Text(d.formatted(.relative(presentation: .named)))
                            .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    } else {
                        Image(systemName: "moon.zzz.fill").font(.system(size: 26)).foregroundStyle(Theme.textTertiary)
                        Text("Nothing scheduled").font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.textSecondary)
                    }
                }
            }
            .frame(width: size, height: size)
        }
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: timers)
    }
}

// MARK: - Editor

struct ScheduleEditor: View {
    @State var timer: BotTimer
    let palette: Palette
    let isNew: Bool
    let onSave: (BotTimer) -> Void
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var previewPressed = false

    private var date: Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: timer.hour, minute: timer.minute, second: 0, of: Date()) ?? Date()
        }, set: { d in
            timer.hour = Calendar.current.component(.hour, from: d)
            timer.minute = Calendar.current.component(.minute, from: d)
        })
    }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        DatePicker("", selection: date, displayedComponents: .hourAndMinute)
                            .datePickerStyle(.wheel)
                            .labelsHidden()
                            .frame(maxWidth: .infinity)
                            .frame(height: 170)
                            .clipped()

                        jobPicker
                        dayPicker
                        repeatPicker

                        if !isNew {
                            Button(role: .destructive) { onDelete(); dismiss() } label: {
                                Text("Delete schedule").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.danger)
                                    .frame(maxWidth: .infinity).frame(height: 50)
                                    .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.danger.opacity(0.1)))
                            }
                            .buttonStyle(PressableStyle(scale: 0.98))
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle(isNew ? "New schedule" : "Edit schedule")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { onSave(timer); Haptic.success(); dismiss() }
                        .fontWeight(.semibold)
                        .disabled(!timer.once && timer.days == 0)
                }
            }
        }
    }

    private var jobPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "What the Bot does")
            HStack(spacing: 14) {
                BotFigure(pressed: previewPressed, tint: palette.main, size: 92)
                    .frame(width: 92, height: 92)
                VStack(spacing: 8) {
                    ForEach(BotTimer.Job.allCases, id: \.self) { j in
                        let a = BotTimer(job: j).jobAction
                        let sel = timer.job == j
                        Button {
                            Haptic.select()
                            timer.job = j
                            animatePreview(j)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: a.symbol).font(.system(size: 14, weight: .bold)).frame(width: 20)
                                Text(a.title).font(.system(size: 15, weight: .semibold))
                                Spacer()
                                if sel { Image(systemName: "checkmark").font(.system(size: 13, weight: .bold)) }
                            }
                            .foregroundStyle(sel ? Color.black : .white.opacity(0.85))
                            .padding(.horizontal, 14).frame(height: 40)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(sel ? AnyShapeStyle(Theme.gradient(palette)) : AnyShapeStyle(Theme.surface)))
                        }
                        .buttonStyle(PressableStyle(scale: 0.97))
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.surface))
        }
        .onAppear { previewPressed = timer.job == .on }
    }

    private func animatePreview(_ j: BotTimer.Job) {
        switch j {
        case .on: previewPressed = true
        case .off: previewPressed = false
        case .press:
            previewPressed = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { previewPressed = false }
        }
    }

    private var dayPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "When")
            Card(padding: 14) {
                HStack(spacing: 6) {
                    ForEach(0..<7, id: \.self) { i in
                        let on = !timer.once && timer.days & (1 << i) != 0
                        Button {
                            Haptic.select()
                            timer.once = false
                            timer.days ^= (1 << i)
                        } label: {
                            Text(BotTimer.dayLetters[i])
                                .font(Theme.rounded(15, .bold))
                                .foregroundStyle(on ? Color.black : .white.opacity(0.8))
                                .frame(maxWidth: .infinity).frame(height: 40)
                                .background(Circle().fill(on ? AnyShapeStyle(Theme.gradient(palette)) : AnyShapeStyle(Theme.surface)))
                        }
                        .buttonStyle(PressableStyle(scale: 0.88))
                    }
                }
                HStack(spacing: 8) {
                    preset("Every day", 0b1111111)
                    preset("Weekdays", 0b0011111)
                    preset("Weekends", 0b1100000)
                    Button {
                        Haptic.select()
                        timer.once = true; timer.days = 0
                    } label: { presetLabel("Once", timer.once) }
                    .buttonStyle(PressableStyle())
                }
                .padding(.top, 12)
                Text(timer.once ? "Runs once at the next \(timer.timeText), then stops." : timer.daysText)
                    .font(.system(size: 12)).foregroundStyle(Theme.textTertiary).padding(.top, 10)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: timer.days)
    }

    private func preset(_ t: String, _ mask: Int) -> some View {
        Button {
            Haptic.select()
            timer.once = false; timer.days = mask
        } label: { presetLabel(t, !timer.once && timer.days == mask) }
        .buttonStyle(PressableStyle())
    }

    private func presetLabel(_ t: String, _ on: Bool) -> some View {
        Text(t).font(.system(size: 12, weight: .semibold))
            .foregroundStyle(on ? palette.main : Theme.textSecondary)
            .frame(maxWidth: .infinity).frame(height: 30)
            .background(Capsule().fill(on ? palette.main.opacity(0.16) : Color.white.opacity(0.05)))
    }

    private var repeatPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Repeat")
            Card(padding: 14) {
                Picker("", selection: $timer.mode) {
                    Text("Once").tag(BotTimer.Mode.single)
                    Text("A few times").tag(BotTimer.Mode.repeatCount)
                    Text("Keep going").tag(BotTimer.Mode.repeatForever)
                }
                .pickerStyle(.segmented)
                if timer.mode != .single {
                    VStack(spacing: 12) {
                        if timer.mode == .repeatCount {
                            Stepper("Run \(timer.count) times", value: $timer.count, in: 2...99)
                                .font(.system(size: 15, weight: .medium))
                        }
                        HStack {
                            Text("Every").font(.system(size: 15, weight: .medium))
                            Spacer()
                            Text(Engine.fmt(Double(timer.intervalSeconds))).font(Theme.rounded(16, .bold)).monospacedDigit()
                            Stepper("", value: $timer.intervalSeconds, in: 0...(5 * 3600), step: timer.intervalSeconds < 120 ? 10 : 60)
                                .labelsHidden()
                        }
                        Text("For example, pressing a kettle every few minutes, or keeping something awake.")
                            .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.top, 12)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.8), value: timer.mode)
    }
}

// MARK: - Bot figure (shows which way the arm moves)

struct BotFigure: View {
    var pressed: Bool
    var inverse: Bool = false
    var tint: Color
    var size: CGFloat = 120
    var showSwitch = true

    var body: some View {
        let s = size
        let bodyW = s * 0.5
        let pivot = CGPoint(x: s * 0.57, y: s * 0.5)
        let armL = s * 0.38
        let rest: Double = inverse ? -105 : -75
        let down: Double = inverse ? -168 : -12
        let angle = pressed ? down : rest
        ZStack {
            if showSwitch {
                // the switch the arm pushes
                RoundedRectangle(cornerRadius: s * 0.03, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .frame(width: s * 0.26, height: s * 0.1)
                    .overlay(
                        RoundedRectangle(cornerRadius: s * 0.02, style: .continuous)
                            .fill(pressed ? tint : Color.white.opacity(0.25))
                            .frame(width: s * 0.1, height: s * 0.06)
                            .offset(x: pressed ? s * 0.05 : -s * 0.05)
                    )
                    .position(x: s * 0.66, y: inverse ? s * 0.06 : s * 0.94)
            }
            // arm
            Capsule()
                .fill(LinearGradient(colors: [tint, tint.opacity(0.7)], startPoint: .top, endPoint: .bottom))
                .frame(width: s * 0.1, height: armL)
                .shadow(color: tint.opacity(0.5), radius: s * 0.05)
                .rotationEffect(.degrees(angle), anchor: .top)
                .position(x: pivot.x, y: pivot.y + armL / 2)
            // body
            RoundedRectangle(cornerRadius: bodyW * 0.28, style: .continuous)
                .fill(LinearGradient(colors: [Color(white: 0.98), Color(white: 0.78)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: bodyW, height: bodyW)
                .overlay(
                    RoundedRectangle(cornerRadius: bodyW * 0.2, style: .continuous)
                        .fill(Color(white: 0.1))
                        .padding(bodyW * 0.16)
                        .overlay(Image(systemName: "power").font(.system(size: bodyW * 0.28, weight: .bold))
                            .foregroundStyle(pressed ? tint : Color.white.opacity(0.35)))
                )
                .shadow(color: .black.opacity(0.4), radius: s * 0.06, y: s * 0.03)
                .position(x: s * 0.36, y: s * 0.5)
        }
        .frame(width: s, height: s)
        .animation(.spring(response: 0.38, dampingFraction: 0.58), value: pressed)
        .animation(.spring(response: 0.5, dampingFraction: 0.8), value: inverse)
    }
}
