import AppIntents

struct ContinuePlaybackIntent: AudioPlaybackIntent {
  static let title: LocalizedStringResource = "Play or pause audiobook"
  static let description = IntentDescription("Control the audiobook shown in Continue Listening.")

  @Parameter(title: "Title identifier") var token: String
  @Parameter(title: "Pause playback") var pause: Bool

  init() {}
  init(token: String, pause: Bool) {
    self.token = token
    self.pause = pause
  }

  @MainActor func perform() async throws -> some IntentResult {
    #if !AIOBOOKS_WIDGET
    await WidgetPlaybackRequest.shared.perform(token: token, pause: pause)
    #endif
    return .result()
  }
}
