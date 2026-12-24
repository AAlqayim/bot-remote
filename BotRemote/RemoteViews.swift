import SwiftUI

/// Away-from-home control through a Windows PC.
struct RemoteAccessView: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var pc = PCLink.shared
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var busy = false
    @State private var failure: String?
    @State private var confirmOff = false

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 20) {
                        FlowDiagram(active: pc.health == .online)
                        if pc.isPaired { paired } else { setup }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 30).padding(.top, 6)
                }
            }
            .navigationTitle("Control from anywhere")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
            .confirmationDialog("Unpair from your PC?", isPresented: $confirmOff, titleVisibility: .visible) {
                Button("Unpair", role: .destructive) { pc.unpair() }
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: pc.isPaired)
        .onAppear { if pc.isPaired { attempt { try await pc.ping() } } }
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
            Text("A small app on your Windows PC passes your taps to the Bot. The PC needs Bluetooth and has to be within range of the Bot.")
                .font(.system(size: 14)).foregroundStyle(Theme.textSecondary)
            Card(padding: 16) {
                step(1, "On the PC, open the download page below and run BotRemoteHelper.exe.")
                step(2, "Wait until it says Online and lists your Bot.")
                step(3, "Type the code it shows here.")
                CopyLinkRow(title: "Download page", subtitle: "Open it on the PC", symbol: "arrow.down.circle.fill", link: PCLink.download)
                    .padding(.horizontal, -14).padding(.bottom, -14)
            }
            Card(padding: 14) {
                TextField("XXXX-XXXX-XXXX-XXXX", text: $code)
                    .font(.system(size: 19, weight: .semibold, design: .monospaced))
                    .multilineTextAlignment(.center)
                    .textInputAutocapitalization(.characters).autocorrectionDisabled()
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.3)))
                    .onChange(of: code) { _, v in
                        let c = String(v.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(16))
                        let shown = stride(from: 0, to: c.count, by: 4).map { String(c.dropFirst($0).prefix(4)) }.joined(separator: "-")
                        if shown != v { code = shown }
                    }
                if let f = failure { problem(f).padding(.top, 10) }
                let ready = code.count == 19 && !busy
                Button { attempt { try await pc.pair(code: code); code = "" } } label: { Text(busy ? "Pairing…" : "Pair") }
                    .buttonStyle(PrimaryButtonStyle(enabled: ready)).disabled(!ready).padding(.top, 14)
            }
        }
    }

    private var paired: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let f = failure { problem(f) }
            SectionHeader(title: "Bots your PC can reach")
            Card {
                if pc.bots.isEmpty {
                    Text(busy ? "Checking…" : "None right now. Move the PC closer, or close the SwitchBot app.")
                        .font(.system(size: 14)).foregroundStyle(Theme.textSecondary).padding(14)
                }
                ForEach(Array(pc.bots.enumerated()), id: \.element.id) { i, b in
                    if i > 0 { RowDivider() }
                    let linked = store.devices.first { $0.pcBotID == b.id }
                    HStack(spacing: 12) {
                        IconBadge(symbol: linked?.symbol ?? "switch.2")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(linked?.name ?? "Bot \(b.id.suffix(5))").font(.system(size: 16, weight: .medium))
                            HStack(spacing: 8) { BatteryView(level: b.battery); SignalBars(rssi: b.rssi) }
                                .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                        }
                        Spacer()
                        if linked != nil { Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accent) } else {
                            Menu("Link") {
                                ForEach(store.devices) { d in
                                    Button(d.name) { var x = d; x.pcBotID = b.id; store.update(x); Haptic.success() }
                                }
                            }
                            .font(.system(size: 14, weight: .semibold))
                        }
                    }
                    .padding(14)
                }
            }
            Card {
                Toggle(isOn: $pc.always) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Always use the PC").font(.system(size: 16, weight: .medium))
                        Text("Off: Bluetooth when you're near, the PC when you're away. Turn on to test it from home.")
                            .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                    }
                }
                .padding(14)
            }
            Button { attempt { try await pc.ping() } } label: { Text(busy ? "Checking…" : "Check again") }
                .buttonStyle(PrimaryButtonStyle(enabled: !busy)).disabled(busy)
            Button(role: .destructive) { confirmOff = true } label: {
                Text("Unpair").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.danger)
                    .frame(maxWidth: .infinity).frame(height: 48)
            }
        }
    }

    private func problem(_ t: String) -> some View {
        Label(t, systemImage: "exclamationmark.triangle.fill")
            .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.danger)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func step(_ n: Int, _ t: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(n)").font(Theme.rounded(12, .bold)).foregroundStyle(.black)
                .frame(width: 20, height: 20).background(Circle().fill(Theme.accent))
            Text(t).font(.system(size: 13)).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.bottom, 10)
    }
}

struct FlowDiagram: View {
    let active: Bool
    @State private var phase: CGFloat = 0

    var body: some View {
        HStack(spacing: 0) {
            node("iphone", "Your phone"); link
            node("lock.fill", "Encrypted"); link
            node("desktopcomputer", "PC at home"); link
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
