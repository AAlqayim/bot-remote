import SwiftUI

/// Away-from-home control through a SwitchBot hub.
struct RemoteAccessView: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var cloud = Cloud.shared
    @Environment(\.dismiss) private var dismiss
    @State private var token = ""
    @State private var secret = ""
    @State private var busy = false
    @State private var failure: String?
    @State private var confirmOff = false

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        FlowDiagram(active: cloud.isConnected && cloud.bots.contains { $0.hasHub })
                        if cloud.isConnected { connected } else { setup }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 30).padding(.top, 6)
                }
            }
            .navigationTitle("Control from anywhere")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
            .confirmationDialog("Disconnect your SwitchBot account?", isPresented: $confirmOff, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { cloud.disconnect() }
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: cloud.isConnected)
    }

    private func attempt(_ work: @escaping () async throws -> Void) {
        busy = true; failure = nil
        Task {
            do { try await work(); Haptic.success() } catch { failure = error.localizedDescription; Haptic.error() }
            busy = false
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Needs a SwitchBot hub at home, plugged in near your Bot. It stays on by itself, so no phone or tablet is involved.")
                .font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
            SectionHeader(title: "Get your token")
            Card(padding: 16) {
                step(1, "In the SwitchBot app, open Profile → Preferences → About.")
                step(2, "Tap App Version 10 times, then open Developer Options.")
                step(3, "Copy the token and the secret key into the boxes below.")
            }
            Card(padding: 14) {
                field("Token", $token)
                field("Secret key", $secret).padding(.top, 10)
                if let f = failure {
                    Label(f, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.danger).padding(.top, 10)
                }
                let ready = !token.isEmpty && !secret.isEmpty && !busy
                Button { attempt { try await cloud.connect(token: token, secret: secret); token = ""; secret = "" } } label: {
                    Text(busy ? "Connecting…" : "Connect")
                }
                .buttonStyle(PrimaryButtonStyle(enabled: ready)).disabled(!ready).padding(.top, 14)
            }
            Text("Both are saved on this phone only and sent only to SwitchBot.")
                .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
        }
    }

    private var connected: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !cloud.bots.contains(where: { $0.hasHub }) {
                note("Your account is connected, but no Bot is linked to a hub yet. Remote control starts once a SwitchBot hub is set up near the Bot.", Theme.warning)
            }
            if let f = failure ?? cloud.error { note(f, Theme.danger) }
            SectionHeader(title: "Bots in your account")
            Card {
                ForEach(Array(cloud.bots.enumerated()), id: \.element.id) { i, b in
                    if i > 0 { RowDivider() }
                    let linked = store.devices.first { $0.cloudID == b.id }
                    HStack(spacing: 12) {
                        IconBadge(symbol: linked?.symbol ?? "switch.2", tint: b.hasHub ? Theme.accent : Theme.textSecondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(b.name).font(.system(size: 16, weight: .medium))
                            Text(!b.hasHub ? "No hub" : linked.map { "Linked to \($0.name)" } ?? "Link it in the Bot's settings")
                                .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                        }
                        Spacer()
                        Image(systemName: b.hasHub && linked != nil ? "checkmark.circle.fill" : "circle.dashed")
                            .foregroundStyle(b.hasHub && linked != nil ? Theme.accent : Theme.textTertiary)
                    }
                    .padding(14)
                }
            }
            Card {
                Toggle(isOn: $cloud.always) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Always use the hub").font(.system(size: 16, weight: .medium))
                        Text("Off: Bluetooth when you're near, the hub when you're away.")
                            .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                    }
                }
                .padding(14)
            }
            Button { attempt { try await cloud.loadDevices() } } label: { Text(busy ? "Checking…" : "Check again") }
                .buttonStyle(PrimaryButtonStyle(enabled: !busy)).disabled(busy)
            Button(role: .destructive) { confirmOff = true } label: {
                Text("Disconnect").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.danger)
                    .frame(maxWidth: .infinity).frame(height: 48)
            }
        }
    }

    private func note(_ t: String, _ c: Color) -> some View {
        Text(t).font(.system(size: 13, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(c.opacity(0.14)))
    }

    private func step(_ n: Int, _ t: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)").font(Theme.rounded(12, .bold)).foregroundStyle(.black)
                .frame(width: 20, height: 20).background(Circle().fill(Theme.accent))
            Text(t).font(.system(size: 13)).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, n < 3 ? 10 : 0)
    }

    private func field(_ t: String, _ v: Binding<String>) -> some View {
        SecureField(t, text: v)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.3)))
    }
}

struct FlowDiagram: View {
    let active: Bool
    @State private var phase: CGFloat = 0

    var body: some View {
        HStack(spacing: 0) {
            node("iphone", "Your phone"); link
            node("cloud.fill", "SwitchBot"); link
            node("homepod.mini.fill", "Hub at home"); link
            node("switch.2", "Bot")
        }
        .padding(.vertical, 18).padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.stroke))
        .onAppear { withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { phase = 1 } }
    }

    private func node(_ s: String, _ t: String) -> some View {
        VStack(spacing: 6) {
            IconBadge(symbol: s, tint: active ? Theme.accent : Theme.textSecondary, size: 44)
            Text(t).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textTertiary).fixedSize()
        }
        .frame(width: 60)
    }

    private var link: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08)).frame(height: 3)
                Circle().fill(Theme.accent).frame(width: 7, height: 7)
                    .offset(x: (g.size.width - 7) * phase).opacity(active ? 1 : 0)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 44).padding(.bottom, 18)
    }
}
