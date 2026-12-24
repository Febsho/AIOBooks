import ActivityKit
import SwiftUI

/// Keeps one Live Activity in step with the running downloads. It moves while the app runs.
struct DownloadStatus: ViewModifier {
  @Environment(AppModel.self) private var model

  private var state: DownloadActivity.ContentState? {
    guard let first = model.fractions.keys.sorted().first else { return nil }
    let title = model.downloads.titles[first]?.item.title ?? "Downloading"
    let average = model.fractions.values.reduce(0, +) / Double(model.fractions.count)
    // Whole percents, so that the system is not asked to redraw all the time.
    return .init(title: title, fraction: (average * 100).rounded() / 100, waiting: model.fractions.count - 1)
  }

  func body(content: Content) -> some View {
    content.task(id: state) { await show(state) }
      .sensoryFeedback(.success, trigger: model.finishedDownloads)
  }

  private nonisolated func show(_ state: DownloadActivity.ContentState?) async {
    let running = Activity<DownloadActivity>.activities
    guard let state else {
      for activity in running { await activity.end(nil, dismissalPolicy: .immediate) }
      return
    }
    let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(600))
    if let activity = running.first {
      await activity.update(content)
    } else if ActivityAuthorizationInfo().areActivitiesEnabled {
      _ = try? Activity.request(attributes: DownloadActivity(), content: content)
    }
  }
}
