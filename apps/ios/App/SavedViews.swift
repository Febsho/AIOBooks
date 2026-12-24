import AIOBooksKit
import SwiftUI

struct WishlistButton: View {
  let book: Book
  @Environment(AppModel.self) private var model

  var body: some View {
    if let state = model.saved.state, !book.id.isEmpty {
      let saved = state.wishlist.contains { $0.id == book.id }
      Button(saved ? "Remove from Wishlist" : "Add to Wishlist",
             systemImage: saved ? "bookmark.fill" : "bookmark") {
        Task { await model.saved.update(saved ? .unwish(book.id) : .wish(book), model: model) }
      }
      .labelStyle(.iconOnly).buttonStyle(.glass)
      .disabled(model.saved.updating)
    }
  }
}

struct FollowAuthorButton: View {
  let name: String
  @Environment(AppModel.self) private var model

  var body: some View {
    if model.saved.state != nil, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      let following = model.saved.follows(name)
      Button(following ? "Following" : "Follow") {
        Task {
          if await model.saved.update(following ? .unfollow(name) : .follow(name), model: model), !following {
            await SavedLibrary.scheduleRefresh()
            await model.saved.authorNews(model)
          }
        }
      }.buttonStyle(.glass).disabled(model.saved.updating)
    }
  }
}

struct SavedBookShelf: View {
  let title: String
  let books: [Book]
  let source: String
  let list: TitleList.Source
  var showsOwnership = false
  var tileWidth: CGFloat = 118
  @Environment(AppModel.self) private var model
  @Environment(\.adaptiveLayout) private var layout

  var body: some View {
    if !books.isEmpty {
      let entries = catalogUnique(books).enumerated().map { CatalogBookEntry(book: $1, index: $0) }
      CatalogRail(items: entries, title: title, total: entries.count,
                  viewAll: { model.router.push(.titles(TitleList(title: title, source: list))) }) { entry in
        CatalogTile(book: entry.book, source: source + "/" + entry.id,
                    shortTitle: true, showsOwnership: showsOwnership, portrait: true)
          .frame(width: layout.coverWidth(tileWidth, maximum: .infinity))
      }
    }
  }
}

struct YearGoalButton<Caption: View>: View {
  @Environment(AppModel.self) private var model
  @State private var editing = false
  @State private var books = 12
  @ViewBuilder let caption: (Int) -> Caption

  var body: some View {
    if let state = model.saved.state {
      Button {
        books = state.yearGoal > 0 ? state.yearGoal : 12
        editing = true
      } label: {
        caption(state.yearGoal)
      }
      .disabled(model.saved.updating)
      .sheet(isPresented: $editing) {
        NavigationStack {
          Form {
            Stepper("\(books) " + (books == 1 ? "book" : "books"), value: $books, in: 1...1000)
            Picker("Presets", selection: $books) {
              if ![6, 12, 24, 52].contains(books) { Text("Custom").tag(books) }
              ForEach([6, 12, 24, 52], id: \.self) { Text(String($0)).tag($0) }
            }.pickerStyle(.segmented)
            if state.yearGoal > 0 {
              Button("Clear yearly goal", role: .destructive) { save(0) }
            }
          }.readableContent()
          .navigationTitle("Yearly goal")
          .navigationBarTitleDisplayMode(.inline)
          .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = false } }
            ToolbarItem(placement: .confirmationAction) { Button("Save") { save(books) } }
          }
        }
        .presentationDetents([.medium, .large])
      }
    }
  }

  private func save(_ value: Int) {
    editing = false
    Task { await model.saved.update(.goal(value), model: model) }
  }
}

struct YearGoalCard: View {
  @Environment(\.accent) private var accent
  let date: Date
  @Environment(AppModel.self) private var model

  var body: some View {
    let goal = model.saved.state?.yearGoal ?? 0
    let count = model.saved.finishedThisYear(date).count
    let fraction = goal > 0 ? min(1, Double(count) / Double(goal)) : 0
    NavigationLink(value: Route.finished) {
      HStack(spacing: 16) {
        ZStack {
          Circle().strokeBorder(.quaternary, lineWidth: 5)
          Circle().trim(from: 0, to: fraction)
            .stroke(accent, style: StrokeStyle(lineWidth: 5, lineCap: .round))
            .rotationEffect(.degrees(-90)).padding(2.5)
          Text(count.formatted()).font(.caption.bold()).minimumScaleFactor(0.5).padding(6)
        }.frame(width: 48, height: 48).accessibilityHidden(true)
        VStack(alignment: .leading, spacing: 4) {
          Text(goal > 0 ? "\(count) of \(goal)" : "\(count)").font(.headline)
          Label("Finished this year", systemImage: "target").font(.subheadline).foregroundStyle(.secondary)
        }
        Spacer(minLength: 0)
        Image(systemName: "chevron.right").font(.caption.bold())
      }.padding(16).contentShape(Rectangle())
    }.buttonStyle(.plain).glassEffect(.regular.interactive(), in: .rect(cornerRadius: 20))
  }
}

struct SavedSettingsRows: View {
  @Environment(AppModel.self) private var model

  var body: some View {
    if let state = model.saved.state {
      DisclosureGroup("Followed authors") {
        if state.authors.isEmpty { Text("No followed authors").foregroundStyle(.secondary) }
        ForEach(state.authors) { author in
          HStack {
            NavigationLink(author.name, value: Route.author(.init(name: author.name)))
            Spacer()
            Button("Unfollow") { Task { await model.saved.update(.unfollow(author.name), model: model) } }
              .buttonStyle(.borderless).disabled(model.saved.updating)
          }
        }
      }
      DisclosureGroup("Hidden titles") {
        if state.hidden.isEmpty { Text("No hidden titles").foregroundStyle(.secondary) }
        ForEach(state.hidden) { book in
          HStack {
            VStack(alignment: .leading) {
              Text(book.title)
              if !book.author.isEmpty { Text(book.author).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            Button("Restore") { Task { await model.saved.update(.unhide(book.id), model: model) } }
              .buttonStyle(.borderless).disabled(model.saved.updating)
          }
        }
      }
    }
  }
}

struct InYourLibraryBadge: View {
  var body: some View {
    Label("In your library", systemImage: "checkmark.circle.fill")
      .font(.caption.weight(.semibold))
  }
}
