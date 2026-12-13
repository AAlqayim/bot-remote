import AppIntents

struct TurnBotOnIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn Bot On"
    static var description = IntentDescription("Switches the SwitchBot Bot on over Bluetooth.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await BotController.shared.send(.on)
        return .result(dialog: "Bot on")
    }
}

struct TurnBotOffIntent: AppIntent {
    static var title: LocalizedStringResource = "Turn Bot Off"
    static var description = IntentDescription("Switches the SwitchBot Bot off over Bluetooth.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        try await BotController.shared.send(.off)
        return .result(dialog: "Bot off")
    }
}

struct ToggleBotIntent: AppIntent {
    static var title: LocalizedStringResource = "Toggle Bot"
    static var description = IntentDescription("Flips the Bot to the opposite of the last state this app set.")
    static var openAppWhenRun = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let on = try await BotController.shared.toggle()
        return .result(dialog: IntentDialog(stringLiteral: on ? "Bot on" : "Bot off"))
    }
}

struct BotShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ToggleBotIntent(),
                    phrases: ["Toggle \(.applicationName)", "Flip the bot with \(.applicationName)"],
                    shortTitle: "Toggle Bot", systemImageName: "power")
        AppShortcut(intent: TurnBotOnIntent(),
                    phrases: ["Turn on with \(.applicationName)", "\(.applicationName) on"],
                    shortTitle: "Bot On", systemImageName: "power.circle.fill")
        AppShortcut(intent: TurnBotOffIntent(),
                    phrases: ["Turn off with \(.applicationName)", "\(.applicationName) off"],
                    shortTitle: "Bot Off", systemImageName: "power.circle")
    }
}
