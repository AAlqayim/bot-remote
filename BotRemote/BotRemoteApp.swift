import SwiftUI

@main
struct BotRemoteApp: App {
    @StateObject private var bot = BotController.shared
    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(bot)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
                .onOpenURL { LinkRunner.handle($0) }
        }
    }
}

struct RootView: View {
    @EnvironmentObject var bot: BotController
    var body: some View {
        ZStack {
            AppBackground(glow: bot.savedID != nil && bot.lastState)
            if bot.savedID == nil {
                SetupView()
                    .transition(.asymmetric(insertion: .opacity,
                                            removal: .opacity.combined(with: .scale(scale: 0.96))))
            } else {
                HomeView()
                    .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 1.04)),
                                            removal: .opacity))
            }
        }
        .animation(.spring(response: 0.55, dampingFraction: 0.85), value: bot.savedID)
    }
}
