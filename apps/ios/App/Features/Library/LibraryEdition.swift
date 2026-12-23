import AIOBooksKit
import SwiftUI
import UniformTypeIdentifiers

struct MetadataEditorView: View {
  let itemID: String
  @Environment(AppModel.self) private var model
  @Environment(\.dismiss) private var dismiss
  @State private var original: Metadata = [:]
  @State private var draft: Metadata = [:]
  @State private var query = ""
  @State private var provider = "Auto"
  @State private var status = "Loading …"
  @State private var rows: [MetadataMatch] = []
  @State private var index = 0
  @State private var chosen: String?
  @State private var upload: (url: String, preview: UIImage)?
  @State private var importing = false
  @State private var busy = true
  @State private var loaded = false
  @State private var revision = UUID()
  private let fields = [
    ("title", "Title"), ("subtitle", "Subtitle"), ("authors", "Authors"),
    ("narrators", "Narrators"), ("series", "Series"), ("genres", "Genres"), ("tags", "Tags"),
    ("description", "Description"), ("publisher", "Publisher"), ("publishedYear", "Year"),
    ("pages", "Page count"), ("language", "Language"), ("isbn", "ISBN"), ("asin", "ASIN"),
  ]
  private var item: LibraryItem? { model.library.first { $0.id == itemID } }
  private var match: MetadataMatch? { rows.indices.contains(index) ? rows[index] : nil }
  private var candidate: String? {
    if let upload { return upload.url }
    guard let url = match?.cover, !url.isEmpty else { return nil }
    return url
  }
  var body: some View {
    Form {
      Section {
        if busy { ProgressView(status) } else { Text(status) }
        if !loaded && !busy { Button("Retry") { Task { await load() } } }
        if loaded {
          TextField("Title to match", text: $query)
          Picker("Provider", selection: $provider) {
            ForEach(
              ["Auto", "Audible", "Audible DE", "Open Library", "Apple Books", "AniList"],
              id: \.self
            ) { Text($0) }
          }
          Button("Match") { Task { await lookup() } }
          if !rows.isEmpty {
            Picker("Matching edition", selection: $index) {
              ForEach(rows.indices, id: \.self) { i in Text(label(rows[i])).tag(i) }
            }.pickerStyle(.navigationLink).onChange(of: index) {
              chosen = nil
              upload = nil
            }
          }
        }
      } footer: {
        Text("Changes apply to everyone who has this title.")
      }
      if loaded, let item {
        Section {
          HStack(alignment: .top) {
            VStack {
              item.artwork().frame(maxWidth: 120)
              Button("Keep mine") { chosen = nil }
            }
            Spacer()
            if let candidate {
              VStack {
                if let upload {
                  Image(uiImage: upload.preview).resizable().scaledToFit().frame(maxWidth: 120)
                } else {
                  CoverView(
                    path: candidate, title: match?.values["title"] ?? "", author: "",
                    kind: item.kind
                  ).frame(maxWidth: 120)
                }
                Button(chosen == candidate ? "Selected ✓" : "Use cover") { chosen = candidate }
              }
            }
          }.buttonStyle(.borderless)
          Button("Choose cover from device") { importing = true }
        }
        ForEach(fields, id: \.0) { key, name in field(key, name) }
      }
    }.disabled(busy)
      .navigationTitle("Edit metadata").navigationBarTitleDisplayMode(.inline)
      .navigationBarBackButtonHidden()
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button("Close editor", systemImage: "xmark") { dismiss() }
        }
        ToolbarItem(placement: .confirmationAction) {
          Button("Save changes") { Task { await save() } }.disabled(!loaded || busy)
        }
      }
      .task(id: itemID) { if !loaded { await load() } }
      .onDisappear { if busy { revision = UUID() } }
      .fileImporter(isPresented: $importing, allowedContentTypes: [.jpeg, .png, .webP]) { result in
        guard case .success(let url) = result else { return }
        Task {
          let token = revision
          busy = true
          let data = await Task.detached { Self.compress(url) }.value
          guard token == revision else { return }
          busy = false
          if let data {
            upload = data
            chosen = candidate
            status = "Selected ✓"
          } else {
            status = "Choose a JPEG, PNG or WebP under 16 MB."
          }
        }
      }
  }
  private func label(_ row: MetadataMatch) -> String {
    ([row.provider.isEmpty ? provider : row.provider]
      + ["title", "authors", "publishedYear"].compactMap { row.values[$0] }).filter { !$0.isEmpty }
      .joined(separator: " · ")
  }
  private func field(_ key: String, _ name: String) -> some View {
    Section(name) {
      TextField(
        name, text: Binding(get: { draft[key] ?? "" }, set: { draft[key] = $0 }), axis: .vertical)
      if let value = match?.values[key], !value.isEmpty {
        Text(value).foregroundStyle(.secondary).textSelection(.enabled)
      }
      HStack {
        Button("Keep mine") { draft[key] = original[key] }
        if let value = match?.values[key], !value.isEmpty {
          Spacer()
          Button("Use") { draft[key] = value }
          if ["authors", "narrators", "series", "genres", "tags", "description"].contains(key) {
            Spacer()
            Button("Merge") {
              let paragraph = key == "description"
              var seen = Set<String>()
              draft[key] = [draft[key] ?? "", value].flatMap {
                $0.components(separatedBy: paragraph ? "\n\n" : ",")
              }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter {
                !$0.isEmpty && seen.insert($0.lowercased()).inserted
              }.joined(separator: paragraph ? "\n\n" : ", ")
            }
          }
        }
      }.buttonStyle(.borderless)
    }
  }
  private func load() async {
    guard let item else {
      busy = false
      status = "Title not found in My Library."
      return
    }
    let token = UUID()
    revision = token
    busy = true
    query = item.title
    do {
      let local = try await model.client.readMetadata(itemID: itemID)
      guard revision == token else { return }
      original = ["title": item.title, "authors": item.author].merging(local.values) { _, v in v }
      draft = original
      loaded = true
      await lookup()
    } catch { fail(error, token) }
  }
  private func lookup() async {
    let token = UUID()
    revision = token
    busy = true
    status = "Looking for editions …"
    do {
      let result = try await model.client.lookupMetadata(
        itemID: itemID, provider: provider, query: query, kind: item?.kind)
      guard revision == token else { return }
      rows = result.rows
      index = 0
      chosen = nil
      upload = nil
      busy = false
      status =
        rows.isEmpty
        ? "No matches. Try another title or provider." : "Compare each field before saving."
    } catch { fail(error, token) }
  }
  private func save() async {
    busy = true
    status = "Loading …"
    let token = revision
    let changes = draft.filter { $0.value != (original[$0.key] ?? "") }.mapValues {
      $0.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    do {
      _ = try await model.client.saveMetadata(itemID: itemID, changes: changes, cover: chosen)
      if let item { await model.covers.invalidate(item.cover) }
      if revision == token { dismiss() }
      await model.refreshLibrary()
    } catch { fail(error, token) }
  }
  private func fail(_ error: Error, _ token: UUID) {
    if !model.expired(error), revision == token {
      busy = false
      status = errorMessage(error)
    }
  }
  nonisolated private static func compress(_ url: URL) -> (url: String, preview: UIImage)? {
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= 16_000_000,
      let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let type = CGImageSourceGetType(source),
      [UTType.jpeg, .png, .webP].contains(where: { $0.identifier == type as String })
    else { return nil }
    var limit = 900
    while limit > 0 {
      guard
        let image = CGImageSourceCreateThumbnailAtIndex(
          source, 0,
          [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: limit,
          ] as CFDictionary),
        let data = UIImage(cgImage: image).jpegData(compressionQuality: 0.86)
      else { return nil }
      let encoded = "data:image/jpeg;base64," + data.base64EncodedString()
      if encoded.count <= 45000 { return (encoded, UIImage(cgImage: image)) }
      limit = limit * 4 / 5
    }
    return nil
  }
}
