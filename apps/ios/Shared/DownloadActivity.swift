import ActivityKit

/// The offline download on the Lock Screen and in the Dynamic Island.
struct DownloadActivity: ActivityAttributes {
  struct ContentState: Codable, Hashable {
    var title: String
    var fraction: Double
    var waiting: Int
  }
}
