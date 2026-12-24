import AIOBooksKit
import SwiftUI

struct Placeholder: View {
  let title: String
  let symbol: String
  @Environment(\.canvasColor) private var canvas
  init(_ title: String, _ symbol: String) {
    self.title = title
    self.symbol = symbol
  }
  var body: some View {
    ContentUnavailableView(title, systemImage: symbol).background(canvas).navigationTitle(title)
  }
}
struct LoadingView: View {
  var message = "Loading …"
  var body: some View { ProgressView(message).frame(maxWidth: .infinity, maxHeight: .infinity) }
}
struct ErrorView: View {
  let message: String
  let retry: () -> Void
  var body: some View {
    ContentUnavailableView {
      Label("Something went wrong", systemImage: "exclamationmark.triangle")
    } description: {
      Text(message)
    } actions: {
      Button("Retry", action: retry).buttonStyle(.glass)
    }
  }
}
extension View {
  func confirm(
    _ title: String, message: String, action: String, show: Binding<Bool>,
    role: ButtonRole? = .destructive, perform: @escaping () -> Void
  ) -> some View {
    confirmationDialog(title, isPresented: show, titleVisibility: .visible) {
      Button(action, role: role, action: perform)
      Button("Cancel", role: .cancel) {}
    } message: {
      Text(message)
    }
  }
}
struct RatingView: View {
  let rating: Rating?
  var body: some View {
    if let rating, let average = rating.average {
      ViewThatFits(in: .horizontal) {
        Text("\(Image(systemName: "star.fill")) \(average, specifier: "%.1f") / 5 · \(rating.count) · \(rating.provider)")
        Text("\(Image(systemName: "star.fill")) \(average, specifier: "%.1f") · \(rating.count.formatted(.number.notation(.compactName)))")
      }
      .font(.caption).lineLimit(1).accessibilityElement(children: .combine)
    } else {
      Text("No rating available").font(.caption).foregroundStyle(.secondary)
    }
  }
}
extension View {
  func quietCard() -> some View {
    background(.primary.opacity(0.045), in: .rect(cornerRadius: 20))
      .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.08)).allowsHitTesting(false) }
  }
}
