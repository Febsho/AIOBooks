import AppIntents
import Observation

@MainActor @Observable final class BookShortcutRequest {
  static let shared = BookShortcutRequest()
  enum Action { case continueListening, random }
  var action: Action?
}

struct ContinueListeningIntent: AppIntent {
  static let title: LocalizedStringResource = "Continue listening"
  static let openAppWhenRun = true

  @MainActor func perform() async throws -> some IntentResult {
    BookShortcutRequest.shared.action = .continueListening
    return .result()
  }
}

struct SurpriseMeIntent: AppIntent {
  static let title: LocalizedStringResource = "Surprise me"
  static let openAppWhenRun = true

  @MainActor func perform() async throws -> some IntentResult {
    BookShortcutRequest.shared.action = .random
    return .result()
  }
}

struct BookShortcuts: AppShortcutsProvider {
  static var appShortcuts: [AppShortcut] {
    AppShortcut(intent: ContinueListeningIntent(),
                phrases: ["Continue listening in \(.applicationName)"],
                shortTitle: "Continue listening", systemImageName: "headphones")
    AppShortcut(intent: SurpriseMeIntent(),
                phrases: ["Surprise me in \(.applicationName)"],
                shortTitle: "Surprise me", systemImageName: "die.face.5")
  }
}
