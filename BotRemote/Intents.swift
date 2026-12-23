import AppIntents
import Foundation

// These show up in Shortcuts when Bot Remote is installed directly (not inside LiveContainer).

private func storedDevices() -> [BotDevice] {
    guard let d = UserDefaults.standard.data(forKey: "devices.v3") else { return [] }
    return (try? JSONDecoder().decode([BotDevice].self, from: d)) ?? []
}

private func storedRoutines() -> [Routine] {
    guard let d = UserDefaults.standard.data(forKey: "routines.v3") else { return [] }
    return (try? JSONDecoder().decode([Routine].self, from: d)) ?? []
}

struct BotEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Bot"
    static var defaultQuery = BotQuery()
    var id: UUID
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct BotQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [BotEntity] {
        storedDevices().filter { identifiers.contains($0.id) }.map { BotEntity(id: $0.id, name: $0.name) }
    }
    func suggestedEntities() async throws -> [BotEntity] {
        storedDevices().map { BotEntity(id: $0.id, name: $0.name) }
    }
}

struct RoutineEntity: AppEntity {
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Routine"
    static var defaultQuery = RoutineQuery()
    var id: UUID
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct RoutineQuery: EntityQuery {
    func entities(for identifiers: [UUID]) async throws -> [RoutineEntity] {
        storedRoutines().filter { identifiers.contains($0.id) }.map { RoutineEntity(id: $0.id, name: $0.name) }
    }
    func suggestedEntities() async throws -> [RoutineEntity] {
        storedRoutines().map { RoutineEntity(id: $0.id, name: $0.name) }
    }
}

enum BotActionEnum: String, AppEnum {
    case toggle, on, off, press, hold, down, up
    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Action"
    static var caseDisplayRepresentations: [BotActionEnum: DisplayRepresentation] = [
        .toggle: "Toggle", .on: "Turn on", .off: "Turn off", .press: "Press",
        .hold: "Long press", .down: "Arm down", .up: "Arm up",
    ]
}

struct RunBotActionIntent: AppIntent {
    static var title: LocalizedStringResource = "Control Bot"
    static var description = IntentDescription("Sends an action to one of your Bots over Bluetooth.")
    static var openAppWhenRun = false

    @Parameter(title: "Bot") var bot: BotEntity
    @Parameter(title: "Action", default: .toggle) var action: BotActionEnum

    static var parameterSummary: some ParameterSummary { Summary("\(\.$action) \(\.$bot)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let a = BotAction(rawValue: action.rawValue) else { return .result() }
        let ok = await Engine.shared.perform(a, on: bot.id, source: .shortcut, quiet: true)
        if !ok { throw BotError.failed(Engine.errorText(Engine.shared.phase(bot.id))) }
        return .result()
    }
}

struct ToggleDefaultBotIntent: AppIntent {
    static var title: LocalizedStringResource = "Toggle Bot"
    static var description = IntentDescription("Toggles your selected Bot.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let d = Store.shared.selected else { throw BotError.failed("No Bot set up") }
        let ok = await Engine.shared.perform(.toggle, on: d.id, source: .shortcut, quiet: true)
        if !ok { throw BotError.failed(Engine.errorText(Engine.shared.phase(d.id))) }
        return .result()
    }
}

struct RunRoutineIntent: AppIntent {
    static var title: LocalizedStringResource = "Run Bot Routine"
    static var description = IntentDescription("Runs one of your Bot Remote routines.")
    static var openAppWhenRun = false

    @Parameter(title: "Routine") var routine: RoutineEntity

    @MainActor
    func perform() async throws -> some IntentResult {
        guard let r = Store.shared.routines.first(where: { $0.id == routine.id }) else {
            throw BotError.failed("Routine not found")
        }
        let ok = await Engine.shared.run(r, source: .shortcut)
        if !ok { throw BotError.failed("Routine stopped") }
        return .result()
    }
}

struct BotShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ToggleDefaultBotIntent(),
                    phrases: ["Toggle \(.applicationName)", "Flip the bot with \(.applicationName)"],
                    shortTitle: "Toggle Bot", systemImageName: "power")
        AppShortcut(intent: RunBotActionIntent(),
                    phrases: ["Control a bot with \(.applicationName)"],
                    shortTitle: "Control Bot", systemImageName: "switch.2")
        AppShortcut(intent: RunRoutineIntent(),
                    phrases: ["Run a routine in \(.applicationName)"],
                    shortTitle: "Run Routine", systemImageName: "sparkles")
    }
}
