import SwiftUI
import CoreImage.CIFilterBuiltins
import VisionKit

// MARK: - Remote access (Home Bridge) setup

struct RemoteAccessView: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var bridge = Bridge.shared
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var joinError = false
    @State private var showScanner = false
    @State private var showBridgeMode = false
    @State private var hostName = UIDevice.current.name
    @State private var pinging = false
    @State private var pingResult: Bool?
    @State private var copied = false
    @State private var confirmOff = false

    var body: some View {
        NavigationStack {
            ZStack {
                AppBackground()
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 22) {
                        FlowDiagram(active: bridge.isHost ? bridge.hostOnline : bridge.remoteFresh)
                            .padding(.top, 6)
                        switch bridge.role {
                        case .host where bridge.pairing != nil: hostSection
                        case .client where bridge.pairing != nil: clientSection
                        default: setupSection
                        }
                        irNote
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 30)
                }
            }
            .navigationTitle("Control from anywhere")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) } }
            .sheet(isPresented: $showScanner) {
                CodeScanner { s in
                    showScanner = false
                    code = s
                    joinError = !bridge.join(code: s)
                }
                .ignoresSafeArea()
            }
            .fullScreenCover(isPresented: $showBridgeMode) { BridgeModeView() }
            .confirmationDialog("Turn off remote access on this device?", isPresented: $confirmOff, titleVisibility: .visible) {
                Button("Turn off", role: .destructive) { bridge.turnOff() }
            } message: {
                Text(bridge.isHost ? "Phones paired with this bridge will stop working until you pair again." : "You can pair again with the bridge's code.")
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.85), value: bridge.role)
    }

    // MARK: Not set up

    private var setupSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Leave a spare iPhone or iPad at home near your Bots, running Bot Remote as a Home Bridge. Your phone then sends commands to it from anywhere, end-to-end encrypted. No hub, account or sign-up needed.")
                .font(.system(size: 14)).foregroundStyle(Theme.textSecondary)

            SectionHeader(title: "On this phone")
            Card(padding: 14) {
                Text("Paste the code from your Home Bridge, or scan its QR code.")
                    .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                TextField("BR1.…", text: $code, axis: .vertical)
                    .font(.system(size: 13, design: .monospaced))
                    .lineLimit(2...4)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.3)))
                    .padding(.vertical, 10)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if joinError {
                    Label("That code doesn't look right", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.danger).padding(.bottom, 8)
                }
                HStack(spacing: 10) {
                    Button {
                        if let s = UIPasteboard.general.string { code = s }
                        joinError = !bridge.join(code: code)
                        if !joinError { Haptic.success() } else { Haptic.error() }
                    } label: { Text(code.isEmpty ? "Paste & connect" : "Connect") }
                    .buttonStyle(PrimaryButtonStyle())
                    if DataScannerViewController.isSupported {
                        Button { showScanner = true } label: {
                            Image(systemName: "qrcode.viewfinder").font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 56, height: 56)
                                .background(Circle().fill(Theme.accent.opacity(0.14)))
                        }
                        .buttonStyle(PressableStyle())
                    }
                }
            }

            SectionHeader(title: "On the device at home").padding(.top, 8)
            Card(padding: 14) {
                HStack(spacing: 12) {
                    IconBadge(symbol: "ipad.and.iphone", size: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Use this device as Home Bridge").font(.system(size: 16, weight: .semibold))
                        Text("Add your Bots on it first, then keep it plugged in with Bot Remote open.")
                            .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                    }
                }
                TextField("Bridge name", text: $hostName)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.surface))
                    .padding(.vertical, 12)
                Button {
                    Haptic.success()
                    bridge.becomeHost(name: hostName)
                } label: { Text("Make this the Home Bridge") }
                .buttonStyle(PrimaryButtonStyle(enabled: !store.devices.isEmpty))
                .disabled(store.devices.isEmpty)
            }
        }
    }

    // MARK: Host

    private var hostSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            statusRow(title: bridge.pairing?.name ?? "Home Bridge",
                      subtitle: bridge.hostOnline ? "Online · waiting for commands" : "Connecting to the relay…",
                      on: bridge.hostOnline)

            Button { showBridgeMode = true } label: {
                Label("Open bridge mode", systemImage: "rectangle.inset.filled.and.person.filled")
            }
            .buttonStyle(PrimaryButtonStyle())

            SectionHeader(title: "Pair your phone").padding(.top, 6)
            Card(padding: 16) {
                if let p = bridge.pairing {
                    HStack {
                        Spacer()
                        QRCodeView(text: p.code)
                            .frame(width: 190, height: 190)
                            .padding(12)
                            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.white))
                        Spacer()
                    }
                    Text("Scan this with Bot Remote on your phone (Settings → Control from anywhere), or send it the code:")
                        .font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 12)
                    Button {
                        UIPasteboard.general.string = p.code
                        Haptic.success()
                        withAnimation(.spring) { copied = true }
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { withAnimation { copied = false } }
                    } label: {
                        Label(copied ? "Copied" : "Copy pairing code", systemImage: copied ? "checkmark" : "doc.on.doc")
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .padding(.top, 10)
                    Text("Anyone with this code can control your Bots. Only share it with your own devices.")
                        .font(.system(size: 11)).foregroundStyle(Theme.textTertiary).padding(.top, 8)
                }
            }
            offButton
        }
    }

    // MARK: Client

    private var clientSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            statusRow(title: bridge.remoteName ?? "Home Bridge",
                      subtitle: bridgeSubtitle, on: bridge.remoteFresh)

            HStack(spacing: 10) {
                Button {
                    pinging = true; pingResult = nil
                    Task {
                        let ok = await bridge.ping()
                        pinging = false; pingResult = ok
                        ok ? Haptic.success() : Haptic.error()
                    }
                } label: {
                    HStack {
                        if pinging { ProgressView().tint(.black) }
                        Text(pinging ? "Checking…" : "Check connection")
                    }
                }
                .buttonStyle(PrimaryButtonStyle(enabled: !pinging))
                .disabled(pinging)
            }
            if let r = pingResult {
                Label(r ? "The bridge answered" : "No answer. Make sure Bot Remote is open on the bridge.",
                      systemImage: r ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(r ? Theme.accent : Theme.warning)
            }

            Card {
                Toggle(isOn: $bridge.forceRemote) {
                    HStack(spacing: 12) {
                        IconBadge(symbol: "airplane")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Away mode").font(.system(size: 16, weight: .medium))
                            Text("Always go through the Home Bridge. When it's off, Bot Remote uses Bluetooth nearby and switches to the bridge when you're out of range.")
                                .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(14)
            }

            SectionHeader(title: "Bots at home").padding(.top, 6)
            if bridge.remoteDevices.isEmpty {
                Text("No Bots reported yet. Tap Check connection.").font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
            }
            Card {
                ForEach(Array(bridge.remoteDevices.enumerated()), id: \.element.id) { i, d in
                    if i > 0 { RowDivider() }
                    remoteRow(d)
                }
            }
            offButton
        }
    }

    private var bridgeSubtitle: String {
        guard let u = bridge.remoteUpdated else { return "Waiting for the first report…" }
        let ago = u.formatted(.relative(presentation: .named))
        return bridge.remoteFresh ? "Online · updated \(ago)" : "Last heard \(ago)"
    }

    private func remoteRow(_ d: BridgeDevice) -> some View {
        let pal = Theme.palette(d.colorIndex)
        let linked = store.devices.first { $0.bridgeID == d.id }
        return HStack(spacing: 12) {
            IconBadge(symbol: d.symbol, tint: pal.main, filled: true)
            VStack(alignment: .leading, spacing: 2) {
                Text(d.name).font(.system(size: 16, weight: .medium))
                HStack(spacing: 8) {
                    Text(d.isOn ? "On" : "Off").foregroundStyle(d.isOn ? pal.main : Theme.textTertiary)
                    if let b = d.battery { BatteryView(level: b) }
                    if let l = linked { Text("→ \(l.name)").lineLimit(1) }
                }
                .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
            }
            Spacer()
            if linked == nil {
                Button("Add") { Haptic.success(); bridge.addLocal(d) }
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 12).frame(height: 30)
                    .background(Capsule().fill(Theme.accent.opacity(0.14)))
                    .buttonStyle(PressableStyle())
            } else {
                Image(systemName: "link").foregroundStyle(pal.main)
            }
        }
        .padding(14)
    }

    // MARK: Pieces

    private func statusRow(title: String, subtitle: String, on: Bool) -> some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill((on ? Theme.accent : Theme.warning).opacity(0.15)).frame(width: 52, height: 52)
                Image(systemName: bridge.isHost ? "house.fill" : "antenna.radiowaves.left.and.right")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(on ? Theme.accent : Theme.warning)
                    .symbolEffect(.pulse, isActive: on)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(Theme.rounded(20, .bold)).lineLimit(1)
                Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke((on ? Theme.accent : Theme.warning).opacity(0.3)))
    }

    private var offButton: some View {
        Button(role: .destructive) { confirmOff = true } label: {
            Text(bridge.isHost ? "Stop being a Home Bridge" : "Unpair from Home Bridge")
                .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.danger)
                .frame(maxWidth: .infinity).frame(height: 50)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.danger.opacity(0.1)))
        }
        .buttonStyle(PressableStyle(scale: 0.98))
        .padding(.top, 8)
    }

    private var irNote: some View {
        Card(padding: 14) {
            HStack(alignment: .top, spacing: 12) {
                IconBadge(symbol: "info.circle.fill", tint: Theme.textSecondary)
                Text("Why not your IR hub? An infrared remote hub can only send infrared light, and the Bot only listens over Bluetooth, so they can't talk to each other. A spare phone or tablet running the bridge fills that gap.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// MARK: - Animated flow diagram: phone → encrypted relay → home bridge → Bot

struct FlowDiagram: View {
    let active: Bool
    @State private var phase: CGFloat = 0

    var body: some View {
        HStack(spacing: 0) {
            node("iphone", "Your phone")
            link
            node("lock.shield.fill", "Encrypted")
            link
            node("ipad.landscape", "Home bridge")
            link
            node("switch.2", "Bot", filled: true)
        }
        .padding(.vertical, 18).padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.surface))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Theme.stroke))
        .onAppear {
            withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { phase = 1 }
        }
    }

    private func node(_ s: String, _ t: String, filled: Bool = false) -> some View {
        VStack(spacing: 6) {
            IconBadge(symbol: s, tint: active ? Theme.accent : Theme.textSecondary, size: 44, filled: filled && active)
            Text(t).font(.system(size: 10, weight: .semibold)).foregroundStyle(Theme.textTertiary).lineLimit(1)
                .fixedSize()
        }
        .frame(width: 60)
    }

    private var link: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.08)).frame(height: 3)
                Circle().fill(active ? Theme.accent : Theme.textTertiary)
                    .frame(width: 7, height: 7)
                    .shadow(color: Theme.accent.opacity(active ? 0.8 : 0), radius: 4)
                    .offset(x: (g.size.width - 7) * phase)
                    .opacity(active ? 1 : 0.4)
            }
            .frame(maxHeight: .infinity)
        }
        .frame(height: 44)
        .padding(.bottom, 18)
    }
}

// MARK: - Bridge mode (keep this open on the device at home)

struct BridgeModeView: View {
    @EnvironmentObject var store: Store
    @ObservedObject private var bridge = Bridge.shared
    @Environment(\.dismiss) private var dismiss
    @State private var pulse = false
    @State private var dim = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            RadialGradient(colors: [Theme.accent.opacity(bridge.hostOnline ? 0.12 : 0.03), .clear], center: .center, startRadius: 10, endRadius: 500)
                .ignoresSafeArea()
            VStack(spacing: 22) {
                HStack {
                    Label(bridge.hostOnline ? "Online" : "Connecting…", systemImage: "circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(bridge.hostOnline ? Theme.accent : Theme.warning)
                        .labelStyle(DotLabelStyle())
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                            .frame(width: 36, height: 36).background(Circle().fill(Theme.surface))
                    }
                }
                .padding(.horizontal, 24).padding(.top, 10)

                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    VStack(spacing: 4) {
                        Text(ctx.date.formatted(date: .omitted, time: .shortened))
                            .font(.system(size: 68, weight: .thin, design: .rounded)).monospacedDigit()
                        Text(ctx.date.formatted(.dateTime.weekday(.wide).day().month(.wide)))
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.textSecondary)
                    }
                }

                ZStack {
                    ForEach(0..<3, id: \.self) { i in
                        Circle().stroke(Theme.accent.opacity(0.4), lineWidth: 1.2)
                            .frame(width: 140, height: 140)
                            .scaleEffect(pulse ? 1.6 : 0.6)
                            .opacity(bridge.hostOnline ? (pulse ? 0 : 0.8) : 0)
                            .animation(.easeOut(duration: 3).repeatForever(autoreverses: false).delay(Double(i)), value: pulse)
                    }
                    Circle().fill(Theme.accent.opacity(0.12)).frame(width: 96, height: 96)
                    Image(systemName: "house.fill").font(.system(size: 34, weight: .semibold)).foregroundStyle(Theme.accent)
                }
                .frame(height: 170)

                Text(bridge.pairing?.name ?? "Home Bridge").font(Theme.rounded(22, .bold))
                Text("Keep this screen open and the device plugged in.")
                    .font(.system(size: 13)).foregroundStyle(Theme.textTertiary)

                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(store.devices) { d in
                        let on = store.isOn(d.id)
                        let pal = Theme.palette(d.colorIndex)
                        HStack(spacing: 10) {
                            IconBadge(symbol: d.symbol, tint: pal.main, size: 32, filled: on)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(d.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                Text(on ? "On" : "Off").font(.system(size: 11)).foregroundStyle(on ? pal.main : Theme.textTertiary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
                    }
                }
                .padding(.horizontal, 24)

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(bridge.hostLog.prefix(4)) { item in
                        HStack(spacing: 8) {
                            Image(systemName: item.ok ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(item.ok ? Theme.accent : Theme.danger)
                            Text(item.text).font(.system(size: 13, weight: .medium))
                            Spacer()
                            Text(item.date.formatted(date: .omitted, time: .shortened)).font(.system(size: 12)).foregroundStyle(Theme.textTertiary)
                        }
                        .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 28)
                Spacer()
            }
            .opacity(dim ? 0.35 : 1)
        }
        .preferredColorScheme(.dark)
        .onTapGesture { withAnimation(.easeInOut(duration: 0.6)) { dim = false } }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            pulse = true
            BLEManager.shared.startScan()
            DispatchQueue.main.asyncAfter(deadline: .now() + 60) { withAnimation(.easeInOut(duration: 2)) { dim = true } }
        }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }
}

struct DotLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon.font(.system(size: 7))
            configuration.title
        }
    }
}

// MARK: - QR code

struct QRCodeView: View {
    let text: String
    var body: some View {
        if let img = Self.make(text) {
            Image(uiImage: img).interpolation(.none).resizable().scaledToFit()
        } else {
            Color.white
        }
    }

    static func make(_ s: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(s.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

// MARK: - QR scanner

struct CodeScanner: UIViewControllerRepresentable {
    let onCode: (String) -> Void

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let vc = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                           qualityLevel: .balanced, isHighlightingEnabled: true)
        vc.delegate = context.coordinator
        try? vc.startScanning()
        return vc
    }

    func updateUIViewController(_ vc: DataScannerViewController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String) -> Void
        var done = false
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }
        func dataScanner(_ s: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !done else { return }
            for item in items {
                if case .barcode(let b) = item, let v = b.payloadStringValue, v.hasPrefix("BR1.") {
                    done = true
                    onCode(v)
                    return
                }
            }
        }
    }
}
