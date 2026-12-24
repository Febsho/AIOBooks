import AIOBooksKit
import SwiftUI

struct DownloadsManager: View {
  @Environment(AppModel.self) private var model
  @Environment(\.accent) private var accent
  @State private var sizes: [String: Int64] = [:]
  @State private var selection: Set<String> = []
  @State private var sort = "Size"
  @State private var editing = false
  @State private var confirm: Set<String>?
  @State private var removeFinished = false

  private var titles: [OfflineTitle] {
    model.downloads.titles.values.sorted { first, second in
      if sort == "Date", first.created != second.created { return first.created > second.created }
      if sort == "Size", sizes[first.item.id] != sizes[second.item.id] {
        return sizes[first.item.id, default: 0] > sizes[second.item.id, default: 0]
      }
      return first.item.title.localizedStandardCompare(second.item.title) == .orderedAscending
    }
  }

  var body: some View {
    let total = sizes.values.reduce(0, +)
    let capacity = (try? URL.applicationSupportDirectory.resourceValues(forKeys: [.volumeTotalCapacityKey])
      .volumeTotalCapacity).map(Int64.init) ?? 0
    List {
      Section("On this device") {
        LabeledContent("Downloads", value: bytes(total))
        ProgressView(value: Double(total), total: Double(max(1, total, capacity)))
          .tint(accent).accessibilityLabel("Download storage").accessibilityValue(bytes(total))
        Toggle("Remove when finished", isOn: $removeFinished)
          .onChange(of: removeFinished) {
            UserDefaults.standard.set(removeFinished, forKey: "aio.removeFinishedDownload." + model.accountID)
          }
      }
      Section {
        if titles.isEmpty { ContentUnavailableView("No downloads", systemImage: "arrow.down.circle") }
        ForEach(titles, id: \.item.id) { title in
          HStack(spacing: 10) {
            if editing {
              Button(selection.contains(title.item.id) ? "Deselect" : "Select",
                     systemImage: selection.contains(title.item.id) ? "checkmark.circle.fill" : "circle") {
                if selection.contains(title.item.id) { selection.remove(title.item.id) }
                else { selection.insert(title.item.id) }
              }.labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            row(title)
          }.swipeActions {
            Button("Delete", systemImage: "trash", role: .destructive) { confirm = [title.item.id] }
          }
        }
      } header: {
        HStack {
          Text("Titles")
          Spacer()
          Picker("Sort downloads", selection: $sort) {
            ForEach(["Size", "Date", "Title"], id: \.self) { Text($0) }
          }.pickerStyle(.menu)
        }
      }
      if !titles.isEmpty {
        Button("Delete all downloads", role: .destructive) { confirm = Set(model.downloads.titles.keys) }
      }
    }.readableContent()
    .navigationTitle("Downloads")
    .toolbar {
      ToolbarItemGroup(placement: .topBarTrailing) {
        if editing {
          Button("Delete selection", systemImage: "trash") { confirm = selection }.disabled(selection.isEmpty)
        }
        Button(editing ? "Done" : "Select") {
          editing.toggle()
          if !editing { selection.removeAll() }
        }.disabled(titles.isEmpty && !editing)
      }
    }
    .confirmationDialog("Delete downloads?", isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                        titleVisibility: .visible, presenting: confirm) { ids in
      Button("Delete \(ids.count) " + (ids.count == 1 ? "download" : "downloads"), role: .destructive) {
        ids.forEach(model.removeDownload)
        selection.subtract(ids)
        confirm = nil
      }
    }
    .onAppear { removeFinished = UserDefaults.standard.bool(forKey: "aio.removeFinishedDownload." + model.accountID) }
    .task(id: titles.map { $0.identity + String($0.complete) }.sorted()) {
      while !Task.isCancelled {
        var next: [String: Int64] = [:]
        for title in titles {
          next[title.item.id] = await title.storageBytes()
          if Task.isCancelled { return }
        }
        sizes = next
        guard titles.contains(where: { !$0.complete }) else { return }
        do { try await Task.sleep(for: .seconds(2)) } catch { return }
      }
    }
  }

  private func row(_ title: OfflineTitle) -> some View {
    let item = title.item
    let fraction = model.fractions[item.id]
    let paused = model.pausedDownloads.contains(item.id)
    let error = model.downloadErrors[item.id]
    let status = title.complete ? "Downloaded" : paused ? "Paused" : error != nil ? "Failed" : fraction != nil ? "Downloading" : "Waiting"
    return HStack(spacing: 12) {
      item.artwork(pixelLimit: 160).frame(width: 44)
      VStack(alignment: .leading, spacing: 5) {
        Text(item.title).font(.headline).lineLimit(2)
        Text([item.medium, bytes(sizes[item.id, default: 0]), status].joined(separator: " · "))
          .font(.caption).foregroundStyle(.secondary)
        if let fraction { ProgressView(value: fraction).accessibilityLabel("Downloading") }
        if let error { Text(error).font(.caption).foregroundStyle(.secondary) }
      }.frame(maxWidth: .infinity, alignment: .leading)
      if !editing {
        Menu("Download actions", systemImage: "ellipsis.circle") {
          if title.complete {
            Button("Open", systemImage: item.kind == .audio ? "play" : "book") { model.open(item) }
          } else if fraction != nil {
            Button("Pause", systemImage: "pause") { model.pauseDownload(item.id) }
          } else {
            Button(error == nil ? "Resume" : "Retry", systemImage: "arrow.clockwise") {
              model.download(item, options: title.options)
            }
          }
          Button(title.complete ? "Delete" : "Cancel download", systemImage: "trash", role: .destructive) {
            confirm = [item.id]
          }
        }.labelStyle(.iconOnly).buttonStyle(.borderless)
      }
    }
  }

  private func bytes(_ value: Int64) -> String { ByteCountFormatter.string(fromByteCount: value, countStyle: .file) }
}
