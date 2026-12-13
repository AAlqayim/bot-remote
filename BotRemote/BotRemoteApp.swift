import SwiftUI
import UIKit

@main
struct BotRemoteApp: App {
    @StateObject private var bot = BotController.shared
    @Environment(\.scenePhase) private var phase
    init() { SilentMode.apply() }
    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(bot)
                .onOpenURL { url in LinkRunner.shared.handle(url) }
                .onChange(of: phase) { _, p in if p != .inactive { SilentMode.apply() } }
        }
    }
}

/// Handles botremote://on | off | toggle | press.
/// Used when the app runs inside LiveContainer, where App Intents can't register.
final class LinkRunner: ObservableObject {
    static let shared = LinkRunner()
    @Published var message: String?
    @Published var running = false

    func handle(_ url: URL) {
        guard url.scheme == "botremote" else { return }
        let action = (url.host ?? url.path.replacingOccurrences(of: "/", with: "")).lowercased()
        let stay = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.contains(where: { $0.name == "stay" }) ?? false
        DispatchQueue.main.async { self.running = true; self.message = "Sending…" }
        Task {
            do {
                await show(try await BotActions.run(action))
                await Self.haptic(.success)
                if !stay {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    await Self.goHome()
                }
            } catch {
                await show(error.localizedDescription)
                await Self.haptic(.error)
            }
            await done()
        }
    }

    @MainActor private func show(_ m: String) { message = m }
    @MainActor private func done() { running = false }
    @MainActor static func haptic(_ t: UINotificationFeedbackGenerator.FeedbackType) {
        UINotificationFeedbackGenerator().notificationOccurred(t)
    }

    /// Sends the app (and LiveContainer with it) to the background, like pressing Home.
    @MainActor static func goHome() {
        UIControl().sendAction(NSSelectorFromString("suspend"), to: UIApplication.shared, for: nil)
    }
}

struct ContentView: View {
    @EnvironmentObject var bot: BotController
    @ObservedObject private var links = LinkRunner.shared
    @ObservedObject private var keep = KeepAlive.shared
    @ObservedObject private var server = LocalServer.shared
    @State private var silent = SilentMode.enabled
    @State private var status = ""
    @State private var busy = false
    @State private var copied: String?

    var body: some View {
        NavigationStack {
            List {
                if let m = links.message {
                    Section {
                        HStack {
                            if links.running { ProgressView() }
                            Text(m).font(.headline)
                        }
                    }
                }

                if bot.savedID != nil {
                    Section("Control") {
                        HStack(spacing: 12) {
                            controlButton("On", "power.circle.fill", .green) { try await bot.send(.on) }
                            controlButton("Off", "power.circle", .red) { try await bot.send(.off) }
                        }
                        .buttonStyle(.borderless)
                        Text("Last set: \(bot.lastState ? "On" : "Off")")
                            .font(.footnote).foregroundStyle(.secondary)
                        if !status.isEmpty { Text(status).font(.footnote) }
                    }
                }

                Section {
                    Button(bot.scanning ? "Scanning…" : "Scan for Bots") { bot.startScan() }
                        .disabled(bot.scanning)
                    ForEach(bot.found) { f in
                        Button {
                            bot.save(f.id); bot.stopScan(); status = "Saved. Try On/Off."
                        } label: {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(f.name)
                                    Text("\(String(f.id.uuidString.prefix(8)))…  signal \(f.rssi)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if bot.savedID == f.id { Image(systemName: "checkmark") }
                            }
                        }
                    }
                    if bot.savedID != nil {
                        Button("Forget saved Bot", role: .destructive) { bot.forget() }
                    }
                } header: { Text("Setup") } footer: {
                    Text("Stand next to your Bot and close the SwitchBot app first (the Bot only accepts one connection). The strongest signal is listed first.")
                }

                Section {
                    Toggle("Silent mode", isOn: $silent)
                        .onChange(of: silent) { _, v in SilentMode.enabled = v; SilentMode.apply() }
                    HStack {
                        Circle().fill(keep.running && server.listening ? .green : .orange).frame(width: 10, height: 10)
                        Text(keep.running && server.listening ? "Ready in background" :
                             (silent ? "Starting…" : "Off")).font(.footnote)
                    }
                    copyRow("Toggle", SilentMode.url("toggle"), id: "s-toggle")
                    copyRow("On", SilentMode.url("on"), id: "s-on")
                    copyRow("Off", SilentMode.url("off"), id: "s-off")
                } header: { Text("Silent buttons (recommended)") } footer: {
                    Text("While Bot Remote is alive in the background it plays silent audio (mixes with your music) and listens on this phone only. In Shortcuts: new shortcut → “Get Contents of URL” → paste a link above. Add that shortcut to Control Center. Nothing opens when you tap it.\n\nIf it says it can't connect, Bot Remote was closed (reboot, swiping it away, or opening another app in LiveContainer). Run one of the LiveContainer links below once and it's back.")
                }

                Section {
                    linkRow("Toggle", "toggle")
                    linkRow("On", "on")
                    linkRow("Off", "off")
                } header: { Text("Fallback links (opens LiveContainer briefly)") } footer: {
                    Text("Tap a row to copy its link. In Shortcuts, make a new shortcut with LiveContainer's “Launch App” action (or “Open URLs”) and paste the link. Then add that shortcut to Control Center: Add a Control → Shortcut. Running it opens Bot Remote for a moment, switches the Bot, and goes back to the Home Screen.\n\nLiveContainer folder name detected: \(Self.lcBundleName)")
                }
            }
            .navigationTitle("Bot Remote")
        }
    }

    /// The name LiveContainer uses for this app's folder (its "bundle-name").
    static var lcBundleName: String { Bundle.main.bundleURL.lastPathComponent }

    static func lcLink(_ action: String) -> String {
        var safe = CharacterSet.alphanumerics
        safe.insert(charactersIn: "-._~")
        let inner = Data("botremote://\(action)".utf8).base64EncodedString()
            .addingPercentEncoding(withAllowedCharacters: safe) ?? ""
        let name = lcBundleName.addingPercentEncoding(withAllowedCharacters: safe) ?? lcBundleName
        return "livecontainer://livecontainer-launch?bundle-name=\(name)&open-url=\(inner)"
    }

    private func linkRow(_ title: String, _ action: String) -> some View {
        copyRow(title, Self.lcLink(action), id: "lc-" + action)
    }

    private func copyRow(_ title: String, _ link: String, id: String) -> some View {
        Button {
            UIPasteboard.general.string = link
            copied = id
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(title)
                    Spacer()
                    Text(copied == id ? "Copied" : "Copy").foregroundStyle(.tint)
                }
                Text(link).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .buttonStyle(.plain)
    }

    private func controlButton(_ title: String, _ icon: String, _ color: Color,
                               _ action: @escaping () async throws -> Void) -> some View {
        Button {
            busy = true; status = "Sending…"
            Task {
                do { try await action(); status = "Done" }
                catch { status = error.localizedDescription }
                busy = false
            }
        } label: {
            Label(title, systemImage: icon)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(color.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(color)
        }
        .disabled(busy)
    }
}
