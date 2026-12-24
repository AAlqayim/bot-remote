import SwiftUI

@main
struct BotRemoteApp: App {
    @StateObject private var store = Store.shared
    @StateObject private var engine = Engine.shared
    @StateObject private var ble = BLEManager.shared
    @AppStorage("accentIndex") private var accentIndex = 0
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .id(accentIndex) // rebuild with the new accent colour
                .environmentObject(store)
                .environmentObject(engine)
                .environmentObject(ble)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onOpenURL { Links.handle($0) }
                .task { PCLink.shared.start() }
                .onChange(of: phase) { _, p in
                    if p == .active && AppSettings.liveStatus { ble.startScan() }
                    if p == .active { PCLink.shared.start() }
                    if p == .background { ble.stopScan() }
                }
        }
    }
}

enum AppTab: String, CaseIterable {
    case home, routines, activity, settings
    var title: String {
        switch self {
        case .home: return "Remote"
        case .routines: return "Routines"
        case .activity: return "Activity"
        case .settings: return "Settings"
        }
    }
    var symbol: String {
        switch self {
        case .home: return "power.circle.fill"
        case .routines: return "sparkles"
        case .activity: return "chart.bar.fill"
        case .settings: return "gearshape.fill"
        }
    }
}

struct RootView: View {
    @EnvironmentObject var store: Store
    @State private var tab: AppTab = {
        let a = ProcessInfo.processInfo.arguments
        if let i = a.firstIndex(of: "-tab"), i + 1 < a.count, let t = AppTab(rawValue: a[i + 1]) { return t }
        return .home
    }()

    var body: some View {
        ZStack(alignment: .bottom) {
            if store.devices.isEmpty {
                ZStack {
                    AppBackground()
                    SetupView(firstRun: true)
                }
                .transition(.opacity)
            } else {
                Group {
                    switch tab {
                    case .home: HomeView()
                    case .routines: RoutinesView()
                    case .activity: ActivityView()
                    case .settings: SettingsView()
                    }
                }
                .transition(.opacity)
                .id(tab)

                FloatingTabBar(selection: $tab)
                    .padding(.horizontal, 22)
                    .padding(.bottom, 4)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.22), value: tab)
        .animation(.spring(response: 0.55, dampingFraction: 0.85), value: store.devices.isEmpty)
    }
}

struct FloatingTabBar: View {
    @Binding var selection: AppTab
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 4) {
            ForEach(AppTab.allCases, id: \.self) { t in
                let on = selection == t
                Button {
                    guard selection != t else { return }
                    Haptic.select()
                    withAnimation(.spring(response: 0.38, dampingFraction: 0.8)) { selection = t }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: t.symbol)
                            .font(.system(size: 18, weight: .semibold))
                            .symbolEffect(.bounce, value: on)
                        Text(t.title).font(.system(size: 10, weight: .semibold))
                    }
                    .foregroundStyle(on ? Theme.accent : Theme.textSecondary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background {
                        if on {
                            Capsule().fill(Theme.accent.opacity(0.14))
                                .matchedGeometryEffect(id: "tab", in: ns)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(PressableStyle(scale: 0.92))
            }
        }
        .padding(6)
        .background(Capsule().fill(.ultraThinMaterial))
        .background(Capsule().fill(Color.black.opacity(0.35)))
        .overlay(Capsule().stroke(Theme.stroke, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 22, y: 10)
    }
}

/// Space so scroll content clears the floating tab bar.
struct TabBarSpacer: View {
    var body: some View { Color.clear.frame(height: 96) }
}
