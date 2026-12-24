import AIOBooksKit
import SwiftUI

struct AdaptiveLayout: Equatable, Sendable {
  var size: CGSize = .zero

  private static let wideWidth: CGFloat = 700
  static let readableWidth: CGFloat = 680
  static let pageWidth: CGFloat = 560
  var isWide: Bool { size.width >= Self.wideWidth }
  var showsSidebar: Bool { size.width >= 900 }
  var isLandscape: Bool { size.width > size.height }

  func coverWidth(_ width: CGFloat, maximum: CGFloat = 260) -> CGFloat {
    let scale = 1 + min(0.22, max(0, size.width - Self.wideWidth) / 1400)
    return min(width * scale, maximum)
  }

  func coverColumns(_ width: CGFloat, spacing: CGFloat = 16) -> [GridItem] {
    [GridItem(.adaptive(minimum: coverWidth(width)), spacing: spacing, alignment: .top)]
  }
}

extension EnvironmentValues {
  @Entry var adaptiveLayout = AdaptiveLayout()
}

private struct ViewportLayout: ViewModifier {
  @State private var layout = AdaptiveLayout()

  func body(content: Content) -> some View {
    content.environment(\.adaptiveLayout, layout)
      .onGeometryChange(for: AdaptiveLayout.self) { AdaptiveLayout(size: $0.size) } action: { layout = $0 }
  }
}

private struct ReadableContent: ViewModifier {
  @State private var margin: CGFloat = 0

  func body(content: Content) -> some View {
    content
      .safeAreaPadding(.horizontal, margin)
      .onGeometryChange(for: CGFloat.self) {
        max(0, ($0.size.width - AdaptiveLayout.readableWidth) / 2)
      } action: { margin = $0 }
  }
}

struct AdaptiveSheetSizing: PresentationSizing {
  let wide: Bool

  func proposedSize(for root: PresentationSizingRoot, context: PresentationSizingContext) -> ProposedViewSize {
    if wide { return PagePresentationSizing.page.proposedSize(for: root, context: context) }
    return AutomaticPresentationSizing.automatic.proposedSize(for: root, context: context)
  }
}

extension View {
  func tracksViewport() -> some View { modifier(ViewportLayout()) }
  func readableContent() -> some View { modifier(ReadableContent()) }
}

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
