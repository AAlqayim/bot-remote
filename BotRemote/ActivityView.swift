import SwiftUI
import Charts

struct ActivityView: View {
    @EnvironmentObject var store: Store
    @State private var filter: UUID? = nil
    @State private var confirmClear = false
    @State private var appeared = false

    private var entries: [LogEntry] {
        filter == nil ? store.history : store.history.filter { $0.deviceID == filter }
    }

    private var today: [LogEntry] {
        entries.filter { Calendar.current.isDateInToday($0.date) }
    }

    private var successRate: Int {
        guard !entries.isEmpty else { return 100 }
        return Int((Double(entries.filter(\.success).count) / Double(entries.count) * 100).rounded())
    }

    private var avgLatency: Int {
        let ok = entries.filter(\.success)
        guard !ok.isEmpty else { return 0 }
        return ok.map(\.latencyMs).reduce(0, +) / ok.count
    }

    private struct DayCount: Identifiable {
        let day: Date
        let ok: Int
        let failed: Int
        var id: Date { day }
    }

    private var week: [DayCount] {
        let cal = Calendar.current
        let start = cal.startOfDay(for: Date())
        return (0..<7).reversed().map { back in
            let day = cal.date(byAdding: .day, value: -back, to: start)!
            let items = entries.filter { cal.isDate($0.date, inSameDayAs: day) }
            return DayCount(day: day, ok: items.filter(\.success).count, failed: items.filter { !$0.success }.count)
        }
    }

    private struct DayGroup: Identifiable {
        let day: Date
        let items: [LogEntry]
        var id: Date { day }
    }

    private var grouped: [DayGroup] {
        let cal = Calendar.current
        let g = Dictionary(grouping: entries.prefix(150)) { cal.startOfDay(for: $0.date) }
        return g.keys.sorted(by: >).map { DayGroup(day: $0, items: g[$0]!.sorted { $0.date > $1.date }) }
    }

    var body: some View {
        ZStack {
            AppBackground()
            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 18, pinnedViews: []) {
                    HStack(alignment: .bottom) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("ACTIVITY").font(.system(size: 12, weight: .semibold)).tracking(2.2).foregroundStyle(Theme.textTertiary)
                            Text("History").font(Theme.rounded(30, .bold))
                        }
                        Spacer()
                        if !store.history.isEmpty {
                            Button { confirmClear = true } label: {
                                Image(systemName: "trash").font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(Theme.textSecondary)
                                    .frame(width: 42, height: 42).background(Circle().fill(Theme.surface))
                                    .overlay(Circle().stroke(Theme.stroke))
                            }
                            .buttonStyle(PressableStyle(scale: 0.9))
                        }
                    }
                    .padding(.top, 6)

                    if store.devices.count > 1 { filterBar }

                    stats
                    chart

                    if entries.isEmpty {
                        Card(padding: 24) {
                            VStack(spacing: 10) {
                                Image(systemName: "clock.arrow.circlepath").font(.system(size: 30)).foregroundStyle(Theme.accent)
                                Text("Nothing yet").font(Theme.rounded(18, .bold))
                                Text("Every action you send shows up here with how long it took.")
                                    .font(.system(size: 14)).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }

                    ForEach(grouped) { group in
                        let day = group.day, items = group.items
                        VStack(alignment: .leading, spacing: 10) {
                            SectionHeader(title: dayTitle(day), trailing: AnyView(
                                Text("\(items.count)").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textTertiary)))
                            Card {
                                ForEach(Array(items.enumerated()), id: \.element.id) { i, e in
                                    if i > 0 { RowDivider(inset: 62) }
                                    LogRow(entry: e)
                                }
                            }
                        }
                    }
                    TabBarSpacer()
                }
                .padding(.horizontal, 20)
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: filter)
        .onAppear { withAnimation(.spring(response: 0.8, dampingFraction: 0.8).delay(0.1)) { appeared = true } }
        .confirmationDialog("Clear all history?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear history", role: .destructive) { store.clearHistory() }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("All Bots", symbol: "square.grid.2x2.fill", selected: filter == nil) { filter = nil }
                ForEach(store.devices) { d in
                    chip(d.name, symbol: d.symbol, selected: filter == d.id) { filter = d.id }
                }
            }
        }
    }

    private func chip(_ t: String, symbol: String, selected: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptic.select(); action() } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                Text(t).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(selected ? .black : .white.opacity(0.85))
            .padding(.horizontal, 12).frame(height: 34)
            .background(Capsule().fill(selected ? AnyShapeStyle(Theme.gradient(Theme.palette(Theme.accentIndex))) : AnyShapeStyle(Theme.surface)))
        }
        .buttonStyle(PressableStyle())
    }

    private var stats: some View {
        HStack(spacing: 10) {
            StatTile(value: "\(today.count)", label: "Today", symbol: "sun.max.fill")
            StatTile(value: "\(successRate)%", label: "Success", symbol: "checkmark.seal.fill",
                     tint: successRate >= 90 ? Theme.accent : Theme.warning)
            StatTile(value: avgLatency == 0 ? "—" : "\(avgLatency)", unit: avgLatency == 0 ? nil : "ms", label: "Avg speed", symbol: "bolt.fill")
        }
    }

    private var chart: some View {
        Card(padding: 16) {
            HStack {
                Text("Last 7 days").font(.system(size: 15, weight: .semibold))
                Spacer()
                Text("\(week.reduce(0) { $0 + $1.ok + $1.failed }) actions")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.textTertiary)
            }
            Chart {
                ForEach(week) { d in
                    BarMark(x: .value("Day", d.day, unit: .day), y: .value("Actions", appeared ? d.ok : 0))
                        .foregroundStyle(Theme.gradient(Theme.palette(Theme.accentIndex)))
                        .cornerRadius(5)
                    BarMark(x: .value("Day", d.day, unit: .day), y: .value("Actions", appeared ? d.failed : 0))
                        .foregroundStyle(Theme.danger.opacity(0.8))
                        .cornerRadius(5)
                }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: .dateTime.weekday(.narrow), centered: true)
                        .foregroundStyle(Theme.textTertiary)
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine().foregroundStyle(Color.white.opacity(0.06))
                    AxisValueLabel().foregroundStyle(Theme.textTertiary)
                }
            }
            .frame(height: 150)
            .padding(.top, 12)
        }
    }

    private func dayTitle(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.weekday(.wide).day().month())
    }
}

struct StatTile: View {
    let value: String
    var unit: String? = nil
    let label: String
    let symbol: String
    var tint: Color = Theme.accent

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(tint)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(Theme.rounded(24, .bold)).contentTransition(.numericText())
                if let u = unit { Text(u).font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.textTertiary) }
            }
            Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textTertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.stroke))
    }
}

struct LogRow: View {
    let entry: LogEntry
    @EnvironmentObject var store: Store

    var body: some View {
        let dev = store.device(entry.deviceID)
        let pal = Theme.palette(dev?.colorIndex ?? 0)
        HStack(spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                IconBadge(symbol: entry.action.symbol, tint: entry.success ? pal.main : Theme.danger, size: 36)
                Circle().fill(entry.success ? pal.main : Theme.danger).frame(width: 10, height: 10)
                    .overlay(Circle().stroke(Theme.bgBottom, lineWidth: 2))
                    .offset(x: 3, y: 3)
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(entry.action.title).font(.system(size: 15, weight: .semibold))
                    Text("· \(dev?.name ?? entry.deviceName)").font(.system(size: 14)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                }
                if let d = entry.detail, !entry.success {
                    Text(d).font(.system(size: 12)).foregroundStyle(Theme.danger.opacity(0.9)).lineLimit(2)
                } else {
                    HStack(spacing: 6) {
                        Text(sourceLabel)
                        Text("·")
                        Text("\(entry.latencyMs) ms")
                    }
                    .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                }
            }
            Spacer()
            Text(entry.date.formatted(date: .omitted, time: .shortened))
                .font(.system(size: 12, weight: .medium)).foregroundStyle(Theme.textTertiary)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
    }

    private var sourceLabel: String {
        switch entry.source {
        case .app: return "In app"
        case .link: return "Shortcut link"
        case .routine: return "Routine"
        case .shortcut: return "Siri / Shortcuts"
        case .timer: return "Timer"
        case .away: return "Via Home Bridge"
        case .remote: return "Remote command"
        }
    }
}
