import AIOBooksKit
import SwiftUI

struct YearReviewView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.accent) private var accent
  @Environment(\.dismiss) private var dismiss
  @State private var artwork: URL?
  @State private var selection = ReviewCard.hours
  @State private var progress = 0.0
  @State private var held = false
  private static let order: [ReviewCard] = [.hours, .finished, .author, .streak, .rhythm, .summary]

  private enum ReviewCard: String, CaseIterable {
    case summary = "Overview", hours = "Hours", finished = "Finished", author = "Top author",
         streak = "Streak", rhythm = "Monthly rhythm"
  }

  var body: some View {
    let year = Calendar.current.component(.year, from: Date())
    let review = YearReviewSummary(history: model.activity, library: model.library,
                                   finished: model.saved.finishedThisYear().count, year: year)
    NavigationStack {
      // A story: one card at a time, tap right for the next, left to go back, hold to pause.
      VStack(spacing: 14) {
        let at = Self.order.firstIndex(of: selection) ?? 0
        HStack(spacing: 4) {
          ForEach(Self.order.indices, id: \.self) { index in
            Capsule().fill(.white.opacity(0.2)).frame(height: 3).overlay(alignment: .leading) {
              GeometryReader { bar in
                Capsule().fill(.white).frame(width: bar.size.width * (index < at ? 1 : index == at ? progress : 0))
              }
            }
          }
        }.accessibilityHidden(true)
        GeometryReader { area in
          card(review, selection: selection)
            .frame(width: area.size.width, height: area.size.height)
            .contentShape(Rectangle())
            .onTapGesture { point in step(point.x < area.size.width / 3 ? -1 : 1) }
            .onLongPressGesture(minimumDuration: 0.3, perform: {}, onPressingChanged: { held = $0 })
            .id(selection)
            .transition(.opacity.combined(with: .scale(scale: 0.97)))
        }
        .accessibilityAction(named: "Next card") { step(1) }
        .accessibilityAction(named: "Previous card") { step(-1) }
      }
      .padding().frame(maxWidth: 580).frame(maxWidth: .infinity)
      .task(id: [AnyHashable(selection), AnyHashable(held)]) {
        guard !held, selection != .summary else { return }
        while progress < 1 {
          do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
          progress = min(1, progress + 0.01)
        }
        step(1)
      }
      .navigationTitle("Year in review").navigationBarTitleDisplayMode(.inline)
        .toolbar {
          ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
          ToolbarItem(placement: .primaryAction) {
            if let artwork {
              ShareLink(item: artwork, preview: SharePreview("AIOBooks · \(String(year))")) {
                Label("Share year in review", systemImage: "square.and.arrow.up")
              }
            }
          }
        }
        .task(id: [AnyHashable(review), AnyHashable(selection)]) {
          let renderer = ImageRenderer(content: card(review, selection: selection).padding(25)
            .frame(width: 440).environment(\.colorScheme, .dark))
          renderer.scale = 2
          guard let data = renderer.uiImage?.pngData() else { return }
          let file = URL.temporaryDirectory.appending(path: "AIOBooks-\(year)-\(UUID().uuidString).png")
          do {
            try data.write(to: file)
            if let previous = artwork { try? FileManager.default.removeItem(at: previous) }
            artwork = file
          } catch { model.report(error) }
        }
    }
  }

  private func step(_ by: Int) {
    let at = Self.order.firstIndex(of: selection) ?? 0
    let next = min(max(at + by, 0), Self.order.count - 1)
    progress = 0
    withAnimation(.easeOut(duration: 0.3)) { selection = Self.order[next] }
  }

  private func card(_ review: YearReviewSummary, selection: ReviewCard) -> some View {
    VStack(alignment: .leading, spacing: 21) {
      Label("AIOBooks · \(String(review.year))", systemImage: "books.vertical").font(.headline).foregroundStyle(accent)
      Text(selection == .summary ? "Year in review" : selection.rawValue)
        .font(.system(.largeTitle, design: .serif, weight: .bold))
      let hours = (review.seconds / 3600).formatted(.number.precision(.fractionLength(1)))
      switch selection {
      case .summary:
        HStack(alignment: .top, spacing: 12) {
          metric("Hours", value: hours)
          metric("Finished", value: String(review.finished))
          metric("Best streak", value: "\(review.streak) " + (review.streak == 1 ? "day" : "days"))
        }
        metric("Top author", value: review.author ?? "—")
        Text("Monthly rhythm").font(.headline)
        rhythm(review)
      case .hours: headline(hours + " hours", symbol: "clock")
      case .finished: headline("\(review.finished) finished", symbol: "checkmark.circle.fill")
      case .author: headline(review.author ?? "No author data", symbol: "person.fill")
      case .streak: headline("\(review.streak) " + (review.streak == 1 ? "day" : "days"), symbol: "flame.fill")
      case .rhythm: rhythm(review)
      }
    }.padding(22).foregroundStyle(.white)
      .background(LinearGradient(colors: [Color(white: 0.17), Color(hue: 0.66, saturation: 0.42, brightness: 0.12)],
                                 startPoint: .topLeading, endPoint: .bottomTrailing), in: .rect(cornerRadius: 24))
  }

  private func headline(_ text: String, symbol: String) -> some View {
    Label(text, systemImage: symbol).font(.system(.title, design: .serif, weight: .semibold))
      .foregroundStyle(accent).frame(maxWidth: .infinity, minHeight: 116, alignment: .leading)
  }

  private func rhythm(_ review: YearReviewSummary) -> some View {
    HStack(alignment: .bottom, spacing: 6) {
      let peak = max(1, review.months.max() ?? 0)
      ForEach(review.months.indices, id: \.self) { index in
        let date = Calendar.current.date(from: DateComponents(year: review.year, month: index + 1, day: 1))
        let label = date?.formatted(.dateTime.month(.narrow)) ?? String(index + 1)
        VStack(spacing: 5) {
          RoundedRectangle(cornerRadius: 3).fill(accent.opacity(review.months[index] > 0 ? 1 : 0.18))
            .frame(height: max(3, 80 * review.months[index] / peak))
          Text(label).font(.caption2).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity)
          .accessibilityLabel((date?.formatted(.dateTime.month(.wide)) ?? label) + ", " + HomeText.duration(review.months[index]))
      }
    }
  }

  private func metric(_ title: String, value: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(title).font(.caption).foregroundStyle(.secondary)
      Text(value).font(.title3.bold()).minimumScaleFactor(0.75)
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
}

private struct YearReviewSummary: Hashable {
  let year: Int
  let finished: Int
  let months: [Double]
  let streak: Int
  let author: String?
  var seconds: Double { months.reduce(0, +) }

  init(history: ActivityHistory, library: [LibraryItem], finished: Int, year: Int) {
    self.year = year
    self.finished = finished
    let calendar = Calendar.current
    let authors = Dictionary(library.map { ($0.id, $0.author) }, uniquingKeysWith: { first, _ in first })
    let days = history.history(calendar: calendar).filter { calendar.component(.year, from: $0.date) == year }
    var monthly = Array(repeating: 0.0, count: 12)
    var ranked: [String: Double] = [:]
    var last: Date?
    var best = 0
    var run = 0
    for day in days.reversed() {
      monthly[calendar.component(.month, from: day.date) - 1] += day.totals.seconds
      run = last.flatMap { calendar.dateComponents([.day], from: $0, to: day.date).day } == 1 ? run + 1 : 1
      best = max(best, run)
      last = day.date
      for row in day.rows where row.entry.seconds > 0 {
        if let name = authors[row.id], !name.isEmpty { ranked[name, default: 0] += row.entry.seconds }
      }
    }
    months = monthly
    streak = best
    author = ranked.sorted { ($0.value, $0.key) > ($1.value, $1.key) }.first?.key
  }
}
