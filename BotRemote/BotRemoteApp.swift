import SwiftUI

@main
struct BotRemoteApp: App {
    @StateObject private var bot = BotController.shared
    var body: some Scene {
        WindowGroup { ContentView().environmentObject(bot) }
    }
}

struct ContentView: View {
    @EnvironmentObject var bot: BotController
    @State private var status = ""
    @State private var busy = false

    var body: some View {
        NavigationStack {
            List {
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

                Section("Add to Control Center") {
                    Text("Swipe down Control Center → hold an empty spot → Add a Control → Shortcuts → pick “Toggle Bot”, “Bot On” or “Bot Off”. The same actions work on the Action Button, Lock Screen and with Siri.")
                        .font(.footnote)
                }
            }
            .navigationTitle("Bot Remote")
        }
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
