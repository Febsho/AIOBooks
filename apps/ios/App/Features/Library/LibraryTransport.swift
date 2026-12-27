import AIOBooksKit
import SwiftUI

struct AudioPlayerView: View {
  let item: LibraryItem
  var initialBookmark: Bookmark? = nil
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.reducedMotion) private var reduce
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.dynamicTypeSize) private var type
  // The position travels with the sheet, so the sheet cannot open with a stale one.
  @State private var club: ClubSheet?
  @State private var chapters = false
  @State private var details = false
  @State private var bookmarks = false
  @State private var note: String?
  @State private var noteID = UUID()
  @Environment(Theme.self) private var theme
  @AppStorage("aio.volume") private var volume = 1.0

  @State private var tone = Color(white: 0.3)

  private var p: PlaybackController { model.playback }
  private var design: PlayerDesign { PlayerDesign(rawValue: theme.prefs.player) ?? .classic }
  var body: some View {
    GeometryReader { geo in
      let viewport = AdaptiveLayout(size: geo.size)
      let wide = viewport.isWide && viewport.isLandscape && !type.isAccessibilitySize
      let width = wide
        ? max(1, min(420, geo.size.width * 0.4, geo.size.height - 48))
        : max(1, min(460, geo.size.width - 56, max(132, geo.size.height - 448)))
      let layout = wide ? AnyLayout(HStackLayout(spacing: 28)) : AnyLayout(VStackLayout(spacing: 14))
      ScrollView {
        VStack(spacing: 14) {
          if p.recovery != nil {
            VStack(spacing: 8) {
              Label("I fell asleep", systemImage: "moon.zzz.fill").font(.headline)
              Button(p.recovery?.automatic == true
                ? "Back to your last action" : "Back to where you set the timer") { p.recover() }
                .buttonStyle(.borderedProminent).tint(.indigo).multilineTextAlignment(.center)
              ViewThatFits(in: .horizontal) {
                HStack { rewindChoices }
                VStack { rewindChoices }
              }
              Button("Keep current position") { p.dismissRecovery() }.frame(minHeight: 44)
            }
            .font(.subheadline).padding().frame(maxWidth: .infinity)
            .background(.white.opacity(0.09), in: .rect(cornerRadius: 18))
          }
          layout {
            PlayerArtwork(item: item, design: design, playing: p.playing, width: width)
              .shadow(color: .black.opacity(0.28), radius: 14, y: 8)
              .padding(.bottom, wide ? 0 : 8)
            VStack(spacing: 14) {
              if design != .spotify && design != .minimal { SoundWave(playing: p.playing) }
              metadata
              ChapterPosition(p: p, chapters: $chapters)
              TogetherLine(item: item.id)
              HStack {
                Spacer()
                Button("Back \(Int(p.skip)) seconds", systemImage: "gobackward.\(Int(p.skip))") { p.seek(-p.skip) }
                  .frame(minWidth: 44, minHeight: 44)
                Spacer()
                PlayPause(p: p).font(.system(size: design == .spotify ? 30 : 48)).frame(width: 68, height: 66)
                  .foregroundStyle(design == .spotify ? Color.black : .white)
                  .background { if design == .spotify { Circle().fill(.white) } }
                  .contentTransition(.symbolEffect(.replace))
                  .overlay { SleepRing(remaining: p.sleepRemaining, running: p.timer != 0).frame(width: 78, height: 78) }
                  .sensoryFeedback(.impact, trigger: p.playing)
                Spacer()
                ForwardButton(p: p)
                Spacer()
              }.font(.system(size: 32, weight: .medium)).labelStyle(.iconOnly)
              HStack {
                Image(systemName: "speaker.fill")
                PlayerRail(value: $volume, label: "Volume", description: volume.formatted(.percent))
                  .onChange(of: volume) { p.volume(volume) }
                Image(systemName: "speaker.wave.3.fill")
              }.font(.footnote).foregroundStyle(.secondary)
              options
              // The recovery and download controls inside use system button styles.
              SwitchFormatButton(item: item)
              if !p.status.isEmpty { Text(p.status).font(.caption).accessibilityAddTraits(.updatesFrequently) }
              if p.status == "Finished" || p.status == "Sleep timer ended" {
                if let next = p.nextTitle {
                  Button("Up next: \(next.title)", systemImage: "arrow.right.circle") {
                    model.requestTitle(ContinueWriter.token(account: model.accountID, id: next.id))
                  }.buttonStyle(.glass)
                } else if let next = p.nextCatalogBook {
                  Button("Up next: \(next.title)", systemImage: "arrow.right.circle") {
                    model.requestCatalogBook(next)
                  }.buttonStyle(.glass)
                }
              }
              if let error = model.downloadErrors[item.id] { Text(error).font(.caption) }
            }.frame(maxWidth: wide ? 460 : .infinity)
          }
        }
        .padding(.horizontal, 16).padding(.top, 24).padding(.bottom, 12)
        .frame(maxWidth: wide ? 960 : 540, minHeight: geo.size.height).frame(maxWidth: .infinity)
      }.scrollBounceBehavior(.basedOnSize)
        .overlay(alignment: .bottom) {
          if let note { BookmarkNote(note: note).padding(.bottom, 12).padding(.horizontal, 24) }
        }
    }
    .foregroundStyle(.white).tint(.white).buttonStyle(.plain)
    .background {
      Color(white: design == .minimal ? 0.04 : 0.14).overlay {
        if design == .spotify {
          LinearGradient(colors: [tone.opacity(0.75), tone.opacity(0.25), .black],
                         startPoint: .top, endPoint: .bottom)
        } else if design != .minimal, let image = p.artwork, !opaque {
          GeometryReader { geo in
            Image(uiImage: image).resizable().scaledToFill()
              .frame(width: geo.size.width, height: geo.size.height)
              .scaleEffect(1.3).blur(radius: 65).overlay(.black.opacity(0.52))
          }.clipped()
        }
      }.ignoresSafeArea()
    }
    .task(id: p.artwork) {
      guard let image = p.artwork else { return }
      if let first = await model.covers.palette(image: image).first { tone = first.color }
    }
    .background { SleepShake(enabled: p.timer != 0 || p.recovery != nil, action: p.extendSleep) }
    .onAppear { if let initialBookmark { note = initialBookmark.text; noteID = UUID() } }
    .task(id: noteID) {
      guard note != nil else { return }
      do { try await Task.sleep(for: .seconds(4)) } catch { return }
      note = nil
    }
    .onChange(of: model.settings.values.entries["title." + item.id]) {
      let prefs: TitlePreferences? = model.settings.values.get("title." + item.id)
      p.applySpeed(prefs?.speed ?? Double(Preferences.load().speed) ?? 1)
    }
    .accessibilityAction(.escape) { dismiss() }
    .sheet(item: $club) { sheet in
      ClubView(book: ClubTitle(item), position: sheet.position)
    }
    .sheet(isPresented: $chapters) { ChapterList(p: p) }
    .sheet(isPresented: $bookmarks) { PlayerBookmarks(p: p, jump: jump) }
    .sheet(isPresented: $details) {
      NavigationStack {
        List {
          Text(item.title).font(.headline)
          if !item.author.isEmpty { Text(item.author) }
          ForEach(item.facets.keys.sorted(), id: \.self) { key in
            if let value = item.facets[key], !value.isEmpty { LabeledContent(key.capitalized, value: value) }
          }
          Section("Files") {
            ForEach(item.files.indices, id: \.self) { Text(item.files[$0].name) }
          }
        }.readableContent().navigationTitle("Book details").navigationBarTitleDisplayMode(.inline)
          .toolbar { Button("Done") { details = false } }
      }
    }
  }

  private func jump(_ mark: Bookmark) {
    p.jump(mark)
    note = mark.text
    noteID = UUID()
  }

  private var rewindChoices: some View {
    ForEach([5, 10, 15], id: \.self) { minutes in
      Button("−\(minutes) min") { p.recover(minutesBack: minutes) }
        .buttonStyle(.bordered).frame(minHeight: 44)
        .accessibilityLabel("Go back \(minutes) minutes from where playback stopped")
    }
  }

  private var metadata: some View {
    HStack {
      VStack(alignment: .leading, spacing: 3) {
        Text(item.title).font(.title3.bold()).accessibilityAddTraits(.isHeader)
        Text(item.author).font(.title3).foregroundStyle(.secondary).lineLimit(type.isAccessibilitySize ? nil : 1)
      }.lineLimit(type.isAccessibilitySize ? nil : 2)
      Spacer()
      Menu {
        Toggle("Skip silence (offline only)", isOn: Bindable(theme).prefs.skipSilence)
        Picker("Player design", systemImage: "paintbrush", selection: Bindable(theme).prefs.player) {
          ForEach(PlayerDesign.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
        }.pickerStyle(.menu)
        Button("Book club", systemImage: "person.2") {
          club = ClubSheet(position: .audio(p))
        }
        Button("Book details", systemImage: "info.circle") { details = true }
        FinishTitleButton(item: item)
        DownloadActions(item: item)
        Button("Bookmarks", systemImage: "bookmark") { bookmarks = true }
        if p.sections > 1 {
          Button("Chapters", systemImage: "list.bullet") { chapters = true }
          Button("Previous chapter", systemImage: "backward.end.fill") { p.jump(p.index - 1) }
            .disabled(p.index == 0)
          Button("Next chapter", systemImage: "forward.end.fill") { p.jump(p.index + 1) }
            .disabled(p.index + 1 >= p.sections)
        }
        Button("Stop and close", systemImage: "stop.fill", role: .destructive) {
          p.stop()
          dismiss()
        }
      } label: {
        Image(systemName: "ellipsis").font(.headline).frame(width: 34, height: 34)
          .background(.white.opacity(0.16), in: Circle()).frame(width: 44, height: 44)
      }.accessibilityLabel("Player options")
    }
  }

  private var options: some View {
    HStack(alignment: .top, spacing: 0) {
      Menu {
        Picker("Playback speed", selection: Binding(get: { p.state.speed }, set: p.speed)) {
          ForEach(PlayerState.speeds, id: \.self) { rate in Text(rate.formatted() + "×").tag(rate) }
        }
      } label: {
        Image(systemName: "gauge.with.dots.needle.67percent").frame(height: 44)
      }.accessibilityLabel("Playback speed").accessibilityValue(p.state.speed.formatted() + "×")
        .frame(maxWidth: .infinity)
      VStack(spacing: 0) {
        Menu {
          Picker("Sleep timer", selection: Binding(get: { p.timer }, set: p.sleep)) {
            Text("Off").tag(0)
            ForEach([10, 15, 20, 30, 45, 60], id: \.self) { n in Text("\(n) min").tag(n) }
            Text("End of chapter").tag(-1)
          }
        } label: {
          Image(systemName: p.timer == 0 ? "moon" : "moon.fill").frame(height: 44)
        }.accessibilityLabel("Sleep timer")
        Group {
          switch p.state.sleepTimer {
          case .off: Text("00:00").hidden()
          case .deadline(let end):
            TimelineView(.periodic(from: .now, by: 1)) { time in
              Text(libraryTime(end.timeIntervalSince(time.date)))
            }
          case .endOfTrack: Text(libraryTime(p.sleepRemaining))
          }
        }.font(.caption2.monospacedDigit())
      }.frame(maxWidth: .infinity)
      Button("Bookmarks", systemImage: "bookmark") { bookmarks = true }
        .labelStyle(.iconOnly).frame(maxWidth: .infinity, minHeight: 44)
      if p.sections > 1 {
        Button("Chapters", systemImage: "list.bullet") { chapters = true }
          .labelStyle(.iconOnly).frame(maxWidth: .infinity, minHeight: 44)
      }
    }.font(.title2)
  }
}

private struct ChapterList: View {
  let p: PlaybackController
  @Environment(\.dismiss) private var dismiss
  @State private var choosing = false
  var body: some View {
    NavigationStack {
      VStack(alignment: .leading, spacing: 6) {
        Text(p.chapterSource).font(.footnote).foregroundStyle(.secondary)
        Button("Choose edition…") { choosing = true }.disabled(p.state.timeline == nil)
      }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
        .sheet(isPresented: $choosing) {
          if let item = p.current, let length = p.state.timeline?.duration {
            EditionPicker(p: p, duration: length, query: BookChapters.mainTitle(item.title) + " " + item.author)
              .id(item.id)
          }
        }
      ScrollViewReader { proxy in
        List(0..<p.sections, id: \.self) { i in
          Button {
            p.jump(i)
            dismiss()
          } label: {
            HStack {
              if i == p.index { Image(systemName: "waveform") }
              VStack(alignment: .leading, spacing: 4) {
                Text(p.title(i)).fontWeight(i == p.index ? .semibold : .regular)
                if let chapter = p.state.timeline?.chapters[i] {
                  Text(libraryTime(chapter.start)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
              }
              Spacer()
              if let d = p.state.section(i, trackDuration: i == p.index ? p.duration : 0)?.duration, d > 0 {
                Text(libraryTime(d)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
              }
            }.padding(.vertical, 8).contentShape(Rectangle())
          }.buttonStyle(.plain).id(i)
            .listRowBackground(i == p.index ? Color.white.opacity(0.1) : Color.clear)
            .accessibilityAddTraits(i == p.index ? .isSelected : [])
        }.readableContent().listStyle(.plain).onAppear { proxy.scrollTo(p.index, anchor: .center) }
      }.navigationTitle("Chapters").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Close chapters", systemImage: "xmark") { dismiss() } }
    }.presentationDragIndicator(.visible)
  }
}

/// The bookmarks of the audiobook, and a new one for the current position.
private struct PlayerBookmarks: View {
  let p: PlaybackController
  let jump: (Bookmark) -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var draft: Bookmark?

  var body: some View {
    NavigationStack {
      List {
        if let item = p.current {
          let marks = model.account.bookmarks.bookmarks(of: item.id)
          if !marks.isEmpty {
            TimelineBookmarkRows(marks: marks,
              selected: { $0.file == p.location.file && abs(Double($0.page) - p.location.seconds) < 2 },
              jump: { dismiss(); jump($0) }, edit: { draft = $0 }, delete: { mark in
                model.account.change(model) { $0.remove(mark.id) }
              })
          }
        }
      }.readableContent()
      .listStyle(.plain)
      .overlay {
        if let item = p.current, model.account.bookmarks.bookmarks(of: item.id).isEmpty {
          ContentUnavailableView("No bookmarks yet", systemImage: "bookmark",
                                 description: Text("Tap + to remember this moment, with a note if you like."))
        }
      }
      .navigationTitle("Bookmarks").navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) { Button("Close bookmarks", systemImage: "xmark") { dismiss() } }
        ToolbarItem(placement: .primaryAction) {
          Button("Add bookmark", systemImage: "plus", action: add)
            .disabled(!p.duration.isFinite || p.duration <= 0 || p.duration > Double(Int32.max))
        }
      }
      .sheet(item: $draft) { mark in
        let adding = !model.account.bookmarks.bookmarks(of: mark.item).contains { $0.id == mark.id }
        BookmarkEditor(bookmark: mark, adding: adding) { note in
          model.account.change(model) {
            if adding {
              var value = mark
              value.text = note
              $0.add(value)
            } else { $0.edit(mark.id, text: note) }
          }
        }
      }
    }.presentationDetents([.medium, .large]).presentationDragIndicator(.visible)
  }

  private func add() {
    guard let item = p.current else { return }
    let time = max(0, min(p.duration, p.location.seconds))
    draft = Bookmark(item: item.id, file: p.location.file, page: Int(time.rounded(.down)),
                     count: Int(p.duration.rounded(.up)), label: p.title(p.index) + " · " + libraryTime(time), text: "")
  }
}

private struct EditionPicker: View {
  let p: PlaybackController
  let duration: Double
  @State var query: String
  @State private var results = [BookChapters.Edition]()
  @State private var selection: BookChapters.Edition?
  @State private var searching = false
  @State private var message = ""
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        Button("Use file chapters") {
          p.useFileChapters()
          dismiss()
        }
        if !p.canSearchEditions {
          Text("Go online and enable “Look up chapters online” in Settings to search.")
        } else {
          if searching || selection != nil { ProgressView() }
          if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
          ForEach(results) { edition in
            Button { selection = edition } label: { row(edition) }.buttonStyle(.plain)
          }
        }
      }.readableContent()
      .disabled(selection != nil)
      .navigationTitle("Choose edition").navigationBarTitleDisplayMode(.inline)
      .toolbar { Button("Cancel") { dismiss() } }
      .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Title or author")
      .task(id: query) { await search() }
      .task(id: selection?.id) {
        guard let selection else { return }
        do {
          try await p.chooseEdition(selection)
          dismiss()
        } catch {
          message = "Couldn’t load chapters for this edition. Try another edition."
          self.selection = nil
        }
      }
    }
  }

  private func row(_ edition: BookChapters.Edition) -> some View {
    let delta = edition.duration - duration
    let difference = (delta > 0 ? "+" : delta < 0 ? "−" : "") + libraryTime(abs(delta))
    return VStack(alignment: .leading, spacing: 4) {
      Text(edition.title).font(.headline)
      if !edition.subtitle.isEmpty { Text(edition.subtitle) }
      Text(edition.authors.isEmpty ? "Unknown author" : edition.authors.joined(separator: ", "))
      Text(edition.narrator.isEmpty ? "Unknown narrator" : "Narrated by " + edition.narrator)
      Text([edition.language.capitalized, "Audible." + edition.store.rawValue,
            libraryTime(edition.duration) + " (" + difference + ")"].joined(separator: " · "))
        .foregroundStyle(.secondary)
      if abs(delta) > BookChapters.tolerance(duration) {
        Text("Chapters may be shifted.").foregroundStyle(.orange)
      }
    }.font(.subheadline).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
  }

  private func search() async {
    results = []
    message = ""
    searching = false
    let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard p.canSearchEditions, !term.isEmpty else { return }
    searching = true
    do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
    async let german = try? ChapterLookup.search(term, store: .de)
    async let american = try? ChapterLookup.search(term, store: .com)
    let (de, us) = await (german, american)
    guard !Task.isCancelled else { return }
    searching = false
    var seen = Set<String>()
    results = ((de ?? []) + (us ?? [])).filter { seen.insert($0.id).inserted }
      .sorted { abs($0.duration - duration) < abs($1.duration - duration) }
    if de == nil || us == nil { message = "Couldn’t search all stores. Try again." }
    else if results.isEmpty { message = "No editions found." }
  }
}

private struct ChapterPosition: View {
  let p: PlaybackController
  @Binding var chapters: Bool
  @State private var preview: Double?
  var body: some View {
    let timeline = p.state.timeline
    let length = timeline?.duration ?? p.duration
    let t = min(length, preview ?? timeline?.elapsed(at: p.location) ?? p.location.seconds)
    VStack(spacing: 0) {
      PlayerRail(value: Binding(get: { t / max(0.001, length) }, set: { preview = $0 * length }),
                 label: timeline == nil ? "Track position" : "Book position",
                 description: libraryTime(t), step: 5 / max(1, length), timeline: timeline) {
        if let preview {
          p.go(timeline?.location(at: preview) ?? .init(file: p.location.file, seconds: preview))
          self.preview = nil
        }
      }.disabled(length <= 0)
        .onChange(of: length) { preview = nil }
      HStack {
        Text(libraryTime(t))
        Spacer()
        Text("−" + libraryTime(length - t))
      }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
      if p.sections > 1 {
        HStack(spacing: 0) {
          Button("Previous chapter", systemImage: "backward.end.fill") { p.jump(p.index - 1) }
            .labelStyle(.iconOnly).frame(width: 44, height: 44).disabled(p.index == 0)
          Button { chapters = true } label: {
            HStack(spacing: 5) {
              Text(p.title(p.index)).lineLimit(1)
              Image(systemName: "chevron.down").font(.caption2)
            }.frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
          }.accessibilityHint("Show chapters")
          Button("Next chapter", systemImage: "forward.end.fill") { p.jump(p.index + 1) }
            .labelStyle(.iconOnly).frame(width: 44, height: 44).disabled(p.index + 1 >= p.sections)
        }.font(.subheadline.weight(.medium))
      }
    }
  }
}

private struct PlayerRail: View {
  @Binding var value: Double
  let label: String
  let description: String
  var step = 0.05
  var timeline: PlaybackTimeline? = nil
  var commit: () -> Void = {}
  @GestureState private var dragging = false
  @Environment(\.reducedMotion) private var reduce

  var body: some View {
    GeometryReader { geo in
      Capsule().fill(.white.opacity(0.24))
        .overlay(alignment: .leading) {
          Capsule().fill(.white.opacity(0.85)).frame(width: geo.size.width * min(1, max(0, value)))
        }
        .mask {
          Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            guard let timeline else { return }
            context.blendMode = .destinationOut
            var last = 0.0
            for chapter in timeline.chapters.dropFirst() {
              let x = size.width * chapter.start / timeline.duration
              guard x - last >= 4, size.width - x >= 4 else { continue }
              context.fill(Path(CGRect(x: x - 1, y: 0, width: 2, height: size.height)), with: .color(.white))
              last = x
            }
          }
        }
        .frame(height: dragging ? 10 : 4).animation(reduce ? nil : .smooth(duration: 0.18), value: dragging)
        .frame(maxHeight: .infinity).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).updating($dragging) { _, flag, _ in flag = true }
          .onChanged { event in value = min(1, max(0, event.location.x / max(1, geo.size.width))) }
          .onEnded { _ in commit() })
    }.frame(height: 44)
      .accessibilityElement().accessibilityLabel(label).accessibilityValue(description)
      .accessibilityAdjustableAction { direction in
        value = min(1, max(0, value + (direction == .increment ? step : -step)))
        commit()
      }
  }
}

private struct PlayPause: View {
  let p: PlaybackController
  var body: some View {
    Button(p.playing ? "Pause" : "Play", systemImage: p.playing ? "pause.fill" : "play.fill") {
      p.toggle()
    }.frame(minWidth: 44, minHeight: 44)
  }
}

private struct ForwardButton: View {
  let p: PlaybackController
  var body: some View {
    Button("Forward \(Int(p.skip)) seconds", systemImage: "goforward.\(Int(p.skip))") { p.seek(p.skip) }
      .frame(minWidth: 44, minHeight: 44)
  }
}

struct MiniPlayerView: View {
  @Environment(AppModel.self) private var model
  @Environment(\.tabViewBottomAccessoryPlacement) private var placement
  @Environment(\.coverNamespace) private var zoom
  private var p: PlaybackController { model.playback }
  var body: some View {
    if let item = p.accessory {
      let inline = placement == .inline
      let audio = item.kind == .audio
      HStack(spacing: 0) {
        Button {
          if audio { model.router.media = .init(item: item, source: "mini") }
          else { model.open(item) }
        } label: {
          HStack(spacing: 9) {
            item.artwork(pixelLimit: 160).frame(width: audio ? (inline ? 30 : 36) : (inline ? 20 : 24))
              .modifier(MiniSource(namespace: zoom))
            VStack(alignment: .leading, spacing: 1) {
              Text(item.title).font(.subheadline.weight(.semibold))
              if !inline {
                Text(audio ? (p.sections > 1 ? p.title(p.index) : item.author) : "Page \(p.readPage + 1)")
                  .font(.caption).foregroundStyle(.secondary)
              }
            }.lineLimit(1)
          }.frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
        }.accessibilityHint(audio ? "Expand player" : "Open reader")
        if audio {
          PlayPause(p: p)
          ForwardButton(p: p)
        }
      }.buttonStyle(.plain).labelStyle(.iconOnly).font(.title3).padding(.horizontal, inline ? 6 : 12)
        .contextMenu {
          if audio { Button("Stop and close", systemImage: "stop.fill") { p.stop() } }
          else { Button("Close book", systemImage: "xmark") { p.reading = nil } }
        }
    }
  }
}

private struct MiniSource: ViewModifier {
  let namespace: Namespace.ID?
  func body(content: Content) -> some View {
    if let namespace { content.matchedTransitionSource(id: "mini", in: namespace) } else { content }
  }
}

private struct ClubSheet: Identifiable {
  let id = UUID()
  let position: ClubPosition?
}
