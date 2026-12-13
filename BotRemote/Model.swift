import SwiftUI
import UIKit

/// Shared command runner (links, UI).
enum BotActions {
    static func run(_ action: String) async throws -> String {
        switch action.lowercased() {
        case "on": try await BotController.shared.send(.on); return "Switched on"
        case "off": try await BotController.shared.send(.off); return "Switched off"
        case "press": try await BotController.shared.send(.press); return "Pressed"
        case "toggle":
            let on = try await BotController.shared.toggle()
            return on ? "Switched on" : "Switched off"
        default:
            throw BotError.writeFailed("unknown action '\(action)'")
        }
    }
}

@MainActor
final class RemoteModel: ObservableObject {
    static let shared = RemoteModel()

    enum Phase: Equatable {
        case idle, working, success(String), failure(String)
    }

    @Published var phase: Phase = .idle
    @Published var lastChanged: Date? = UserDefaults.standard.object(forKey: "lastChanged") as? Date
    @Published var name: String = UserDefaults.standard.string(forKey: "botName") ?? "My Bot" {
        didSet { UserDefaults.standard.set(name, forKey: "botName") }
    }

    var isWorking: Bool { phase == .working }
    private var resetTask: Task<Void, Never>?

    @discardableResult
    func run(_ action: String) async -> Bool {
        guard !isWorking else { return false }
        resetTask?.cancel()
        Haptics.tap()
        withAnimation(.snappy(duration: 0.25)) { phase = .working }
        do {
            let msg = try await BotActions.run(action)
            lastChanged = Date()
            UserDefaults.standard.set(lastChanged, forKey: "lastChanged")
            Haptics.success()
            withAnimation(.spring(response: 0.45, dampingFraction: 0.72)) { phase = .success(msg) }
            scheduleReset(after: 2.2)
            return true
        } catch {
            Haptics.error()
            withAnimation(.spring(response: 0.4, dampingFraction: 0.8)) {
                phase = .failure(error.localizedDescription)
            }
            scheduleReset(after: 5)
            return false
        }
    }

    private func scheduleReset(after seconds: Double) {
        resetTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.4)) { self?.phase = .idle }
        }
    }
}

/// Handles botremote://on | off | toggle | press (from LiveContainer launch links).
enum LinkRunner {
    static func handle(_ url: URL) {
        guard url.scheme == "botremote" else { return }
        let action = (url.host ?? url.path.replacingOccurrences(of: "/", with: "")).lowercased()
        let stay = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.contains(where: { $0.name == "stay" }) ?? false
        Task { @MainActor in
            // let the UI settle so the animation is visible
            try? await Task.sleep(nanoseconds: 150_000_000)
            let ok = await RemoteModel.shared.run(action)
            if ok && !stay {
                try? await Task.sleep(nanoseconds: 650_000_000)
                goHome()
            }
        }
    }

    /// Sends the app (and LiveContainer with it) to the background, like pressing Home.
    @MainActor static func goHome() {
        UIControl().sendAction(NSSelectorFromString("suspend"), to: UIApplication.shared, for: nil)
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
}
