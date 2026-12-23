import SwiftUI

struct RoutinesView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var engine: Engine
    @State private var editing: Routine?

    var body: some View {
        ZStack {
            AppBackground()
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("ROUTINES").font(.system(size: 12, weight: .semibold)).tracking(2.2).foregroundStyle(Theme.textTertiary)
                            Text("Automate it").font(Theme.rounded(30, .bold))
                        }
                        Spacer()
                        Button {
                            Haptic.select()
                            editing = Routine(name: "", colorIndex: store.routines.count % Theme.palettes.count)
                        } label: {
                            Image(systemName: "plus").font(.system(size: 17, weight: .bold))
                                .foregroundStyle(.black)
                                .frame(width: 46, height: 46)
                                .background(Circle().fill(Theme.gradient(Theme.palette(Theme.accentIndex))))
                                .shadow(color: Theme.accent.opacity(0.4), radius: 12, y: 5)
                        }
                        .buttonStyle(PressableStyle(scale: 0.9))
                    }
                    .padding(.top, 6)

                    if let run = engine.routineRun, let r = store.routines.first(where: { $0.id == run.routineID }) {
                        RoutineBanner(run: run, routine: r) { engine.cancelRoutine() }
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    if store.routines.isEmpty {
                        emptyState
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                            ForEach(store.routines) { r in
                                RoutineCard(routine: r, running: engine.routineRun?.routineID == r.id) {
                                    engine.startRoutine(r)
                                } onEdit: {
                                    editing = r
                                }
                                .transition(.scale(scale: 0.9).combined(with: .opacity))
                            }
                        }
                    }

                    templates
                    TabBarSpacer()
                }
                .padding(.horizontal, 20)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: store.routines)
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: engine.routineRun)
        .onAppear {
            if DebugArgs.value("-sheet") == "editor" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { editing = store.routines.first }
            }
        }
        .sheet(item: $editing) { r in
            RoutineEditor(routine: r)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(32)
        }
    }

    private var emptyState: some View {
        Card(padding: 22) {
            VStack(spacing: 12) {
                Image(systemName: "sparkles").font(.system(size: 34, weight: .semibold)).foregroundStyle(Theme.accent)
                    .symbolEffect(.pulse)
                Text("No routines yet").font(Theme.rounded(20, .bold))
                Text("Chain actions across your Bots with waits in between, then trigger them from the app, Control Center or Siri.")
                    .font(.system(size: 14)).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var templates: some View {
        let d = store.selected?.id
        let items: [(String, String, Int, [RoutineStep])] = [
            ("Double press", "hand.tap.fill", 1, [.act(d, .press), .wait(0.6), .act(d, .press)]),
            ("Pulse 5 seconds", "waveform.path", 2, [.act(d, .on), .wait(5), .act(d, .off)]),
            ("Long press 10s", "hand.point.down.fill", 3, [.act(d, .hold)]),
            ("Everything off", "moon.stars.fill", 4, store.devices.map { .act($0.id, .off) }),
        ]
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Start from a template")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(items.indices, id: \.self) { idx in
                        let t = items[idx]
                        let pal = Theme.palette(t.2)
                        Button {
                            Haptic.select()
                            var steps = t.3
                            if t.0 == "Long press 10s" { steps = [RoutineStep(kind: .action, deviceID: d, action: .hold, seconds: 10)] }
                            editing = Routine(name: t.0, symbol: t.1, colorIndex: t.2, steps: steps)
                        } label: {
                            HStack(spacing: 10) {
                                IconBadge(symbol: t.1, tint: pal.main, size: 30)
                                Text(t.0).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                            }
                            .padding(.leading, 8).padding(.trailing, 14).frame(height: 46)
                            .background(Capsule().fill(Theme.surface))
                            .overlay(Capsule().stroke(Theme.stroke))
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
            }
        }
        .padding(.top, 6)
    }
}

struct RoutineCard: View {
    let routine: Routine
    let running: Bool
    let onRun: () -> Void
    let onEdit: () -> Void
    @EnvironmentObject var store: Store
    @EnvironmentObject var engine: Engine

    var body: some View {
        let pal = Theme.palette(routine.colorIndex)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                IconBadge(symbol: routine.symbol, tint: pal.main, size: 40, filled: true)
                Spacer()
                Button(action: onEdit) {
                    Image(systemName: "ellipsis").font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(width: 30, height: 30).background(Circle().fill(Theme.surface))
                }
                .buttonStyle(PressableStyle())
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(routine.name).font(Theme.rounded(17, .bold)).lineLimit(1)
                Text(summary).font(.system(size: 12)).foregroundStyle(Theme.textTertiary).lineLimit(2)
                    .frame(height: 30, alignment: .topLeading)
            }
            Button(action: onRun) {
                HStack(spacing: 6) {
                    if running {
                        ProgressView(value: engine.routineRun?.progress ?? 0)
                            .progressViewStyle(.circular).tint(.black).scaleEffect(0.7)
                        Text("Running")
                    } else {
                        Image(systemName: "play.fill")
                        Text("Run")
                    }
                }
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity).frame(height: 38)
                .background(Capsule().fill(Theme.gradient(pal)))
            }
            .buttonStyle(PressableStyle(scale: 0.95))
            .disabled(engine.routineRun != nil)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(LinearGradient(colors: [pal.main.opacity(0.14), Theme.surface], startPoint: .topLeading, endPoint: .bottomTrailing))
        )
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(running ? pal.main.opacity(0.6) : Theme.stroke, lineWidth: running ? 1.5 : 1))
        .scaleEffect(running ? 1.02 : 1)
        .contextMenu {
            Button { onRun() } label: { Label("Run", systemImage: "play.fill") }
            Button { onEdit() } label: { Label("Edit", systemImage: "pencil") }
            Button {
                UIPasteboard.general.string = Links.liveContainer(Links.inner(routine: routine))
                Haptic.success()
            } label: { Label("Copy shortcut link", systemImage: "link") }
            Button {
                var copy = routine; copy.id = UUID(); copy.name += " copy"; store.upsert(copy)
            } label: { Label("Duplicate", systemImage: "plus.square.on.square") }
            Button(role: .destructive) { store.routines.removeAll { $0.id == routine.id } } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private var summary: String {
        let acts = routine.steps.filter { $0.kind == .action }.count
        let names = Set(routine.steps.compactMap { store.device($0.deviceID)?.name })
        var s = "\(acts) action\(acts == 1 ? "" : "s")"
        if let first = names.first { s += names.count > 1 ? " · \(names.count) Bots" : " · \(first)" }
        s += " · ~\(Engine.fmt(routine.estimatedDuration.rounded()))"
        if routine.repeatCount > 1 { s += " · ×\(routine.repeatCount)" }
        return s
    }
}

// MARK: - Editor

struct RoutineEditor: View {
    @State var routine: Routine
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    private var isNew: Bool { !store.routines.contains { $0.id == routine.id } }

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        header
                        steps
                        options
                        if !isNew {
                            CopyLinkRow(title: "Shortcut link", subtitle: "Run from Control Center via LiveContainer",
                                        symbol: "link", link: Links.liveContainer(Links.inner(routine: routine)),
                                        tint: Theme.palette(routine.colorIndex).main)
                                .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.surface))
                            Button(role: .destructive) { confirmDelete = true } label: {
                                Text("Delete routine").font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.danger)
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
            .navigationTitle(isNew ? "New routine" : "Edit routine")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Save") {
                        if routine.name.trimmingCharacters(in: .whitespaces).isEmpty { routine.name = "Routine" }
                        store.upsert(routine)
                        Haptic.success()
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(routine.steps.isEmpty)
                }
            }
            .confirmationDialog("Delete \(routine.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    store.routines.removeAll { $0.id == routine.id }
                    dismiss()
                }
            }
        }
    }

    private var header: some View {
        let pal = Theme.palette(routine.colorIndex)
        return Card(padding: 14) {
            HStack(spacing: 12) {
                Menu {
                    ForEach(["sparkles", "film.fill", "cup.and.saucer.fill", "bed.double.fill", "sun.max.fill", "moon.stars.fill",
                             "hand.tap.fill", "waveform.path", "house.fill", "briefcase.fill", "gamecontroller.fill", "bolt.fill"], id: \.self) { s in
                        Button { routine.symbol = s } label: { Label(s, systemImage: s) }
                    }
                } label: {
                    IconBadge(symbol: routine.symbol, tint: pal.main, size: 52, filled: true)
                }
                TextField("Routine name", text: $routine.name)
                    .font(Theme.rounded(20, .bold))
            }
            ColorRow(selection: $routine.colorIndex).padding(.top, 10)
        }
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Steps")
            VStack(spacing: 0) {
                ForEach(Array(routine.steps.enumerated()), id: \.element.id) { i, step in
                    StepRow(step: binding(for: step), index: i + 1, last: i == routine.steps.count - 1,
                            onDelete: { withAnimation(.spring) { routine.steps.removeAll { $0.id == step.id } } },
                            onUp: i > 0 ? { withAnimation(.spring) { routine.steps.swapAt(i, i - 1) } } : nil)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            HStack(spacing: 10) {
                addButton("Add action", "plus.circle.fill") {
                    routine.steps.append(.act(store.selected?.id, .press))
                }
                addButton("Add wait", "hourglass") {
                    routine.steps.append(.wait(1))
                }
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: routine.steps)
    }

    private func addButton(_ t: String, _ s: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptic.select(); withAnimation(.spring) { action() } } label: {
            Label(t, systemImage: s)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.accent)
                .frame(maxWidth: .infinity).frame(height: 48)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.accent.opacity(0.1)))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.accent.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        }
        .buttonStyle(PressableStyle(scale: 0.97))
    }

    private var options: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Options")
            Card(padding: 14) {
                HStack(spacing: 12) {
                    IconBadge(symbol: "repeat")
                    Text("Repeat").font(.system(size: 16, weight: .medium))
                    Spacer()
                    Stepper("×\(routine.repeatCount)", value: $routine.repeatCount, in: 1...20)
                        .fixedSize().font(Theme.rounded(16, .semibold))
                }
                Text("Takes about \(Engine.fmt(routine.estimatedDuration.rounded())) to run.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textTertiary).padding(.top, 8)
            }
        }
    }

    private func binding(for step: RoutineStep) -> Binding<RoutineStep> {
        Binding(get: { routine.steps.first { $0.id == step.id } ?? step },
                set: { v in if let i = routine.steps.firstIndex(where: { $0.id == step.id }) { routine.steps[i] = v } })
    }
}

struct StepRow: View {
    @Binding var step: RoutineStep
    let index: Int
    let last: Bool
    let onDelete: () -> Void
    let onUp: (() -> Void)?
    @EnvironmentObject var store: Store

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 0) {
                ZStack {
                    Circle().fill(step.kind == .wait ? Theme.surfaceHigh : Theme.accent.opacity(0.18)).frame(width: 30, height: 30)
                    Text("\(index)").font(Theme.rounded(13, .bold)).foregroundStyle(step.kind == .wait ? .white : Theme.accent)
                }
                if !last { Rectangle().fill(Theme.stroke).frame(width: 2).frame(maxHeight: .infinity) }
            }
            VStack(alignment: .leading, spacing: 10) {
                if step.kind == .wait {
                    HStack {
                        Label("Wait", systemImage: "hourglass").font(.system(size: 15, weight: .semibold))
                        Spacer()
                        Stepper(Engine.fmt(step.seconds), value: $step.seconds, in: 0.5...600, step: step.seconds < 5 ? 0.5 : 5)
                            .fixedSize().font(Theme.rounded(15, .semibold))
                    }
                } else {
                    HStack(spacing: 8) {
                        Menu {
                            ForEach(store.devices) { d in
                                Button { step.deviceID = d.id } label: { Label(d.name, systemImage: d.symbol) }
                            }
                        } label: {
                            let d = store.device(step.deviceID)
                            HStack(spacing: 6) {
                                Image(systemName: d?.symbol ?? "questionmark")
                                Text(d?.name ?? "Pick a Bot").lineLimit(1)
                                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .bold))
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10).frame(height: 34)
                            .background(Capsule().fill(Theme.surfaceHigh))
                        }
                        Menu {
                            ForEach(BotAction.allCases) { a in
                                Button { step.action = a } label: { Label(a.title, systemImage: a.symbol) }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: step.action.symbol)
                                Text(step.action.title)
                                Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .bold))
                            }
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.accent)
                            .padding(.horizontal, 10).frame(height: 34)
                            .background(Capsule().fill(Theme.accent.opacity(0.14)))
                        }
                        Spacer(minLength: 0)
                    }
                    if step.action == .hold {
                        Stepper("Hold for \(Int(step.seconds))s", value: $step.seconds, in: 1...60, step: 1)
                            .font(.system(size: 14, weight: .medium))
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.stroke))
            .contextMenu {
                if let up = onUp { Button { up() } label: { Label("Move up", systemImage: "arrow.up") } }
                Button(role: .destructive) { onDelete() } label: { Label("Delete step", systemImage: "trash") }
            }
            .padding(.bottom, 10)
            VStack(spacing: 6) {
                Button(action: onDelete) {
                    Image(systemName: "minus.circle.fill").font(.system(size: 20)).foregroundStyle(Theme.danger.opacity(0.85))
                }
                if let up = onUp {
                    Button(action: up) {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 20)).foregroundStyle(Theme.textTertiary)
                    }
                }
            }
            .padding(.top, 10)
        }
    }
}
