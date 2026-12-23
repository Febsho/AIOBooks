import AIOBooksKit
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
  static let clubNotes = UTType(exportedAs: "me.febsho.aiobooks.club", conformingTo: .json)
}

struct ClubFile: Transferable {
  let notes: ClubNotes
  let book: ClubTitle
  let name: String
  static var transferRepresentation: some TransferRepresentation {
    DataRepresentation(exportedContentType: .clubNotes) { file in
      try file.notes.export(book: file.book, name: file.name)
    }
      .suggestedFileName("Book club.aioclub")
  }

  static func read(_ url: URL) throws -> Data {
    guard url.isFileURL, url.pathExtension.lowercased() == "aioclub" else { throw ClubError.invalid }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let values = try url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
    guard values.isRegularFile == true else { throw ClubError.invalid }
    guard (values.fileSize ?? 0) <= ClubNotes.byteLimit else { throw ClubError.large }
    let handle = try FileHandle(forReadingFrom: url)
    defer { try? handle.close() }
    return try handle.read(upToCount: ClubNotes.byteLimit + 1) ?? Data()
  }
}

extension ClubTitle {
  init(_ item: LibraryItem) { self.init(item.title, item.author, item.kind) }
}

@MainActor @Observable final class ClubStore {
  private struct Index: Codable {
    var name = ""
    var progress = ClubProgress()
    var files: [String: UUID] = [:]
  }

  private var index = Index()
  private var directory: URL?
  private var loaded: [String: ClubNotes] = [:]
  var name: String { index.name }
  func furthest(_ book: ClubTitle) -> Double { index.progress.furthest(book) }

  func open(_ account: String) throws {
    let folder = URL.applicationSupportDirectory.appending(path: account + "/club")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appending(path: "index.json")
    if FileManager.default.fileExists(atPath: url.path) {
      index = try JSONDecoder().decode(Index.self, from: Data(contentsOf: url))
    }
    directory = folder
  }

  private func save(_ next: Index) throws {
    guard let directory else { throw CocoaError(.fileWriteUnknown) }
    try JSONEncoder().encode(next).write(to: directory.appending(path: "index.json"), options: .atomic)
    index = next
  }

  func rename(_ name: String) throws {
    guard ClubNotes.validName(name) else { throw ClubError.invalid }
    var next = index
    next.name = name
    try save(next)
  }

  func track(_ marks: [(ClubTitle, Double)]) throws {
    var next = index
    if next.progress.advance(marks) { try save(next) }
  }

  func notes(_ book: ClubTitle) -> ClubNotes { loaded[book.key] ?? ClubNotes() }

  func load(_ book: ClubTitle) throws {
    guard let directory else { throw CocoaError(.fileReadUnknown) }
    if loaded[book.key] == nil, let id = index.files[book.key] {
      let data = try Data(contentsOf: directory.appending(path: id.uuidString))
      loaded[book.key] = try JSONDecoder().decode(ClubNotes.self, from: data)
    }
  }

  func update(_ book: ClubTitle, _ change: (inout ClubNotes) throws -> Void) throws {
    try load(book)
    guard let directory else { throw CocoaError(.fileWriteUnknown) }
    var value = notes(book)
    try change(&value)
    let id = index.files[book.key] ?? UUID()
    try JSONEncoder().encode(value).write(to: directory.appending(path: id.uuidString), options: .atomic)
    if index.files[book.key] == nil {
      var next = index
      next.files[book.key] = id
      try save(next)
    }
    loaded[book.key] = value
  }
}

struct ClubScope: ViewModifier {
  let model: AppModel
  @Binding var incoming: URL?
  @State private var store = ClubStore()

  func body(content: Content) -> some View {
    content.environment(store)
      .onAppear {
        do { try store.open(model.accountID) } catch { model.failure = error.localizedDescription }
        sync()
        accept()
      }
      .onChange(of: model.positions) { old, new in
        sync { old[$0] != new[$0] }
      }
      .onChange(of: model.library) { sync() }
      .onChange(of: incoming) { accept() }
  }

  private func sync(_ changed: (String) -> Bool = { _ in true }) {
    do {
      try store.track(model.library.compactMap { item in
        guard changed(item.id), let mark = model.positions[item.id], mark.reset != true else { return nil }
        return (ClubTitle(item), mark.done)
      })
    } catch { model.failure = error.localizedDescription }
  }

  private func accept() {
    guard let incoming else { return }
    self.incoming = nil
    do {
      let data = try ClubFile.read(incoming)
      let book = try ClubNotes.title(in: data)
      try store.update(book) { try $0.merge(data, for: book) }
      model.toast = "Book club notes imported for \(book.title)"
    } catch { model.failure = error.localizedDescription }
  }
}
