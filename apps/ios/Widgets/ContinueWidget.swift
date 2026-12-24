import SwiftUI
import WidgetKit

private typealias Book = ContinueSnapshot

private typealias Selection = WidgetSelection

private extension WidgetSelection {
  var description: String {
    switch self {
    case .reading: "Return to your latest book, comic, or manga."
    case .listening: "Resume your latest audiobook."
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
    let books = selection.visible(Book.read())
    return Entry(volumes: books.map { Volume(book: $0, image: $0.cover.flatMap { UIImage(data: $0) }) })
  }

  func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
    let current = entry(context)
    completion(context.isPreview && current.volumes.isEmpty ? placeholder(in: context) : current)
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
    completion(Timeline(entries: [entry(context)], policy: .after(Date().addingTimeInterval(900))))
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
  var artworkWidth: CGFloat? = nil
  var body: some View {
    let book = volume.book
    let lock = family == .accessoryRectangular
    let small = family == .systemSmall
    let large = family == .systemLarge || family == .systemExtraLarge
    let vertical = small || family == .systemLarge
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
        Jacket(volume: volume).frame(maxWidth: artworkWidth ?? (lock ? 44 : large ? 170 : 124))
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
          if book.format == .audio && !lock {
            Button(intent: ContinuePlaybackIntent(token: book.token, pause: book.playing == true)) {
              Image(systemName: book.playing == true ? "pause.fill" : "play.fill")
                .frame(minWidth: 26, minHeight: 24)
            }.buttonStyle(.plain)
              .accessibilityLabel(book.playing == true ? "Pause audiobook" : "Play audiobook")
          }
        }.font(.caption2.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
      }.fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: family == .systemExtraLarge ? 360 : nil, alignment: .leading)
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
        switch family {
        case .accessoryInline:
          Label("\(first.book.title) · \(first.book.percent)%", systemImage: first.book.format.icon)
        case .accessoryCircular:
          Ring(volume: first).accessibilityLabel(first.label)
        case .systemExtraLarge:
          GeometryReader { geometry in
            let ratio = first.book.format == .audio ? 1.0 : 0.69
            let width = min(220, geometry.size.width * 0.34, geometry.size.height * ratio)
            Feature(volume: first, artworkWidth: width)
              .frame(maxWidth: .infinity, maxHeight: .infinity)
          }
        default:
          Feature(volume: first)
        }
      } else {
        let icon = selection == .listening ? "headphones" : "book.fill"
        let message = Book.canShare ? "Open a title in AIOBooks" : "Open AIOBooks • Sharing unavailable"
        switch family {
        case .accessoryInline:
          Label(message, systemImage: icon)
        case .accessoryCircular:
          Image(systemName: icon).widgetAccentable().accessibilityLabel(message)
        default:
          VStack(spacing: 5) {
            Label(selection.title, systemImage: icon).font(.headline).widgetAccentable()
            Text(message).font(.caption).multilineTextAlignment(.center)
          }
        }
      }
    }
    .privacySensitive()
    .foregroundStyle(mode == .fullColor && background ? Color.white : Color.primary)
    .widgetURL(first?.book.url ?? URL(string: "aiobooks://library"))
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
    .configurationDisplayName(Text(selection.title))
    .description(Text(selection.description))
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge,
                        .accessoryCircular, .accessoryRectangular, .accessoryInline])
  }
}

private struct ListeningWidget: LibraryWidget { let selection = Selection.listening }
private struct ReadingWidget: LibraryWidget { let selection = Selection.reading }

@main struct LibraryWidgets: WidgetBundle {
  var body: some Widget {
    ReadingWidget()
    ListeningWidget()
    DownloadLiveActivity()
  }
}
