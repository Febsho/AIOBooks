import AIOBooksKit
import SwiftUI

struct ReaderView: View {
  @Environment(\.accent) private var accent
  @Environment(AppModel.self) private var model
  @Environment(Theme.self) private var theme
  @Environment(\.dismiss) private var dismiss
  @Environment(\.reducedMotion) private var reduce
  @Environment(\.displayScale) private var scale
  @Environment(\.scenePhase) private var scene
  @State private var idleTimerBeforeReading: Bool?
  @State private var club = false
  @State private var bookmarks = false
  @State private var r: LibraryPages
  @State private var chapters = false
  @State private var exporting = false
  @State private var recap = false
  @State private var settings = false
  @State private var focus = false
  @State private var preview: Int?
  @State private var pinch: Double?
  @State private var origin: CGSize?
  @State private var direction = 0
  @State private var fraction = 0.0
  @State private var grab = 0.8
  @State private var settling = false
  @State private var turnID = UUID()
  @GestureState private var dragging = false
  @FocusState private var keys: Bool
  init(item: LibraryItem) { _r = State(initialValue: LibraryPages(item)) }
  private func setScreenAwake(_ awake: Bool) {
    if awake, idleTimerBeforeReading == nil {
      idleTimerBeforeReading = UIApplication.shared.isIdleTimerDisabled
      UIApplication.shared.isIdleTimerDisabled = true
    } else if !awake, let previous = idleTimerBeforeReading {
      UIApplication.shared.isIdleTimerDisabled = previous
      idleTimerBeforeReading = nil
    }
  }

  private var paper: LibraryPaper { r.paper }
  private var style: String { reduce ? "none" : paper.turn ?? theme.prefs.turn }
  private var art: Bool { r.book.kind != .ebook }
  private var dark: Bool { art || paper.tone == "Night" }
  private var sign: Int { paper.rtl ? -1 : 1 }
  var body: some View {
    GeometryReader { geo in
      let space = CGSize(width: geo.size.width, height: max(100, geo.size.height - 112))
      ZStack {
        (art ? Color.black : paper.color).ignoresSafeArea()
        canvas(focus ? geo.size : space)
        if !focus {
          VStack {
            header
            Spacer()
            dock
          }.padding(.horizontal, 16).padding(.vertical, 4).transition(.opacity)
        }
        if !r.status.isEmpty { status }
        if paper.translating, let note = r.translationNote {
          Text(note).font(.footnote).padding(.horizontal, 14).padding(.vertical, 8).glassEffect()
            .frame(maxHeight: .infinity, alignment: .top).padding(.top, focus ? 8 : 52)
        }
      }
      .modifier(ReaderTranslation(reader: r))
      .task {
        keys = true
        await r.open(model, size: space, scale: scale)
        while !Task.isCancelled {
          do { try await Task.sleep(for: .seconds(5)) } catch { return }
          r.clock.tick(
            reading: r.book, pageReady: !r.visible.isEmpty, readerVisible: scene == .active,
            into: &model.history)
        }
      }
      .onChange(of: geo.size) {
        cancel()
        r.resize(space)
      }
      .onChange(of: model.positions[r.book.id]) { old, new in
        if let new, new.at > (old?.at ?? 0),
          new.file != r.file || new.value != Double(r.page) || new.reset == true
        {
          cancel()
          r.follow(new)
        }
      }
      .onChange(of: model.local(r.book.id)?.identity) {
        cancel()
        r.reloadVariant()
      }
      .onChange(of: r.paper) { old, _ in
        cancel()
        r.update(old)
      }
      .onChange(of: scene) { old, _ in
        r.clock.tick(reading: r.book, pageReady: !r.visible.isEmpty, readerVisible: old == .active,
                     into: &model.history)
        if scene != .active {
          Task { await model.playback.flush() }
        }
      }
      .onChange(of: theme.prefs.awake && scene == .active, initial: true) {
        setScreenAwake(theme.prefs.awake && scene == .active)
      }
      .onDisappear {
        setScreenAwake(false)
        cancel()
        r.close(visibleToUser: scene == .active)
      }
      .focusable().focused($keys).focusEffectDisabled()
      .onKeyPress { key in
        guard !club, !bookmarks, !settings, !recap, !chapters, !exporting else { return .ignored }
        r.clock.readerInteracted()
        switch key.key {
        case .leftArrow: turn(-sign)
        case .rightArrow: turn(sign)
        case .escape:
          if paper.guided { r.paper.panelMode = false } else { dismiss() }
        case "+", "=": zoom(r.zoom * 1.4, in: focus ? geo.size : space)
        case "-": zoom(r.zoom / 1.4, in: focus ? geo.size : space)
        case "0": zoom(1, in: focus ? geo.size : space)
        default: return .ignored
        }
        return .handled
      }
      .overlay(alignment: .topTrailing) {
        if !focus, r.canZoom, geo.size.width > 600 {
          GlassEffectContainer {
            HStack {
              Button("Zoom out", systemImage: "minus.magnifyingglass") {
                zoom(r.zoom / 1.4, in: focus ? geo.size : space)
              }.disabled(r.zoom <= 1)
              Button("Zoom in", systemImage: "plus.magnifyingglass") {
                zoom(r.zoom * 1.4, in: focus ? geo.size : space)
              }.disabled(r.zoom >= 6)
            }.buttonStyle(.glass).labelStyle(.iconOnly)
          }.padding(.top, 58).padding(.trailing)
        }
      }
    }
    .environment(\.colorScheme, dark ? .dark : .light)
    .statusBarHidden(focus)
    // Pinching out of a zoomed page and dragging to turn must never close the reader.
    .interactiveDismissDisabled()
    // The status bar follows the presentation, not the environment: dark text on light paper.
    .preferredColorScheme(dark ? .dark : .light)
    .sheet(isPresented: $club, onDismiss: { keys = true }) {
      ClubView(book: ClubTitle(r.book), position: ClubPosition(
        progress: r.mark.done, label: "Page \(r.label(r.page))"))
    }
    .sheet(isPresented: $bookmarks, onDismiss: { keys = true }) {
      ReaderBookmarks(reader: r) { mark in
        cancel()
        r.open(mark)
      }
    }
    .sheet(isPresented: $settings, onDismiss: { keys = true }) { options }
    .sheet(isPresented: $chapters, onDismiss: { keys = true }) {
      ReaderChapters(reader: r) { file, page in
        cancel()
        if file != r.file { r.select(file) } else { r.load(page) }
      }
    }
    .sheet(isPresented: $exporting, onDismiss: { keys = true }) {
      PanelExport(reader: r)
    }
    .sheet(isPresented: $recap, onDismiss: { keys = true }) {
      ReaderRecap(reader: r)
    }
    .alert(
      "Page unavailable.",
      isPresented: Binding(get: { r.message != nil }, set: { if !$0 { r.message = nil } })
    ) {
      Button("OK", role: .cancel) {}
    } message: {
      Text(r.message ?? "")
    }
  }
  private var marks: [Int] {
    model.account.bookmarks.bookmarks(of: r.book.id).filter { $0.file == r.file }.map { $0.page(of: r.count) }
  }
  private var marked: Bool {
    r.count > 0 && marks.contains { $0 >= r.page && $0 < r.page + max(1, r.visible.count) }
  }
  private var header: some View {
    HStack {
      Button("Close reader", systemImage: "xmark") { dismiss() }
      Spacer()
      Text(r.book.title).font(.subheadline.weight(.medium)).lineLimit(1).accessibilityAddTraits(
        .isHeader)
      Spacer()
      if r.hasContents {
        Button("Chapters", systemImage: "list.bullet") { chapters = true }
          .disabled(r.loading || direction != 0)
      }
      if paper.guided {
        Button("Exit panel mode", systemImage: "rectangle.expand.vertical") {
          r.paper.panelMode = false
        }
        Button("Save or share panel", systemImage: "square.and.arrow.up") { exporting = true }
          .disabled(r.loading || r.visible.isEmpty)
      }
      Button(paper.translating ? "Show original" : "Translate",
             systemImage: paper.translating ? "character.bubble.fill" : "character.bubble") {
        r.paper.translate = !paper.translating
      }.tint(paper.translating ? accent : nil)
      Button("Bookmarks", systemImage: marked ? "bookmark.fill" : "bookmark") { bookmarks = true }
        .tint(marked ? accent : nil).disabled(r.loading || r.visible.isEmpty || direction != 0)
        .accessibilityValue(marked ? "This page has a bookmark" : "")
      Menu("More", systemImage: "ellipsis") {
        Button("Previously on", systemImage: "text.book.closed") { recap = true }
        Button("Book club", systemImage: "person.2") { club = true }
      }.disabled(r.loading || r.visible.isEmpty || direction != 0)
      Button("Reader settings", systemImage: "textformat.size") { settings = true }
    }.buttonStyle(.glass).labelStyle(.iconOnly)
  }
  private var dock: some View {
    let n = preview ?? r.page
    return VStack(spacing: 0) {
      if let title = r.chapter(at: n).flatMap({ r.contents.starts[$0] }) {
        Text(title).font(.caption).lineLimit(1)
      } else if r.showFiles {
        Text(r.fileTitle(r.file)).font(.caption).lineLimit(1)
      }
      HStack {
        arrow(-sign, "chevron.left")
        Slider(
          value: Binding(get: { Double(n) }, set: { preview = paper.start(Int($0.rounded())) }),
          in: 0...Double(max(1, r.count - 1)), step: 1
        ) {
          Text("Page")
        } onEditingChanged: { editing in
          if !editing { commitPreview() }
        }
        .environment(\.layoutDirection, .leftToRight).disabled(r.count < 2 || r.loading)
        .overlay {
          if r.count > 1, r.contents.starts.count < 150 {
            Canvas { context, size in
              for page in r.contents.starts.keys where page > 0 {
                let x = 14 + (size.width - 28) * CGFloat(page) / CGFloat(r.count - 1)
                context.fill(Path(CGRect(x: x, y: size.height/2 - 4, width: 1, height: 8)),
                  with: .color(.primary.opacity(0.65)))
              }
            }.allowsHitTesting(false)
          }
        }
        .overlay {
          if r.count > 1 {
            let marks = marks, color = accent
            Canvas { context, size in
              for page in marks {
                let x = 14 + (size.width - 28) * CGFloat(page) / CGFloat(r.count - 1)
                context.fill(Path(ellipseIn: CGRect(x: x - 2.5, y: size.height / 2 - 14, width: 5, height: 5)),
                             with: .color(color))
              }
            }.allowsHitTesting(false)
          }
        }
        .accessibilityValue(r.label(n))
        .accessibilityAdjustableAction { action in turn(action == .increment ? 1 : -1) }
        Text(r.label(n)).font(.caption.monospacedDigit()).fixedSize()
        arrow(sign, "chevron.right")
      }
    }.padding(.horizontal, 12).padding(.vertical, 6).frame(maxWidth: 640).glassEffect()
  }
  private func commitPreview() {
    if let preview, preview != r.page {
      cancel()
      r.load(preview, fade: style == "fade")
    }
    preview = nil
  }
  private func arrow(_ delta: Int, _ icon: String) -> some View {
    let label = paper.guided ? (delta > 0 ? "Next panel" : "Previous panel")
      : (delta > 0 ? "Next page" : "Previous page")
    return Button(label, systemImage: icon) { turn(delta) }
      .labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44).disabled(!can(delta))
  }
  private var status: some View {
    VStack {
      if !r.failed { ProgressView() }
      Text(r.status)
      if r.failed {
        Button("Retry") { r.load(r.page, save: false) }
        if let original = model.local(r.book.id)?.original(r.file) {
          ShareLink("Open downloaded file in another app", item: original)
        } else if let url = r.download {
          ShareLink("Download file", item: url)
        } else if r.downloading {
          ProgressView()
        } else if r.book.files.indices.contains(r.file) {
          Button("Download file") { r.downloadFile() }
        }
      }
    }.padding().glassEffect(in: .rect(cornerRadius: 20))
  }
  private var options: some View {
    @Bindable var pages = r
    return NavigationStack {
      Form {
        Section {
          DownloadActions(item: r.book, options: r.options)
          if r.textLayout && model.local(r.book.id) != nil {
            Text("Downloaded pages keep their original text size. Remove the download to reflow the text.")
              .font(.footnote).foregroundStyle(.secondary)
          }
        }
        if !art {
          Section { SwitchFormatButton(item: r.book) }
        }
        Section("Page") {
          if r.book.kind == .comic || r.book.kind == .manga {
            Toggle("Panel by panel", isOn: Binding(
              get: { paper.guided }, set: { r.paper.panelMode = $0; focus = false }))
            if paper.guided {
              Text("Tap either side or swipe to move. Pages without clear gutters appear in full.")
                .font(.footnote).foregroundStyle(.secondary)
            }
          }
          picker("Layout", $pages.paper.layout, ["Single", "Double", "Cover + pairs"]).disabled(paper.guided)
          if r.textLayout {
            Picker("Text size", selection: Binding(get: { paper.font }, set: r.setFont)) {
              Text("S").tag(14)
              Text("M").tag(17)
              Text("L").tag(20)
              Text("XL").tag(24)
            }.pickerStyle(.segmented)
          }
          picker("Page size", $pages.paper.size, ["Fit page", "Fit width", "Enlarge"]).disabled(paper.guided)
          picker("Paper", $pages.paper.tone, ["Original", "Warm", "Night"])
        }
        Section("Translation") {
          Toggle("Translate text on the page", isOn: Binding(
            get: { paper.translating }, set: { r.paper.translate = $0 }))
          if paper.translating {
            Picker("Into", selection: Binding(
              get: { paper.targetLanguage }, set: { r.paper.language = $0 })) {
              ForEach(PageTranslation.languages, id: \.self) { code in
                Text(Locale.current.localizedString(forLanguageCode: code) ?? code).tag(code)
              }
            }
            Text("Translated on this device. The first use may ask to download the language.")
              .font(.footnote).foregroundStyle(.secondary)
          }
        }
        Section("Turning") {
          Picker(
            "Page turn",
            selection: Binding(get: { paper.turn ?? theme.prefs.turn }, set: { r.paper.turn = $0 })
          ) {
            Text("Curl").tag("flip")
            Text("Fade").tag("fade")
            Text("Instant").tag("none")
          }
          Picker("Direction", selection: $pages.paper.rtl) {
            Text("Left to right").tag(false)
            Text("Right to left").tag(true)
          }
          Toggle("Tap edges to turn", isOn: $pages.paper.edges).disabled(paper.guided)
          Toggle("Preload pages", isOn: $pages.paper.preload)
        }
        if !r.book.files.isEmpty {
          Section("Book") {
            Picker(
              "File",
              selection: Binding(
                get: { r.file },
                set: {
                  cancel()
                  r.select($0)
                })
            ) {
              ForEach(r.book.files.indices, id: \.self) { i in Text(r.book.files[i].name).tag(i) }
            }
          }
        }
      }.navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
        .toolbar {
          Button("Close settings", systemImage: "xmark") { settings = false }.keyboardShortcut(
            .cancelAction)
        }
    }.presentationDetents([.medium, .large])
  }
  private func picker(_ label: String, _ value: Binding<String>, _ names: [String]) -> some View {
    Picker(label, selection: value) { ForEach(names, id: \.self) { Text($0) } }
  }

  private func canvas(_ size: CGSize) -> some View {
    let target = direction == 0 ? [] : r.cached(direction > 0 ? r.next : r.previous)
    return ZStack {
      if paper.guided {
        PanelPage(leaves: r.shown(r.visible), paper: paper, size: size,
          panel: r.panels.indices.contains(r.panelIndex) ? r.panels[r.panelIndex] : nil)
          .id("\(r.file)/\(r.page)")
          .accessibilityValue(r.panels.isEmpty ? "Full page" : "Panel \(r.panelIndex + 1) of \(r.panels.count)")
      } else if !target.isEmpty {
        LibraryFold(
          old: r.shown(r.visible), new: r.shown(target), paper: paper, size: size, forward: direction > 0,
          grab: grab, progress: fraction)
      } else {
        LibrarySpread(leaves: r.shown(r.visible), paper: paper, size: size)
          .id("\(r.file)/\(r.page)/\(paper.size)").transition(.opacity)
          .scaleEffect(r.zoom).offset(r.offset)
      }
    }.frame(width: size.width, height: size.height).clipped().contentShape(Rectangle())
      .gesture(
        SpatialTapGesture(count: 2).exclusively(before: SpatialTapGesture()).onEnded { event in
          r.clock.readerInteracted()
          if paper.guided {
            switch event {
            case .first: r.paper.panelMode = false
            case .second(let tap): turn(tap.location.x < size.width / 2 ? -sign : sign)
            }
            return
          }
          switch event {
          case .first(let tap): zoom(r.zoom > 1 ? 1 : 2.5, in: size, anchor: tap.location)
          case .second(let tap):
            if paper.edges, paper.size == "Fit page", !focus, r.zoom == 1,
              tap.location.x < size.width / 4 || tap.location.x > size.width * 0.75
            {
              turn(tap.location.x < size.width / 2 ? -sign : sign)
            } else {
              withAnimation(reduce ? nil : .smooth(duration: 0.22)) { focus.toggle() }
            }
          }
        }
      )
      .simultaneousGesture(
        MagnifyGesture().onChanged { value in
          guard r.canZoom else { return }
          if pinch == nil {
            pinch = r.zoom
            cancel()
          }
          zoom(
            (pinch ?? 1) * value.magnification, in: size,
            anchor: CGPoint(
              x: size.width * value.startAnchor.x, y: size.height * value.startAnchor.y))
        }.onEnded { _ in pinch = nil }
      )
      .gesture(ReaderWheel(enabled: r.canZoom) { delta, point, control in
        r.clock.readerInteracted()
        if control {
          zoom(r.zoom * exp(delta.y / 300), in: size, anchor: point)
        } else if r.zoom > 1 {
          pan(CGSize(width: r.offset.width + delta.x, height: r.offset.height + delta.y), size)
        }
      })
      .simultaneousGesture(LongPressGesture().onEnded { _ in
        if !r.loading, direction == 0, !r.visible.isEmpty { exporting = true }
      }, isEnabled: art)
      .simultaneousGesture(drag(size), isEnabled: paper.guided || paper.size == "Fit page")
      .onChange(of: dragging) {
        if !dragging && !settling {
          origin = nil
          if direction != 0 { settle(false) }
        }
      }
      .accessibilityAction(named: Text(paper.guided ? "Next panel" : "Next page")) { turn(1) }
      .accessibilityAction(named: Text(paper.guided ? "Previous panel" : "Previous page")) { turn(-1) }
  }
  private func drag(_ size: CGSize) -> some Gesture {
    DragGesture(minimumDistance: 8).updating($dragging) { _, state, _ in state = true }.onChanged {
      v in
      r.clock.readerInteracted()
      guard !paper.guided, pinch == nil, !settling, paper.size == "Fit page" else { return }
      let dx = v.translation.width
      if r.zoom > 1 {
        if origin == nil { origin = r.offset }
        if let origin {
          pan(CGSize(width: origin.width + dx, height: origin.height + v.translation.height), size)
        }
        return
      }
      guard abs(dx) > abs(v.translation.height), style == "flip" else { return }
      let delta = dx < 0 ? sign : -sign
      guard can(delta) else {
        direction = 0
        fraction = 0
        return
      }
      grab = min(1, max(0, v.startLocation.y / max(1, size.height)))
      direction = delta
      fraction = min(1, abs(dx) / max(1, size.width))
    }.onEnded { v in
      origin = nil
      if paper.guided {
        let dx = v.translation.width
        if abs(dx) > max(32, abs(v.translation.height)) { turn(dx < 0 ? sign : -sign) }
        return
      }
      guard pinch == nil, !settling, r.zoom == 1, paper.size == "Fit page" else { return }
      let dx = v.translation.width
      let velocity = v.velocity.width
      let limit = style == "flip" ? size.width * (r.visible.count == 2 ? 0.15 : 0.30) : 48
      let commit =
        abs(dx) > abs(v.translation.height) && (abs(dx) > limit || abs(velocity) > 350)
        && (abs(velocity) < 350 || dx * velocity > 0)
      if commit { turn(dx < 0 ? sign : -sign) } else { settle(false) }
    }
  }
  private func zoom(_ factor: Double, in size: CGSize, anchor: CGPoint? = nil) {
    guard r.canZoom else { return }
    cancel()
    r.clock.readerInteracted()
    let next = min(6, max(1, factor))
    let ratio = next / r.zoom
    let x = (anchor?.x ?? size.width / 2) - size.width / 2
    let y = (anchor?.y ?? size.height / 2) - size.height / 2
    r.zoom = next
    pan(
      CGSize(width: x + (r.offset.width - x) * ratio, height: y + (r.offset.height - y) * ratio),
      size)
    r.sharpen()
  }
  private func pan(_ point: CGSize, _ size: CGSize) {
    var width = size.width
    var height = size.height
    if r.visible.count == 1, let image = r.visible.first?.image, image.size.width > 0,
      image.size.height > 0
    {
      let ratio = min(width / image.size.width, height / image.size.height)
      width = image.size.width * ratio
      height = image.size.height * ratio
    }
    let x = max(0, width * r.zoom - size.width) / 2
    let y = max(0, height * r.zoom - size.height) / 2
    r.offset = CGSize(width: min(x, max(-x, point.width)), height: min(y, max(-y, point.height)))
  }
  private func can(_ d: Int) -> Bool {
    !r.loading && !settling && !r.visible.isEmpty && (
      (paper.guided && r.panels.indices.contains(r.panelIndex + d))
        || (d > 0 ? r.next < r.count : r.page > 0))
  }
  private func turn(_ d: Int) {
    guard can(d) else { return }
    let n = d > 0 ? r.next : r.previous
    if paper.guided {
      if r.panels.indices.contains(r.panelIndex + d) {
        r.panelIndex += d
      } else {
        r.load(n, fade: !reduce && style != "none", backward: d < 0)
      }
      return
    }
    if style == "flip", paper.size == "Fit page", r.zoom == 1 {
      direction = d
      if r.cached(n).isEmpty {
        let token = turnID
        settling = true
        r.prepareTurn(n) { success in
          guard token == turnID else { return }
          settling = false
          if success {
            settle(true)
          } else {
            cancel()
            r.load(n)
          }
        }
      } else {
        settle(true)
      }
    } else {
      cancel()
      r.load(n, fade: style == "fade")
    }
  }
  private func cancel() {
    r.cancelPreparation()
    turnID = UUID()
    settling = false
    direction = 0
    grab = 0.8
    fraction = 0
  }
  private func settle(_ commit: Bool) {
    guard direction != 0, !settling else { return }
    settling = true
    let token = turnID
    let n = direction > 0 ? r.next : r.previous
    Task { @MainActor in
      // Give a button-initiated turn one frame to mount the stationary leaf.
      if fraction == 0 && commit { try? await Task.sleep(for: .milliseconds(17)) }
      guard token == turnID else { return }
      withAnimation(reduce ? nil : .easeOut(duration: 0.32)) {
        fraction = commit ? 1 : 0
      } completion: {
        guard token == turnID else { return }
        if commit { r.load(n) }
        cancel()
      }
    }
  }
}

// Restrict this recognizer to indirect scrolling so touch drags still turn pages.
private struct ReaderWheel: UIGestureRecognizerRepresentable {
  let enabled: Bool
  let scroll: (CGPoint, CGPoint, Bool) -> Void

  func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
    let pan = UIPanGestureRecognizer()
    pan.allowedTouchTypes = []
    pan.allowedScrollTypesMask = .all
    pan.isEnabled = enabled
    return pan
  }

  func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
    pan.isEnabled = enabled
  }

  func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
    guard pan.state == .began || pan.state == .changed else { return }
    scroll(pan.translation(in: pan.view), context.converter.localLocation, pan.modifierFlags.contains(.control))
    pan.setTranslation(.zero, in: pan.view)
  }
}


struct ReaderChapters: View {
  @Environment(\.accent) private var accent
  let reader: LibraryPages
  let jump: (Int, Int) -> Void
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      let current = reader.chapter(at: reader.page)
      List {
        ForEach(reader.book.files.indices, id: \.self) { i in
          if reader.showFiles {
            row(reader.fileTitle(i), file: i, page: 0, selected: i == reader.file && current == nil)
          }
          if i == reader.file {
            ForEach(reader.contents.starts.keys.sorted(), id: \.self) { n in
              row(reader.contents.starts[n] ?? "", file: i, page: n, selected: current == n)
            }
            if reader.indexing { ProgressView("Reading contents…") }
            else if reader.indexError { Text("Some chapter information is unavailable.") }
            else if reader.ext != "cbz", reader.scanned < reader.count {
              ProgressView("Looking for headings…", value: Double(reader.scanned), total: Double(reader.count))
            } else if !reader.hasContents { Text("No chapters found.") }
          }
        }
      }
      .navigationTitle("Chapters")
      .toolbar { Button("Close", systemImage: "xmark") { dismiss() } }
      .task(id: reader.loading) { await reader.scanHeadings() }
    }
  }

  private func row(_ title: String, file: Int, page: Int, selected: Bool) -> some View {
    Button { jump(file, page); dismiss() } label: {
      HStack {
        Text(title)
        Spacer()
        if file == reader.file { Text("\(page+1)").monospacedDigit() }
        if selected { Image(systemName: "checkmark") }
      }
    }
    .foregroundStyle(selected ? accent : Color.primary)
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}
