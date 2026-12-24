import ActivityKit
import SwiftUI
import WidgetKit

struct DownloadLiveActivity: Widget {
  var body: some WidgetConfiguration {
    ActivityConfiguration(for: DownloadActivity.self) { context in
      VStack(alignment: .leading, spacing: 8) {
        Label(context.state.title, systemImage: "arrow.down.circle.fill").font(.headline).lineLimit(1)
        ProgressView(value: context.state.fraction).tint(.orange)
        Text(detail(context.state)).font(.caption).foregroundStyle(.secondary)
      }.padding()
    } dynamicIsland: { context in
      DynamicIsland {
        DynamicIslandExpandedRegion(.bottom) {
          VStack(alignment: .leading) {
            Text(context.state.title).font(.headline).lineLimit(1)
            ProgressView(value: context.state.fraction).tint(.orange)
            Text(detail(context.state)).font(.caption).foregroundStyle(.secondary)
          }
        }
      } compactLeading: {
        Image(systemName: "arrow.down.circle.fill").foregroundStyle(.orange)
      } compactTrailing: {
        Text(context.state.fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
      } minimal: {
        ProgressView(value: context.state.fraction).progressViewStyle(.circular).tint(.orange)
      }
    }
  }

  private func detail(_ state: DownloadActivity.ContentState) -> String {
    let percent = state.fraction.formatted(.percent.precision(.fractionLength(0)))
    return state.waiting > 0 ? "\(percent) · \(state.waiting) more" : percent
  }
}
