import SwiftUI
import WidgetKit

private typealias Book = ContinueSnapshot

private typealias Selection = WidgetSelection

private extension WidgetSelection {
  var description: String {
    switch self {
    case .latest: "Pick up where you left off."
    case .listening: "Resume your latest audiobook."
    case .reading: "Return to your latest e-book."
    case .comics: "Return to your latest comic or manga."
    case .shelf: "Open a recent title straight from its cover."
    }
  }
}

private struct Volume: Identifiable {
  let book: Book
  let image: UIImage?
  var id: String { book.token }
  var tone: Color { Color(hue: book.hue ?? 0.62, saturation: 0.68, brightness: 0.86) }
  var label: String { "\(book.title), \(book.format.rawValue), \(book.percent)% complete, \(book.remaining ?? "")" }
}

private struct Entry: TimelineEntry {
  let date = Date()
  let volumes: [Volume]
}

private struct Provider: TimelineProvider {
  let selection: Selection

  func placeholder(in context: Context) -> Entry {
    let names = ["Blue Hour", "Wild Coast", "Orbit", "Drift", "The Crossing", "After Rain"]
    return Entry(volumes: names.enumerated().map { i, title in
      let format = selection.formats[i % selection.formats.count]
      return Volume(book: Book(token: title, title: title, author: "Robin Lane", format: format,
        percent: 42 + i * 7, remaining: format == .audio ? "1h 18m left" : "86 pages left",
        source: "", hue: [0.61, 0.41, 0.04, 0.76, 0.11, 0.53][i]), image: nil)
    })
  }

  private func entry(_ context: Context) -> Entry {
    let count = selection == .shelf ? (context.family == .systemLarge ? 6 : 3) : 1
    let books = selection.visible(Book.read()).prefix(count)
    return Entry(volumes: books.map { Volume(book: $0, image: $0.cover.flatMap { UIImage(data: $0) }) })
  }

  func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
    let current = entry(context)
    completion(context.isPreview && current.volumes.isEmpty ? placeholder(in: context) : current)
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
    completion(Timeline(entries: [entry(context)], policy: .never))
  }
}

private struct Jacket: View {
  let volume: Volume
  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
    shape.fill(volume.tone.gradient)
      .aspectRatio(volume.book.format == .audio ? 1 : 0.69, contentMode: .fit)
      .overlay {
        if let image = volume.image {
          Image(uiImage: image).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFill()
        } else {
          VStack(spacing: 4) {
            Image(systemName: volume.book.format.icon)
            Text(volume.book.title).font(.system(.caption, design: .serif).bold()).lineLimit(3)
          }.minimumScaleFactor(0.5).multilineTextAlignment(.center).padding(4)
        }
      }
      .clipShape(shape)
      .overlay { shape.strokeBorder(.white.opacity(0.24), lineWidth: 0.7) }
      .shadow(color: .black.opacity(0.35), radius: 5, y: 3)
  }
}

private struct Ring: View {
  let volume: Volume
  var body: some View {
    ZStack {
      Circle().stroke(.primary.opacity(0.24), lineWidth: 4)
      Circle().trim(from: 0, to: Double(volume.book.percent) / 100)
        .stroke(style: StrokeStyle(lineWidth: 4, lineCap: .round))
        .rotationEffect(.degrees(-90)).widgetAccentable()
      if let image = volume.image {
        Circle().fill(.clear).overlay {
          Image(uiImage: image).resizable().widgetAccentedRenderingMode(.desaturated).scaledToFill()
        }.clipShape(.circle).padding(5)
      } else {
        Image(systemName: volume.book.format.icon)
      }
    }.aspectRatio(1, contentMode: .fit).padding(3)
  }
}

private struct Bar: View {
  let volume: Volume
  var body: some View {
    GeometryReader { geo in
      Capsule().fill(.primary.opacity(0.22))
        .overlay(alignment: .leading) {
          Capsule().fill(.primary).widgetAccentable()
            .frame(width: geo.size.width * Double(volume.book.percent) / 100)
        }
    }.frame(height: 4)
  }
}

private struct Feature: View {
  @Environment(\.widgetFamily) private var family
  let volume: Volume
  var body: some View {
    let book = volume.book
    let lock = family == .accessoryRectangular
    let small = family == .systemSmall
    let large = family == .systemLarge
    let vertical = small || large
    let layout = vertical ? AnyLayout(VStackLayout(alignment: .leading, spacing: 7))
      : AnyLayout(HStackLayout(spacing: lock ? 7 : 16))
    layout {
      if small {
        HStack {
          Jacket(volume: volume)
          Spacer()
          VStack(spacing: 4) {
            Image(systemName: book.format.icon).font(.headline)
            Text(book.format.rawValue).font(.caption2.bold()).lineLimit(1).minimumScaleFactor(0.7)
          }.widgetAccentable()
        }
      } else {
        Jacket(volume: volume).frame(maxWidth: lock ? 44 : large ? .infinity : 124)
      }
      VStack(alignment: .leading, spacing: lock || small ? 3 : 6) {
        if !small {
          Label(book.format.rawValue, systemImage: book.format.icon)
            .font(.caption2.bold()).widgetAccentable()
        }
        Text(book.title).font(large ? .title2.bold() : lock ? .caption.bold() : .headline)
          .lineLimit(small || lock ? 1 : 2).minimumScaleFactor(0.82)
        if !small && !lock, !book.author.isEmpty {
          Text(book.author).font(.caption).opacity(0.8).lineLimit(1)
        }
        Bar(volume: volume)
        HStack(spacing: 4) {
          Text("\(book.percent)%").bold()
          Spacer(minLength: 0)
          if let left = book.remaining { Text(left) }
        }.font(.caption2.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
      }.fixedSize(horizontal: false, vertical: true)
    }
  }
}

private struct Shelf: View {
  let volumes: [Volume]
  var body: some View {
    VStack(spacing: 10) {
      HStack {
        Label("Shelf", systemImage: "books.vertical.fill").widgetAccentable()
        Spacer()
        Text("Recently opened").opacity(0.75)
      }.font(.caption.bold())
      let columns = volumes.count == 4 ? 2 : 3
      ForEach(0..<(volumes.count + columns - 1) / columns, id: \.self) { row in
        HStack(alignment: .bottom, spacing: 14) {
          ForEach(volumes.dropFirst(row * columns).prefix(columns)) { volume in
            if let url = volume.book.url {
              Link(destination: url) {
                VStack(spacing: 4) {
                  Jacket(volume: volume)
                  Bar(volume: volume)
                  Label(volume.book.remaining ?? "\(volume.book.percent)%", systemImage: volume.book.format.icon)
                    .font(.caption2.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.7)
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
              }.accessibilityLabel(volume.label)
            }
          }
        }
      }
    }
  }
}

private struct WidgetView: View {
  @Environment(\.widgetFamily) private var family
  @Environment(\.widgetRenderingMode) private var mode
  @Environment(\.showsWidgetContainerBackground) private var background
  let selection: Selection
  let entry: Entry

  var body: some View {
    let first = entry.volumes.first
    Group {
      if let first {
        if selection == .shelf && entry.volumes.count > 1 {
          Shelf(volumes: entry.volumes)
        } else {
          Group {
            if family == .accessoryCircular { Ring(volume: first) }
            else { Feature(volume: first) }
          }
          .accessibilityElement(children: .ignore).accessibilityLabel(first.label)
        }
      } else if family == .accessoryCircular {
        Image(systemName: "books.vertical.fill").widgetAccentable()
      } else {
        VStack(spacing: 5) {
          Label(selection.rawValue, systemImage: "books.vertical.fill").font(.headline).widgetAccentable()
          Text(family == .accessoryRectangular ? "Open AIOBooks" : "Start a title in AIOBooks to see it here.")
            .font(.caption).multilineTextAlignment(.center)
        }
      }
    }
    .privacySensitive()
    .foregroundStyle(mode == .fullColor && background ? Color.white : Color.primary)
    .widgetURL(first?.book.url)
    .containerBackground(for: .widget) {
      let tone = first?.tone ?? .indigo
      Rectangle().fill(tone)
        .overlay {
          if let image = first?.image {
            Image(uiImage: image).resizable().widgetAccentedRenderingMode(.accentedDesaturated)
              .scaledToFill().scaleEffect(1.3).blur(radius: 15).opacity(0.74)
          }
        }.clipped()
        .overlay {
          LinearGradient(colors: [.black.opacity(0.32), .black.opacity(0.84)],
                         startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
  }
}

private protocol LibraryWidget: Widget { var selection: Selection { get } }

private extension LibraryWidget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: selection.rawValue, provider: Provider(selection: selection)) { entry in
      WidgetView(selection: selection, entry: entry)
    }
    .configurationDisplayName(Text(selection.rawValue))
    .description(Text(selection.description))
    .supportedFamilies(selection == .shelf ? [.systemMedium, .systemLarge]
      : [.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular])
  }
}

private struct ContinueWidget: LibraryWidget { let selection = Selection.latest }
private struct ListeningWidget: LibraryWidget { let selection = Selection.listening }
private struct ReadingWidget: LibraryWidget { let selection = Selection.reading }
private struct ComicsWidget: LibraryWidget { let selection = Selection.comics }
private struct ShelfWidget: LibraryWidget { let selection = Selection.shelf }

@main struct LibraryWidgets: WidgetBundle {
  var body: some Widget {
    ContinueWidget()
    ListeningWidget()
    ReadingWidget()
    ComicsWidget()
    ShelfWidget()
  }
}
