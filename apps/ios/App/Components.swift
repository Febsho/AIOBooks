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
struct Shelf<Data: RandomAccessCollection, ID: Hashable, Tile: View>: View {
  let title: String
  let items: Data
  let id: KeyPath<Data.Element, ID>
  var viewAll: (() -> Void)? = nil
  @ViewBuilder let tile: (Data.Element) -> Tile
  @Environment(\.reducedMotion) private var reduce
  var body: some View {
    VStack(alignment: .leading) {
      HStack {
        Text(title).font(.shelfHeading).accessibilityAddTraits(.isHeader)
        Spacer()
        if let viewAll { Button("View all · \(items.count)", action: viewAll).buttonStyle(.glass) }
      }.padding(.horizontal)
      ScrollView(.horizontal) {
        LazyHStack(alignment: .top, spacing: 16) {
          ForEach(items, id: id) { item in
            tile(item).scrollTransition(.interactive, axis: .horizontal) { [reduce] view, phase in
              view.scaleEffect(reduce || phase.isIdentity ? 1 : 0.94).opacity(
                reduce || phase.isIdentity ? 1 : 0.8)
            }
          }
        }.scrollTargetLayout()
      }.contentMargins(.horizontal, 16).scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned)
    }
  }
}

extension View {
  func quietCard() -> some View {
    background(.primary.opacity(0.045), in: .rect(cornerRadius: 20))
      .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(.primary.opacity(0.08)).allowsHitTesting(false) }
  }
}
