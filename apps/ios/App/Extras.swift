import AIOBooksKit
import SwiftUI

// MARK: Celebrations

/// Confetti that falls once.
struct Confetti: View {
  @State private var start = Date()
  @State private var bits = (0..<130).map { index in
    (x: Double.random(in: -1...1), y: Double.random(in: 0.4...1.5), turn: Double.random(in: 0...6), color: index % 5)
  }

  var body: some View {
    TimelineView(.animation) { context in
      Canvas { canvas, size in
        let colors: [Color] = [.orange, .pink, .mint, .blue, .yellow]
        let t = context.date.timeIntervalSince(start)
        guard t < 2.4 else { return }
        for bit in bits {
          let x = size.width / 2 + bit.x * size.width * 0.55 * min(1, t * 1.4)
          let y = size.height * 0.4 - bit.y * size.height * 0.5 * t + size.height * 0.55 * t * t
          var piece = canvas
          piece.translateBy(x: x, y: y)
          piece.rotate(by: .radians(bit.turn + t * 6))
          piece.fill(Path(CGRect(x: -5, y: -3, width: 10, height: 6)), with: .color(colors[bit.color]))
        }
      }
    }.ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
  }
}

/// Watches for a finished title, a new achievement and the daily goal.
struct Celebrations: ViewModifier {
  @Environment(AppModel.self) private var model
  @Environment(\.reducedMotion) private var reduce
  @Environment(\.scenePhase) private var phase
  @State private var party: UUID?

  func body(content: Content) -> some View {
    content
      .overlay { if let party, !reduce { Confetti().id(party) } }
      .sensoryFeedback(.success, trigger: party) { _, new in new != nil }
      .task(id: "\(model.profileKey) \(phase == .active) \(model.router.media == nil)") {
        guard phase == .active, model.router.media == nil else { return }
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
        await check()
      }
      .onChange(of: goalReached) { _, reached in if reached { goal() } }
  }

  private var goalReached: Bool {
    let minutes = model.goal > 0 ? model.goal : ActivityHistory.defaultGoalMinutes
    let today = model.activity.report(range: .week).days.last?.totals.seconds ?? 0
    return today >= Double(minutes * 60)
  }

  private func celebrate(_ message: String) {
    model.toast = message
    party = UUID()
  }

  private func goal() {
    let key = "aio.goalDay." + model.accountID, today = Date().formatted(date: .numeric, time: .omitted)
    guard UserDefaults.standard.string(forKey: key) != today else { return }
    UserDefaults.standard.set(today, forKey: key)
    celebrate("Daily goal reached")
  }

  private func check() async {
    guard !model.offline, let result = try? await model.client.achievements(account: model.profileKey) else { return }
    let key = "aio.achievements." + model.accountID, finishedKey = "aio.finished." + model.accountID
    let defaults = UserDefaults.standard
    let earned = result.achievements.filter(\.earned)
    // The first look only remembers what was already there.
    if let seen = defaults.stringArray(forKey: key) {
      if result.finished > defaults.integer(forKey: finishedKey) {
        celebrate("Finished. Well done!")
      } else if let fresh = earned.first(where: { !seen.contains($0.id) }) {
        celebrate("New achievement: " + fresh.name)
      }
    }
    defaults.set(earned.map(\.id), forKey: key)
    defaults.set(result.finished, forKey: finishedKey)
  }
}

// MARK: Achievements

struct AchievementsCard: View {
  let streak: Int
  @Environment(AppModel.self) private var model
  @Environment(\.reducedMotion) private var reduce
  @State private var achievements: [Achievement] = []
  @State private var sharing = false
  @State private var quotes = false

  var body: some View {
    VStack(spacing: 12) {
      HStack {
        Button("Quotes (\(model.account.bookmarks.quotes.count))", systemImage: "quote.opening") { quotes = true }
          .buttonStyle(.glass)
        Spacer()
        Toggle("Reading together", isOn: Binding(get: { sharing }, set: share)).fixedSize()
      }
      VStack(alignment: .leading, spacing: 10) {
        HStack {
          Text("Achievements").font(.headline)
          Spacer()
          if streak > 0 {
            Image(systemName: "flame.fill").foregroundStyle(.orange)
              .font(.system(size: min(44, 20 + Double(streak))))
              .symbolEffect(.breathe, isActive: !reduce)
              .accessibilityLabel("\(streak) day streak")
          }
        }
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 10)], spacing: 10) {
          ForEach(achievements) { badge in
            VStack(alignment: .leading, spacing: 3) {
              Text(badge.name).font(.subheadline.bold())
              Text(badge.about).font(.caption).foregroundStyle(.secondary)
              ProgressView(value: Double(badge.value), total: Double(badge.goal))
              Text(badge.earned ? "Earned" : "\(badge.value) / \(badge.goal)").font(.caption2)
            }
            .padding(10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(.primary.opacity(badge.earned ? 0.12 : 0.04), in: .rect(cornerRadius: 12))
            .opacity(badge.earned ? 1 : 0.7)
            .accessibilityElement(children: .combine)
          }
        }
        if achievements.isEmpty {
          Text("Achievements appear when the server is reachable.").font(.footnote).foregroundStyle(.secondary)
        }
      }
    }
    .sheet(isPresented: $quotes) { QuotesView() }
    .task(id: model.profileKey) {
      achievements = (try? await model.client.achievements(account: model.profileKey))?.achievements ?? []
      sharing = (try? await model.client.together(account: model.profileKey))?.share ?? false
    }
  }

  private func share(_ value: Bool) {
    sharing = value
    Task {
      do { sharing = try await model.client.together(share: value, account: model.profileKey).share }
      catch {
        sharing = !value
        model.failure = error.localizedDescription
      }
    }
  }
}

// MARK: Quotes

/// Every saved quote, or those of one title with a field for a new one.
struct QuotesView: View {
  var draft: Bookmark?
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var words = ""

  var body: some View {
    let quotes = model.account.bookmarks.quotes.filter { draft == nil || $0.item == draft?.item }
    NavigationStack {
      List {
        if let draft {
          Section {
            TextField("Type or paste a quote", text: $words, axis: .vertical).lineLimit(3...10)
            Button("Save quote", systemImage: "quote.opening") { save(draft) }
              .disabled(words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
          }
        }
        if quotes.isEmpty { Text("No quotes yet.").foregroundStyle(.secondary) }
        ForEach(quotes) { quote in
          VStack(alignment: .leading, spacing: 6) {
            Text(quote.quote).font(.system(.body, design: .serif))
            HStack {
              Text([quote.title, quote.author].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
              Spacer()
              QuoteShare(quote: quote)
            }
          }.swipeActions {
            Button("Delete", systemImage: "trash", role: .destructive) {
              model.account.change(model) { $0.remove(quote.id) }
            }
          }
        }
      }
      .navigationTitle("Quotes").navigationBarTitleDisplayMode(.inline)
      .toolbar { Button("Close", systemImage: "xmark") { dismiss() } }
    }
  }

  private func save(_ draft: Bookmark) {
    var next = Bookmark(item: draft.item, file: draft.file, page: draft.page, count: draft.count,
                        label: draft.label, text: "")
    next.quote = String(words.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))
    next.title = draft.title
    next.author = draft.author
    model.account.change(model) { $0.add(next) }
    words = ""
  }
}

/// Shares a quote as a picture.
private struct QuoteShare: View {
  let quote: Bookmark
  @State private var picture: Image?

  var body: some View {
    Group {
      if let picture {
        ShareLink(item: picture, preview: SharePreview(quote.title.isEmpty ? "Quote" : quote.title, image: picture)) {
          Label("Share", systemImage: "square.and.arrow.up").labelStyle(.iconOnly)
        }.buttonStyle(.borderless)
      }
    }.task(id: quote.quote) { render() }
  }

  private func render() {
    let renderer = ImageRenderer(content: VStack(alignment: .leading, spacing: 18) {
      Text("“").font(.system(size: 90, design: .serif)).foregroundStyle(.orange).frame(height: 56)
      Text(quote.quote).font(.system(size: quote.quote.count > 500 ? 15 : 24, design: .serif))
      Spacer(minLength: 24)
      Text(quote.title).font(.headline)
      Text(quote.author).font(.subheadline).opacity(0.7)
    }
    .foregroundStyle(.white).padding(32).frame(width: 360).frame(minHeight: 450, alignment: .topLeading)
    .background(LinearGradient(colors: [Color(red: 0.17, green: 0.11, blue: 0.2), .black],
                               startPoint: .topLeading, endPoint: .bottomTrailing)))
    renderer.scale = 3
    if let image = renderer.uiImage { picture = Image(uiImage: image) }
  }
}

// MARK: Reading together

/// Others in the same title, as initials on a line. Empty unless both sides share.
struct TogetherLine: View {
  let item: String
  @Environment(AppModel.self) private var model
  @State private var readers: [Companion] = []

  var body: some View {
    VStack {
      if !readers.isEmpty {
        GeometryReader { geo in
          ForEach(readers) { reader in
            Text(reader.name.prefix(1).uppercased()).font(.caption2.bold())
              .frame(width: 22, height: 22).background(.orange, in: .circle).foregroundStyle(.black)
              .position(x: 11 + (geo.size.width - 22) * min(1, max(0, reader.done)), y: 11)
              .accessibilityLabel("\(reader.name), \(Int(reader.done * 100)) percent")
          }
        }.frame(height: 22).animation(.smooth, value: readers)
      }
    }
    .task(id: item) {
      readers = []
      while !Task.isCancelled {
        if !model.offline, let reply = try? await model.client.together(item: item, account: model.profileKey) {
          readers = reply.readers
        }
        do { try await Task.sleep(for: .seconds(30)) } catch { return }
      }
    }
  }
}

// MARK: Player and reader animations

/// Bars that move while something plays. They do not measure the sound.
struct SoundWave: View {
  let playing: Bool
  @Environment(\.reducedMotion) private var reduce

  var body: some View {
    TimelineView(.animation(minimumInterval: 1 / 30, paused: !playing || reduce)) { context in
      let t = context.date.timeIntervalSinceReferenceDate
      HStack(spacing: 3) {
        ForEach(0..<36, id: \.self) { index in
          Capsule().frame(width: 3, height: height(index, t))
        }
      }
    }.frame(height: 28).opacity(0.45).accessibilityHidden(true)
  }

  private func height(_ index: Int, _ time: Double) -> Double {
    guard playing, !reduce else { return 4 }
    let seed = Double(index * 37 % 17)
    return 4 + 22 * abs(sin(time * (2.2 + seed * 0.13) + seed))
  }
}

/// The time left of the sleep timer, as a ring around the play button.
struct SleepRing: View {
  let remaining: Double
  let running: Bool
  @State private var full = 0.0

  var body: some View {
    Circle().trim(from: 0, to: running && full > 0 ? min(1, max(0, remaining / full)) : 0)
      .stroke(.orange, style: StrokeStyle(lineWidth: 3, lineCap: .round))
      .rotationEffect(.degrees(-90))
      .onChange(of: remaining, initial: true) { old, new in if new > full || new > old + 2 { full = new } }
      .onChange(of: running) { full = running ? remaining : 0 }
      .allowsHitTesting(false).accessibilityHidden(true)
  }
}

/// The cover swings open and a few pages turn before the reader shows. Manga turns the other way.
struct BookOpening: ViewModifier {
  let item: LibraryItem
  @Environment(\.reducedMotion) private var reduce
  @State private var turned = 0
  @State private var faded = false
  @State private var done = false
  private static let pages = 4

  func body(content: Content) -> some View {
    content.overlay {
      if !done && !reduce {
        GeometryReader { screen in
          // Open, the book is two pages wide with the spine in the middle: all of it stays on the screen.
          let width = max(1, min(screen.size.width * 0.46, screen.size.height * 0.4, 320))
          ZStack {
            Color(red: 0.043, green: 0.043, blue: 0.063).ignoresSafeArea()
            item.artwork().frame(width: width).hidden().overlay { book }
              .offset(x: item.kind == .manga ? -width / 2 : width / 2)
          }.frame(width: screen.size.width, height: screen.size.height)
        }
        .opacity(faded ? 0 : 1)
        .allowsHitTesting(false).accessibilityHidden(true)
        .task {
          do {
            try await Task.sleep(for: .milliseconds(280))
            for leaf in 1...(Self.pages + 1) {
              withAnimation(.timingCurve(0.45, 0, 0.3, 1, duration: 0.46)) { turned = leaf }
              try await Task.sleep(for: .milliseconds(170))
            }
            try await Task.sleep(for: .milliseconds(340))
            withAnimation(.easeOut(duration: 0.25)) { faded = true }
            try await Task.sleep(for: .milliseconds(260))
          } catch { return }
          done = true
        }
      }
    }
  }

  private var book: some View {
    ZStack {
      BookPage(kind: item.kind)
      ForEach((1...Self.pages).reversed(), id: \.self) { number in
        swung(BookPage(kind: item.kind), leaf: number)
      }
      swung(item.artwork(), leaf: 0)
    }
  }

  /// Leaf 0 is the cover. A leaf that has landed lies on top of the ones before it.
  private func swung(_ view: some View, leaf: Int) -> some View {
    let open = turned > leaf, manga = item.kind == .manga
    return view
      .rotation3DEffect(.degrees(open ? (manga ? 168 : -168) : 0), axis: (x: 0, y: 1, z: 0),
                        anchor: manga ? .trailing : .leading, perspective: 0.45)
      .zIndex(open ? Double(leaf + 10) : Double(Self.pages + 1 - leaf))
  }
}

/// Pages show what is inside: black and white panels for manga, colored ones for comics, lines for books.
private struct BookPage: View {
  let kind: BookKind

  var body: some View {
    Canvas { context, size in
      let drawn = kind == .manga || kind == .comic
      context.fill(Path(CGRect(origin: .zero, size: size)),
                   with: .color(drawn ? Color(white: 0.98) : Color(red: 0.965, green: 0.945, blue: 0.894)))
      guard drawn else {
        for line in stride(from: size.height * 0.1, to: size.height * 0.9, by: 8) {
          context.fill(Path(CGRect(x: size.width * 0.14, y: line, width: size.width * 0.72, height: 1)),
                       with: .color(Color(red: 0.79, green: 0.75, blue: 0.67)))
        }
        return
      }
      Self.panels(&context, size: size, color: kind == .comic)
    }
    .clipShape(.rect(cornerRadius: 5)).shadow(color: .black.opacity(0.25), radius: 1)
  }

  private static func panels(_ context: inout GraphicsContext, size: CGSize, color: Bool) {
    // Drawn on a page of 100 by 150.
    context.scaleBy(x: size.width / 100, y: size.height / 150)
    let ink = Color(white: 0.08)
    func rgb(_ hex: UInt32) -> Color {
      Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255)
    }
    func shape(_ path: Path, _ fill: Color, line: CGFloat = 1) {
      context.fill(path, with: .color(fill))
      context.stroke(path, with: .color(ink), lineWidth: line)
    }
    func line(_ from: CGPoint, _ to: CGPoint, _ width: CGFloat) {
      context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .color(Color(white: 0.3)), lineWidth: width)
    }
    func panel(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ fill: Color) {
      shape(Path(CGRect(x: x, y: y, width: width, height: height)), fill, line: 1.4)
    }
    func figure(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ fill: Color) {
      shape(Path { path in
        path.move(to: CGPoint(x: x - r * 1.7, y: y + r * 3))
        path.addQuadCurve(to: CGPoint(x: x + r * 1.7, y: y + r * 3), control: CGPoint(x: x, y: y))
        path.closeSubpath()
      }, fill)
      shape(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)), fill)
    }
    func bubble(_ x: CGFloat, _ y: CGFloat) {
      shape(Path(ellipseIn: CGRect(x: x - 13, y: y - 8, width: 26, height: 16)), .white)
      for row in [-3.0, 0, 3] { line(CGPoint(x: x - 8, y: y + row), CGPoint(x: x + 8, y: y + row), 0.8) }
    }
    func speed(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat) {
      for row in 0..<9 {
        let top = y + CGFloat(row) * 4
        line(CGPoint(x: x, y: top), CGPoint(x: x + width - CGFloat(row % 3) * 7, y: top), 0.5)
      }
    }

    panel(6, 6, 88, 52, color ? rgb(0x4EA3E8) : .white)
    if color {
      let points: [(CGFloat, CGFloat)] = [(50, 8), (57, 22), (74, 16), (67, 30), (82, 40), (64, 42), (68, 56), (52, 46),
                                          (42, 56), (40, 42), (24, 44), (36, 32), (24, 20), (40, 22)]
      shape(Path { path in
        path.addLines(points.map { CGPoint(x: $0.0, y: $0.1) })
        path.closeSubpath()
      }, rgb(0xFFD33D))
      figure(50, 28, 7, rgb(0xE8483F))
      bubble(20, 16)
    } else {
      speed(8, 12, 62)
      figure(72, 28, 9, .white)
      bubble(30, 24)
    }
    panel(6, 62, 40, 40, color ? rgb(0xEF5B4C) : Color(white: 0.85))
    figure(26, 78, 7, color ? rgb(0x2F66C9) : .white)
    panel(50, 62, 44, 40, color ? rgb(0xFFD33D) : .white)
    if color {
      figure(72, 78, 7, rgb(0x3F9B57))
      bubble(70, 93)
    } else {
      bubble(72, 74)
      figure(70, 88, 4, Color(white: 0.13))
    }
    panel(6, 106, 88, 38, color ? rgb(0x8C5BC7) : .white)
    figure(color ? 28 : 24, 118, 8, color ? rgb(0xFFB03A) : Color(white: 0.27))
    if color {
      bubble(66, 120)
    } else {
      speed(40, 110, 50)
      bubble(72, 126)
    }
  }
}

/// The numbers of a statistic run up from zero.
struct CountingText: View {
  let value: String
  @Environment(\.reducedMotion) private var reduce
  @State private var progress = 0.0

  var body: some View {
    Color.clear.modifier(Counting(value: value, progress: reduce ? 1 : progress))
      .onAppear { withAnimation(.easeOut(duration: 0.9)) { progress = 1 } }
      .accessibilityLabel(value)
  }

  private struct Counting: ViewModifier, @MainActor Animatable {
    let value: String
    var progress: Double
    var animatableData: Double {
      get { progress }
      set { progress = newValue }
    }

    func body(content: Content) -> some View {
      // The final text keeps the width, so nothing around it moves.
      Text(value).hidden().overlay(alignment: .leading) { Text(shown).fixedSize() }
    }

    private var shown: String {
      guard progress < 1 else { return value }
      return value.replacing(/\d+/) { String(Int((Double($0.output) ?? 0) * progress)) }
    }
  }
}
