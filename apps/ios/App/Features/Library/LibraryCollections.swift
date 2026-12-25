import AIOBooksKit
import SwiftUI

struct FinishTitleButton: View {
  let item: LibraryItem
  @Environment(AppModel.self) private var model

  var body: some View {
    let finished = model.saved.isFinished(item)
    Button(finished ? "Mark as not finished" : "Mark as finished",
           systemImage: finished ? "checkmark.circle.badge.xmark" : "checkmark.circle") {
      model.saved.mark(item, finished: !finished, model: model)
    }
  }
}

struct FinishedTitlesView: View {
  @State private var list = TitleList(title: "Finished this year", source: .finished)
  var body: some View { TitleListView(list: list) }
}

struct LibraryTitleRail: View {
  let title: String
  let items: [LibraryItem]
  let source: String
  /// What the heading opens.
  let list: TitleList.Source
  var note = ""
  @Environment(AppModel.self) private var model
  @State private var actions = LibraryActionState()
  @Environment(\.adaptiveLayout) private var layout
  @ScaledMetric(relativeTo: .body) private var width = 118.0

  var body: some View {
    if !items.isEmpty {
      VStack(alignment: .leading, spacing: 8) {
        ShelfHeading(title, note: note) { model.router.push(.titles(TitleList(title: title, source: list))) }
        ScrollView(.horizontal) {
          LazyHStack(alignment: .top, spacing: 14) {
            ForEach(items.prefix(24), id: \.id) { item in
              LibraryTile(item: item, source: source + "/" + item.id, state: actions).frame(width: layout.coverWidth(width, maximum: 200))
            }
          }
        }.scrollIndicators(.hidden).scrollClipDisabled()
      }.libraryActions(actions)
    }
  }
}

extension AppModel {
  /// All titles with what the rules of automatic collections ask about.
  func ruleFacts(now: Int64 = ProfileSettings.now) -> [(item: LibraryItem, facts: CollectionRule.Facts)] {
    let finished = Dictionary(saved.finished.map { ($0.key, $0.at) }, uniquingKeysWith: { first, _ in first })
    return titles.map { item in
      let mark = positions[item.id].flatMap { $0.reset == true || $0.at == 0 ? nil : $0 }
      var status: CollectionRule.Status = mark == nil ? .new : .started
      if let at = finished[SavedLibrary.key(title: item.title, author: item.author)],
         mark.map({ $0.done >= 0.95 || $0.at < at + 60_000 }) ?? true { status = .finished }
      return (item, .init(status: status, opened: mark?.at ?? 0, versions: versions(of: item).count, now: now))
    }
  }

  func matches(_ rule: CollectionRule) -> [LibraryItem] {
    ruleFacts().filter { rule.matches($0.item, $0.facts) }.map(\.item).sorted { $0.addedAt > $1.addedAt }
  }

  /// Changes the collection as it is now, not as a page showed it earlier.
  /// - Returns: False when it was deleted meanwhile.
  @discardableResult func updateCollection(_ id: UUID, _ change: (inout BookCollection) -> Void) -> Bool {
    guard var collection = settings.values.collections.first(where: { $0.id == id }) else { return false }
    change(&collection)
    saveCollection(collection)
    return true
  }

  func replaceInCollections(_ deleted: String, with versions: [String]) {
    for var collection in settings.values.collections where collection.replace(deleted, with: versions) {
      saveCollection(collection)
    }
  }

  /// The titles added by hand, then those the rule finds.
  func items(in collection: BookCollection) -> [LibraryItem] {
    let byID = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    var seen = Set<String>()
    return grouped((collection.items.compactMap { byID[$0] }.map(current) + (collection.rule.map(matches) ?? []))
      .filter { seen.insert($0.id).inserted })
  }
}

/// The icon names shared by all clients, as symbols.
func collectionSymbol(_ icon: String?) -> String {
  let symbols = ["bolt": "bolt.fill", "shield": "shield.fill", "star": "star.fill", "palette": "paintpalette.fill",
                 "flame": "flame.fill", "moon": "moon.fill", "book": "book.fill", "search": "magnifyingglass",
                 "wand": "wand.and.stars", "planet": "globe.americas.fill", "ghost": "theatermasks.fill",
                 "heart": "heart.fill", "person": "person.fill", "sparkles": "sparkles", "hourglass": "hourglass",
                 "circle": "circle.dashed", "check": "checkmark.circle.fill"]
  return icon.flatMap { symbols[$0] } ?? "sparkles"
}

private struct CollectionFan: View {
  let items: [LibraryItem]

  var body: some View {
    let covers = Array(items.prefix(4))
    ZStack {
      if covers.isEmpty {
        RoundedRectangle(cornerRadius: 10)
          .strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
          .frame(width: 66, height: 99).overlay { Image(systemName: "books.vertical").foregroundStyle(.secondary) }
      }
      ForEach(Array(covers.enumerated().reversed()), id: \.element.id) { index, item in
        let place = Double(index) - Double(covers.count - 1) / 2
        item.artwork(pixelLimit: 240, fixedRatio: 2 / 3).frame(width: 66, height: 99)
          .rotationEffect(.degrees(place * 7)).offset(x: place * 24, y: abs(place) * 4)
      }
    }
    .frame(height: 116).frame(maxWidth: .infinity).accessibilityHidden(true)
  }
}

struct CollectionCard: View {
  let collection: BookCollection
  @Environment(AppModel.self) private var model
  @Environment(\.accent) private var accent
  @State private var items: [LibraryItem]?

  private struct Key: Equatable {
    let collection: BookCollection
    let library: [LibraryItem]
    let opened: Int
    let finished: Int
  }

  var body: some View {
    NavigationLink(value: Route.collection(collection.id)) {
      VStack(alignment: .leading, spacing: 8) {
        CollectionFan(items: items ?? [])
        Text(collection.name).font(.headline).lineLimit(1)
        HStack(spacing: 5) {
          if collection.rule != nil {
            Image(systemName: collectionSymbol(collection.icon)).foregroundStyle(accent).accessibilityLabel("Automatic")
          }
          Text(items.map { "\($0.count) " + ($0.count == 1 ? "title" : "titles") } ?? " ")
        }.font(.caption).foregroundStyle(.secondary)
      }
      .padding(12).frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(.rect(cornerRadius: 20))
      .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
      .accessibilityElement(children: .combine)
    }
    .buttonStyle(.plain)
    // Rules look at every title: evaluate them only when something changed.
    .task(id: Key(collection: collection, library: model.library, opened: model.positions.count,
                  finished: model.saved.finished.count)) { items = model.items(in: collection) }
  }
}

struct CollectionsRail: View {
  @Environment(AppModel.self) private var model
  @State private var creating = false
  @Environment(\.adaptiveLayout) private var layout
  @ScaledMetric(relativeTo: .body) private var width = 176.0

  var body: some View {
    let collections = model.settings.values.collections
    VStack(alignment: .leading, spacing: 8) {
      HStack {
        ShelfHeading("Collections", action: collections.isEmpty ? nil : { model.router.push(.collections) })
        if collections.isEmpty { Spacer() }
        Button("New collection", systemImage: "plus") { creating = true }
          .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
      }
      if collections.isEmpty {
        Text("Group titles yourself or let a rule collect them, for example everything by Marvel.")
          .font(.subheadline).foregroundStyle(.secondary)
      } else {
        ScrollView(.horizontal) {
          LazyHStack(alignment: .top, spacing: 12) {
            ForEach(collections) { CollectionCard(collection: $0).frame(width: layout.coverWidth(width, maximum: 250)) }
          }
        }.scrollIndicators(.hidden).scrollClipDisabled()
      }
    }
    .sheet(isPresented: $creating) { NewCollectionView() }
  }
}

/// All collections.
struct CollectionsView: View {
  @Environment(\.adaptiveLayout) private var layout
  @Environment(AppModel.self) private var model
  @State private var creating = false
  @State private var query = ""

  var body: some View {
    let collections = model.settings.values.collections
      .filter { query.isEmpty || $0.name.localizedStandardContains(query) }
    ScrollView {
      if collections.isEmpty { ContentUnavailableView("No collections", systemImage: "rectangle.stack") }
      LazyVGrid(columns: layout.coverColumns(160, spacing: 12), spacing: 12) {
        ForEach(collections) { CollectionCard(collection: $0) }
      }.padding(16).frame(maxWidth: 1120).frame(maxWidth: .infinity)
    }
    .livingCanvas().searchable(text: $query, prompt: "Find a collection")
    .navigationTitle("Collections").navigationBarTitleDisplayMode(.inline)
    .toolbar { Button("New collection", systemImage: "plus") { creating = true } }
    .sheet(isPresented: $creating) { NewCollectionView() }
  }
}

struct CollectionView: View {
  let id: UUID
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var editing = false
  @State private var editingRule = false
  @State private var deleting = false
  @State private var renaming = false
  @State private var name = ""
  @State private var list: TitleList

  init(id: UUID) {
    self.id = id
    _list = State(initialValue: TitleList(title: "", source: .collection(id)))
  }

  var body: some View {
    if let collection = model.settings.values.collections.first(where: { $0.id == id }) {
      TitleListView(list: list, name: collection.name)
        .toolbar {
          Menu("Collection options", systemImage: "ellipsis.circle") {
            Button("Add or remove titles", systemImage: "checklist") { editing = true }
            if collection.unreadableRule {
              Text("The rule needs a newer version of the app")
            } else {
              Button(collection.rule == nil ? "Fill automatically" : "Edit rule", systemImage: "sparkles") { editingRule = true }
            }
            Button("Rename", systemImage: "pencil") { name = collection.name; renaming = true }
            Button("Delete collection", systemImage: "trash", role: .destructive) { deleting = true }
          }
        }
        .sheet(isPresented: $editing) { CollectionTitlesEditor(id: id) }
        .sheet(isPresented: $editingRule) {
          NavigationStack {
            CollectionRuleEditor(collection: collection) { editingRule = false }
              .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editingRule = false } } }
          }
        }
        .alert("Rename collection", isPresented: $renaming) {
          TextField("Name", text: $name)
          Button("Save") {
            let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !title.isEmpty else { return }
            model.updateCollection(id) { $0.name = String(title.prefix(200)) }
          }
          Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete this collection?", isPresented: $deleting, titleVisibility: .visible) {
          Button("Delete collection", role: .destructive) { dismiss(); model.deleteCollection(collection) }
        } message: { Text("The titles stay in your library.") }
    } else { ContentUnavailableView("Collection unavailable", systemImage: "rectangle.stack") }
  }
}

private struct CollectionTitlesEditor: View {
  let id: UUID
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accent) private var accent
  @State private var query = ""

  var body: some View {
    NavigationStack {
      List {
        if let collection = model.settings.values.collections.first(where: { $0.id == id }) {
          let automatic = Set((collection.rule.map(model.matches) ?? []).map(\.id))
          let titles = model.titles.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
            .filter { query.isEmpty || ($0.title + " " + $0.author).localizedStandardContains(query) }
          ForEach(titles, id: \.id) { item in
            let ids = Set(model.versions(of: item).map(\.id))
            let added = !ids.isDisjoint(with: collection.items)
            Button {
              model.updateCollection(id) {
                if added { $0.items.removeAll(where: ids.contains) } else { $0.items.append(item.id) }
              }
            } label: {
              HStack(spacing: 12) {
                item.artwork(pixelLimit: 180, fixedRatio: 2 / 3).frame(width: 42)
                VStack(alignment: .leading, spacing: 2) {
                  Text(item.title).font(.headline).lineLimit(2)
                  Text(item.author).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                  if automatic.contains(item.id) {
                    Label("Found by the rule", systemImage: "sparkles").font(.caption2).foregroundStyle(accent)
                  }
                }
                Spacer(minLength: 0)
                Image(systemName: added ? "checkmark.circle.fill" : "circle")
                  .font(.title3).foregroundStyle(added ? accent : .secondary)
              }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(added ? .isSelected : [])
          }
        }
      }.readableContent()
      .searchable(text: $query, prompt: "Find a title or author")
      .navigationTitle("Titles").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
    }
  }
}

struct NewCollectionView: View {
  /// Titles to start with.
  var items: [String] = []
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accent) private var accent
  @State private var name = ""
  @State private var counts: [String: Int] = [:]

  var body: some View {
    NavigationStack {
      ScrollView {
        VStack(alignment: .leading, spacing: 26) {
          VStack(alignment: .leading, spacing: 10) {
            Text("Empty collection").font(.shelfHeading).accessibilityAddTraits(.isHeader)
            HStack(spacing: 10) {
              TextField("Name", text: $name).submitLabel(.done).onSubmit(createEmpty)
                .padding(.horizontal, 16).frame(minHeight: 44).background(.primary.opacity(0.08), in: .capsule)
              Button(action: createEmpty) { Text("Create").foregroundStyle(trimmed.isEmpty ? Color.secondary : .black) }
                .buttonStyle(.glassProminent).disabled(trimmed.isEmpty)
            }
          }
          VStack(alignment: .leading, spacing: 12) {
            Text("Automatic").font(.shelfHeading).accessibilityAddTraits(.isHeader)
            Text("These fill themselves and stay up to date with your library.")
              .font(.subheadline).foregroundStyle(.secondary)
            NavigationLink {
              CollectionRuleEditor(collection: BookCollection(name: "", items: items, created: ProfileSettings.now,
                                                              icon: "sparkles"), isNew: true) { dismiss() }
            } label: {
              HStack(spacing: 14) {
                Image(systemName: "slider.horizontal.3").font(.title2).foregroundStyle(accent).frame(width: 32)
                VStack(alignment: .leading, spacing: 2) {
                  Text("Custom rule").font(.headline)
                  Text("Combine titles, genres, publishers, dates and more").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
              }.multilineTextAlignment(.leading).padding(14).contentShape(Rectangle()).quietCard()
            }.buttonStyle(.plain)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12, alignment: .top)], spacing: 12) {
              ForEach(CollectionTemplate.all) { card($0) }
            }
          }
        }.padding(16).frame(maxWidth: 800).frame(maxWidth: .infinity)
      }
      .scrollDismissesKeyboard(.interactively)
      .navigationTitle("New collection").navigationBarTitleDisplayMode(.inline)
      .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
      .task(id: model.library) {
        let facts = model.ruleFacts()
        for template in CollectionTemplate.all where !Task.isCancelled {
          counts[template.id] = facts.count { template.rule.matches($0.item, $0.facts) }
          await Task.yield()
        }
      }
    }
  }

  private func card(_ template: CollectionTemplate) -> some View {
    let added = model.settings.values.collections.contains { $0.rule == template.rule }
    return Button {
      save(BookCollection(name: template.name, items: items, created: ProfileSettings.now,
                          icon: template.icon, rule: template.rule))
    } label: {
      VStack(alignment: .leading, spacing: 8) {
        HStack {
          Image(systemName: collectionSymbol(template.icon)).font(.title2).foregroundStyle(accent).frame(height: 28)
          Spacer()
          Image(systemName: added ? "checkmark" : "plus").font(.subheadline.bold()).foregroundStyle(.secondary)
        }
        Text(template.name).font(.headline).lineLimit(2)
        Text(added ? "Added" : counts[template.id].map { "\($0) " + ($0 == 1 ? "title" : "titles") } ?? " ")
          .font(.caption).foregroundStyle(.secondary)
      }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
        .padding(14).contentShape(Rectangle()).quietCard()
        .accessibilityElement(children: .combine)
    }.buttonStyle(.plain).disabled(added)
  }

  private var trimmed: String { String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)) }

  private func createEmpty() {
    guard !trimmed.isEmpty else { return }
    save(BookCollection(name: trimmed, items: items, created: ProfileSettings.now))
  }

  private func save(_ collection: BookCollection) {
    model.saveCollection(collection)
    model.toast = "“\(collection.name)” created"
    dismiss()
  }
}

struct CollectionRuleEditor: View {
  /// As it was when the editor opened. Only what is changed here is saved.
  @State private var original: BookCollection
  let isNew: Bool
  let done: () -> Void
  @State private var title: String
  @Environment(AppModel.self) private var model
  @State private var match: String
  @State private var conditions: [Row]
  @State private var found: [LibraryItem] = []

  private struct Row: Identifiable, Equatable {
    let id = UUID()
    var condition: CollectionRule.Condition
    var field: String { get { condition.field } set { condition.field = newValue } }
    var value: String { get { condition.value } set { condition.value = newValue } }
  }

  private static let fields = [
    ("text", "Any text"), ("title", "Title"), ("author", "Author"), ("series", "Series"), ("genre", "Genre"),
    ("publisher", "Publisher"), ("kind", "Format"), ("language", "Language"), ("status", "Status"),
    ("addedDays", "Added within"), ("idleDays", "Not opened for"), ("versions", "Versions"),
  ]

  init(collection: BookCollection, isNew: Bool = false, done: @escaping () -> Void) {
    _original = State(initialValue: collection)
    _title = State(initialValue: collection.name)
    self.isNew = isNew
    self.done = done
    let rule = collection.rule ?? CollectionRule(conditions: [.init("text", "")])
    _match = State(initialValue: rule.matchesAll ? "all" : "any")
    _conditions = State(initialValue: rule.conditions.map { Row(condition: $0) })
  }

  private var rule: CollectionRule {
    var rule = original.rule ?? CollectionRule(conditions: [])
    if rule.matchesAll != (match == "all") { rule.match = match }
    rule.conditions = conditions.map(\.condition).compactMap { condition in
      guard condition.known else { return condition }
      var condition = condition
      condition.value = condition.value.trimmingCharacters(in: .whitespacesAndNewlines)
      return condition.value.isEmpty ? nil : condition
    }
    return rule
  }
  private var name: String { String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200)) }

  var body: some View {
    Form {
      Section("Name") { TextField("Name", text: $title) }
      Section {
        Picker("Match", selection: $match) {
          Text("Any condition").tag("any")
          Text("All conditions").tag("all")
        }.pickerStyle(.segmented)
        ForEach($conditions) { condition($0) }.onDelete { conditions.remove(atOffsets: $0) }
        Button("Add condition", systemImage: "plus") { conditions.append(Row(condition: .init("genre", ""))) }
      } header: { Text("Titles that match") } footer: {
        Text("Separate several words with commas. One of them is enough.")
      }
      Section("\(found.count) matching " + (found.count == 1 ? "title" : "titles")) {
        if found.isEmpty {
          Text("Nothing in your library matches yet.").foregroundStyle(.secondary)
        } else {
          ScrollView(.horizontal) {
            LazyHStack(spacing: 10) {
              ForEach(found.prefix(20), id: \.id) { item in
                item.artwork(pixelLimit: 240, fixedRatio: 2 / 3).frame(width: 72, height: 108)
              }
            }.padding(.vertical, 4)
          }.scrollIndicators(.hidden)
        }
      }
    }.readableContent()
    .scrollDismissesKeyboard(.interactively)
    .navigationTitle("Rule").navigationBarTitleDisplayMode(.inline)
    .toolbar {
      ToolbarItem(placement: .confirmationAction) {
        Button("Save") {
          var update = original
          change(&update)
          if isNew { model.saveCollection(update) } else if !model.updateCollection(original.id, change) {
            model.toast = "This collection was deleted meanwhile"
          }
          done()
        }.disabled(name.isEmpty || rule.conditions.isEmpty)
      }
    }
    .task(id: rule) {
      do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
      found = model.matches(rule)
    }
  }

  private func change(_ collection: inout BookCollection) {
    if name != original.name { collection.name = name }
    if rule != original.rule { collection.rule = rule }
    if collection.icon == nil { collection.icon = "sparkles" }
  }

  private func condition(_ row: Binding<Row>) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Picker("Field", selection: Binding(get: { row.wrappedValue.field }, set: { field in
          if !(Self.takesWords(row.wrappedValue.field) && Self.takesWords(field)) {
            row.wrappedValue.value = Self.initial(field)
          }
          row.wrappedValue.field = field
        })) {
          ForEach(Self.fields, id: \.0) { Text($0.1).tag($0.0) }
          // Written by a newer client.
          if !Self.fields.contains(where: { $0.0 == row.wrappedValue.field }) {
            Text(row.wrappedValue.field.isEmpty ? "Other" : row.wrappedValue.field).tag(row.wrappedValue.field)
          }
        }.labelsHidden().fixedSize()
        Spacer()
        Button("Remove condition", systemImage: "minus.circle") {
          conditions.removeAll { $0.id == row.wrappedValue.id }
        }.labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.secondary)
      }
      if row.wrappedValue.condition.known { value(row) } else {
        Text("Made with a newer version of the app. It stays as it is.").font(.caption).foregroundStyle(.secondary)
      }
    }
  }

  @ViewBuilder private func value(_ row: Binding<Row>) -> some View {
    switch row.wrappedValue.field {
    case "kind":
      let chosen = Set(row.wrappedValue.value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) })
      ScrollView(.horizontal) {
        HStack {
          ForEach(CatalogKinds.all, id: \.self) { kind in
            ChipButton(title: CatalogKinds.plural(kind), selected: chosen.contains(kind.rawValue)) {
              row.wrappedValue.value = CatalogKinds.all.map(\.rawValue)
                .filter { ($0 == kind.rawValue) != chosen.contains($0) }.joined(separator: ",")
            }
          }
        }
      }.scrollIndicators(.hidden)
    case "status":
      Picker("Status", selection: row.value) {
        ForEach(CollectionRule.Status.allCases, id: \.self) { Text($0.label).tag($0.rawValue) }
      }.pickerStyle(.segmented)
    case "addedDays", "idleDays":
      let days = Int(row.wrappedValue.value) ?? 30
      Stepper("\(days) " + (days == 1 ? "day" : "days"), value: number(row, 30), in: 1...3650,
              step: days < 7 ? 1 : days < 60 ? 5 : 30)
    case "versions":
      Stepper("At least \(Int(row.wrappedValue.value) ?? 2)", value: number(row, 2), in: 2...20)
    case "language":
      Picker("Language", selection: row.value) {
        ForEach(CatalogLanguages.options.filter { !$0.code.isEmpty }, id: \.code) { Text($0.name).tag($0.code) }
      }
    default:
      TextField("For example marvel, batman", text: row.value, axis: .vertical)
        .textInputAutocapitalization(.never).autocorrectionDisabled()
    }
  }

  private func number(_ row: Binding<Row>, _ fallback: Int) -> Binding<Int> {
    Binding(get: { Int(row.wrappedValue.value) ?? fallback }, set: { row.wrappedValue.value = String($0) })
  }

  private static func takesWords(_ field: String) -> Bool {
    ["text", "title", "author", "series", "genre", "publisher"].contains(field)
  }

  private static func initial(_ field: String) -> String {
    switch field {
    case "kind": "comic,manga"
    case "status": "new"
    case "addedDays", "idleDays": "30"
    case "versions": "2"
    case "language": "en"
    default: ""
    }
  }
}

struct TitleBookmarksView: View {
  let item: LibraryItem
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var draft: Bookmark?

  var body: some View {
    NavigationStack {
      List {
        TimelineBookmarkRows(marks: model.account.bookmarks.bookmarks(of: item.id),
          selected: { _ in false }, jump: { mark in
            dismiss()
            model.open(item, bookmark: mark)
          }, edit: { draft = $0 }, delete: { mark in
            model.account.change(model) { $0.remove(mark.id) }
          })
      }.readableContent().navigationTitle("Bookmarks").navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Done") { dismiss() } }
        .sheet(item: $draft) { mark in
          BookmarkEditor(bookmark: mark, adding: false) { note in
            model.account.change(model) { $0.edit(mark.id, text: note) }
          }
        }
    }
  }
}
