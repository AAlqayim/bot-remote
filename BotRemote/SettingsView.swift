import SwiftUI
import UIKit

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject var bot: BotController
    @ObservedObject private var model = RemoteModel.shared
    @State private var copied: String?
    @State private var showSetup = false
    @State private var confirmForget = false

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "2.0"
    }

    var body: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: 26) {
                    section("Device") {
                        Card {
                            HStack(spacing: 12) {
                                IconBadge(symbol: "tag.fill")
                                Text("Name").font(.system(size: 16, weight: .medium))
                                Spacer()
                                TextField("My Bot", text: $model.name)
                                    .multilineTextAlignment(.trailing)
                                    .foregroundStyle(Theme.textSecondary)
                                    .submitLabel(.done)
                            }
                            .padding(14)
                            divider
                            row("Change Bot", symbol: "arrow.triangle.2.circlepath") { showSetup = true }
                            divider
                            row("Forget Bot", symbol: "trash.fill", tint: Theme.danger) { confirmForget = true }
                        }
                    }

                    section("Quick actions",
                            footer: "Tap to copy a link. In Shortcuts, add LiveContainer's “Launch App” action and paste it, then add the shortcut to Control Center (Add a Control → Shortcut). It opens Bot Remote for a moment, switches the Bot and returns to where you were.") {
                        Card {
                            linkRow("Toggle", subtitle: "Flip between on and off", symbol: "power", action: "toggle")
                            divider
                            linkRow("Turn on", subtitle: "Always switches on", symbol: "bolt.fill", action: "on")
                            divider
                            linkRow("Turn off", subtitle: "Always switches off", symbol: "moon.fill", action: "off")
                        }
                    }

                    section("About") {
                        Card {
                            HStack {
                                Text("Version").font(.system(size: 16, weight: .medium))
                                Spacer()
                                Text(version).foregroundStyle(Theme.textSecondary)
                            }
                            .padding(16)
                            divider
                            HStack(alignment: .top, spacing: 12) {
                                IconBadge(symbol: "lock.shield.fill")
                                Text("Talks to your Bot directly over Bluetooth. No hub, no account, no cloud.")
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.textSecondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .padding(14)
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
            }
            .background(AppBackground())
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
            .confirmationDialog("Forget this Bot?", isPresented: $confirmForget, titleVisibility: .visible) {
                Button("Forget Bot", role: .destructive) {
                    Haptics.heavy()
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { bot.forget() }
                }
            } message: {
                Text("You'll need to scan for it again to use it.")
            }
            .sheet(isPresented: $showSetup) {
                ZStack {
                    AppBackground()
                    SetupView { showSetup = false }
                }
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(32)
            }
        }
    }

    // MARK: Pieces

    private var divider: some View {
        Rectangle().fill(Theme.stroke).frame(height: 1).padding(.leading, 60)
    }

    private func section<C: View>(_ title: String, footer: String? = nil,
                                  @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title.uppercased())
                .font(.system(size: 12, weight: .semibold))
                .tracking(1.6)
                .foregroundStyle(Theme.textTertiary)
                .padding(.leading, 6)
            content()
            if let footer {
                Text(footer)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textTertiary)
                    .padding(.horizontal, 6)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func row(_ title: String, symbol: String, tint: Color = Theme.accent,
                     action: @escaping () -> Void) -> some View {
        Button {
            Haptics.select()
            action()
        } label: {
            HStack(spacing: 12) {
                IconBadge(symbol: symbol, tint: tint)
                Text(title)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(tint == Theme.danger ? Theme.danger : .white)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.textTertiary)
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.98))
    }

    private func linkRow(_ title: String, subtitle: String, symbol: String, action: String) -> some View {
        let isCopied = copied == action
        return Button {
            UIPasteboard.general.string = LinkRunner.lcLink(action)
            Haptics.success()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.7)) { copied = action }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                if copied == action { withAnimation(.easeInOut) { copied = nil } }
            }
        } label: {
            HStack(spacing: 12) {
                IconBadge(symbol: symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16, weight: .medium)).foregroundStyle(.white)
                    Text(subtitle).font(.system(size: 13)).foregroundStyle(Theme.textTertiary)
                }
                Spacer()
                HStack(spacing: 5) {
                    Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                        .contentTransition(.symbolEffect(.replace))
                    Text(isCopied ? "Copied" : "Copy")
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isCopied ? .black : Theme.accent)
                .padding(.horizontal, 11).padding(.vertical, 7)
                .background(Capsule().fill(isCopied ? Theme.accent : Theme.accent.opacity(0.14)))
            }
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle(scale: 0.98))
    }
}
