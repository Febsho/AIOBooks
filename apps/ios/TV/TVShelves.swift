import AIOBooksKit
import SwiftUI

/// The moving background that the settings choose.
struct TVCanvas: View {
  var overview = false
  @AppStorage("aio.tv.backdrop") private var style = "stars"
  @AppStorage("aio.tv.backdropEverywhere") private var everywhere = false
  @Environment(\.reducedMotion) private var reduce

  var body: some View {
    ZStack {
      LinearGradient(colors: [Color(red: 0.07, green: 0.07, blue: 0.1), .black], startPoint: .top, endPoint: .bottom)
      let chosen = BackdropStyle(rawValue: style) ?? .off
      if chosen != .off, overview || everywhere {
        Backdrop(style: chosen, moving: !reduce, accent: .orange)
      }
    }
    .ignoresSafeArea()
  }
}

struct TVRow<Content: View>: View {
  let title: String
  @ViewBuilder let content: Content

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      Text(title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
      ScrollView(.horizontal) {
        LazyHStack(alignment: .top, spacing: 40) { content }.padding(.vertical, 24)
      }
      .scrollIndicators(.hidden)
      .scrollClipDisabled()
    }
    .focusSection()
  }
}

struct TVItemCard: View {
  let item: LibraryItem
  var width: CGFloat = 240
  @Environment(TVStore.self) private var store

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Button { store.open(item) } label: {
        item.artwork().frame(width: width)
          .overlay(alignment: .bottom) {
            if let done = store.position(item.id)?.done, done > 0 {
              ProgressView(value: min(1, done)).tint(.orange).padding(14)
            }
          }
      }
      .buttonStyle(.card)
      .accessibilityLabel(item.title)
      Text(item.title).font(.caption).lineLimit(2).frame(width: width, alignment: .leading)
    }
  }
}

struct TVBookCard: View {
  let book: Book
  var width: CGFloat = 220
  var rank: Int? = nil

  var body: some View {
    HStack(alignment: .bottom, spacing: -24) {
      if let rank {
        Text("\(rank)").font(.system(size: 190, weight: .black, design: .rounded))
          .foregroundStyle(.white.opacity(0.28)).shadow(color: .black, radius: 4, x: 3)
          .fixedSize()
      }
      NavigationLink {
        TVDetailView(book: book)
      } label: {
        TVCover(path: book.cover, title: book.title, ratio: book.kind.tvRatio).frame(width: width)
      }
      .buttonStyle(.card)
      .accessibilityLabel((rank.map { "Number \($0): " } ?? "") + book.title)
    }
  }
}
