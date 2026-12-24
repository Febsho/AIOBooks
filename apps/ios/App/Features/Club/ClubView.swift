import AIOBooksKit
import SwiftUI

struct ClubPosition {
  let progress: Double
  let label: String

  @MainActor static func audio(_ player: PlaybackController) -> Self? {
    let location = player.location
    let timeline = player.state.timeline
    guard timeline != nil || player.duration > 0 else { return nil }
    let time = timeline.map { libraryTime($0.elapsed(at: location)) }
      ?? "Track \(location.file + 1) · \(libraryTime(location.seconds))"
    return Self(progress: player.state.progress(at: location, trackDuration: player.duration).done,
                label: time)
  }
}

struct ClubView: View {
  let book: ClubTitle
  var position: ClubPosition? = nil
  @Environment(ClubStore.self) private var store
  @Environment(\.dismiss) private var dismiss
  @State private var draft = ""
  @State private var importing = false
  @State private var editing = false
  @State private var name = ""
  @State private var failure: String?

  var body: some View {
    let notes = store.notes(book)
    NavigationStack {
      List {
        Section {
          Text(book.title).font(.title2.bold())
          if !book.author.isEmpty { Text(book.author).foregroundStyle(.secondary) }
        }.listRowSeparator(.hidden)
        if let position {
          Section(position.label) {
            TextField("Write a note", text: $draft, axis: .vertical)
              .lineLimit(2...6)
            HStack {
              Text("\(draft.count)/500").font(.caption).foregroundStyle(.secondary)
              Spacer()
              Button("Add note", systemImage: "plus") {
                perform {
                  try store.update(book) {
                    try $0.add(draft.trimmingCharacters(in: .whitespacesAndNewlines),
                               progress: position.progress, label: position.label)
                  }
                  draft = ""
                }
              }.disabled(draft.count > 500 || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
          }
        }
        Section("Notes") {
          if notes.entries.isEmpty {
            Text("No notes yet. Add one from the reader or player, or import a friend’s notes.")
              .foregroundStyle(.secondary)
          }
          ForEach(notes.entries.sorted { $0.note.progress < $1.note.progress }) { entry in
            VStack(alignment: .leading, spacing: 6) {
              Text(entry.sender ?? "You").font(.headline)
              if entry.visible(at: store.furthest(book)) {
                Text(entry.note.label).font(.caption).foregroundStyle(.secondary)
                Text(entry.note.text).textSelection(.enabled)
              } else {
                Label("Unlocks at \(Int(ceil((entry.note.progress * 100).nextDown)))%", systemImage: "lock.fill")
                  .font(.subheadline).foregroundStyle(.secondary)
              }
            }.padding(.vertical, 4)
              .swipeActions {
                Button("Delete", systemImage: "trash", role: .destructive) {
                  perform { try store.update(book) { $0.delete(entry.id) } }
                }
              }
          }
        }
        Section("Exchange notes") {
          Button("Import notes", systemImage: "square.and.arrow.down") { importing = true }
          if notes.entries.contains(where: { $0.sender == nil }) {
            if store.name.isEmpty {
              Button("Set name to share", systemImage: "person") { editing = true }
            } else {
              ShareLink(item: ClubFile(notes: notes, book: book, name: store.name),
                        preview: SharePreview(Text(book.title))) {
                Label("Share my notes", systemImage: "square.and.arrow.up")
              }
            }
          }
          if !store.name.isEmpty {
            Button { name = store.name; editing = true } label: {
              LabeledContent("Display name", value: store.name)
            }
          }
        }
      }.readableContent()
      .navigationTitle("Book club").navigationBarTitleDisplayMode(.inline)
      .toolbar { Button("Done") { dismiss() } }
      .onAppear {
        perform {
          try store.load(book)
          if let position { try store.track([(book, position.progress)]) }
        }
      }
      .fileImporter(isPresented: $importing, allowedContentTypes: [.clubNotes]) { result in
        perform {
          let data = try ClubFile.read(result.get())
          try store.update(book) { try $0.merge(data, for: book) }
        }
      }
      .alert("Display name", isPresented: $editing) {
        TextField("Name", text: $name)
        Button("Save") { perform { try store.rename(name.trimmingCharacters(in: .whitespacesAndNewlines)) } }
          .disabled(!ClubNotes.validName(name))
        Button("Cancel", role: .cancel) {}
      } message: { Text("Friends will see this name on your shared notes. Use up to 40 characters.") }
      .alert("Book club", isPresented: Binding(get: { failure != nil }, set: { _ in failure = nil })) {
        Button("OK") {}
      } message: { Text(failure ?? "") }
    }.preferredColorScheme(.dark)
  }

  private func perform(_ action: () throws -> Void) {
    do { try action() } catch { failure = error.localizedDescription }
  }
}
