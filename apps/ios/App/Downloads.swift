import AIOBooksKit
import SwiftUI

@MainActor private final class DownloadTime {
  private var token = UIBackgroundTaskIdentifier.invalid

  init() {
    token = UIApplication.shared.beginBackgroundTask(withName: "Offline download") { [weak self] in
      self?.end()
    }
  }

  func end() {
    guard token != .invalid else { return }
    UIApplication.shared.endBackgroundTask(token)
    token = .invalid
  }
}

extension AppModel {
  func removeFinishedDownloadsIfIdle() {
    let ids = finishedDownloadsToRemove.filter { id in
      router.media?.item.id != id && !(playback.current?.id == id && playback.playing)
    }
    for id in ids {
      finishedDownloadsToRemove.remove(id)
      removeDownload(id)
    }
  }

  func importOffline(_ item: LibraryItem) {
    let bounds = CGSize(width: 440, height: 760)
    let paper = LibraryPaper.saved(for: item.kind, account: accountID, itemID: item.id)
    let reflows = item.files.contains { ["epub", "mobi", "fb2"].contains($0.ext.lowercased()) }
    download(item, options: paper.options(bounds: bounds, scale: 2, textLayout: reflows))
  }

  func local(_ id: String) -> OfflineTitle? {
    guard let title = downloads.titles[id], title.complete else { return nil }
    return title
  }

  func pauseDownload(_ id: String) {
    pausedDownloads.insert(id)
    if let title = downloads.titles[id] { BackgroundDownloads.shared.cancel(title.identity) }
    cancelTransfer(id)
  }

  func resumeDownloads() {
    for title in downloads.titles.values where !title.complete {
      guard downloadErrors[title.item.id] == nil, !pausedDownloads.contains(title.item.id), !offline else { continue }
      download(title.item, options: title.options)
    }
  }

  func download(_ item: LibraryItem, options: ReaderOptions) {
    let id = item.id
    guard active, transfers[id] == nil, local(id) == nil else { return }
    guard !offline else { toast = "Connect to download this title."; return }
    pausedDownloads.remove(id)
    fractions[id] = 0
    downloadErrors[id] = nil
    transfers[id] = Task {
      defer {
        if !Task.isCancelled {
          transfers[id] = nil
          fractions[id] = nil
        }
      }
      do {
        try Task.checkCancellation()
        let title = try downloads.prepare(item, options: options)
        // Protect cover and timeline setup until URLSession owns the files.
        let time = DownloadTime()
        let pages = title.hasRenderedPages
        defer { time.end() }
        let allowsCellular = !Preferences.load().wifiOnly
        if allowsCellular {
          do { try await covers.persist(item.cover, client: client) }
          catch ClientError.http(404, _) { /* Use the generated jacket for missing artwork. */ }
        }
        let result = try await title.transfer(client: client, downloader: BackgroundDownloads.shared,
                                              allowsCellular: allowsCellular) { fraction in
          await MainActor.run {
            if !pages { time.end() }
            guard self.active, let current = self.fractions[id], fraction > current,
                  self.downloads.titles[id]?.identity == title.identity else { return }
            self.fractions[id] = fraction
          }
        }
        try Task.checkCancellation()
        try downloads.publish(result)
        finishedDownloads += 1
        if !library.contains(where: { $0.id == id }) { library.append(result.item) }
        playback.useDownload(id)
        publishWidget()
        Task { await result.cacheContents(client: client, allowsCellular: allowsCellular) }
      } catch {
        if !Task.isCancelled && !expired(error) { downloadErrors[id] = errorMessage(error) }
      }
    }
  }

  func cancelTransfer(_ id: String) {
    transfers.removeValue(forKey: id)?.cancel()
    fractions[id] = nil
  }

  func removeDownload(_ id: String) {
    if let title = downloads.titles[id] { BackgroundDownloads.shared.cancel(title.identity) }
    cancelTransfer(id)
    downloadErrors[id] = nil
    pausedDownloads.remove(id)
    do { try downloads.remove(id) } catch { report(error) }
  }
}

struct DownloadActions: View {
  let item: LibraryItem
  var options = ReaderOptions()
  @Environment(AppModel.self) private var model

  var body: some View {
    if model.local(item.id) != nil {
      Button("Remove offline copy", systemImage: "minus.circle") { model.removeDownload(item.id) }
    } else {
      if let error = model.downloadErrors[item.id] { Text(error) }
      if model.fractions[item.id] == nil {
        Button(model.downloads.titles[item.id] == nil ? "Save offline" : "Resume offline copy",
               systemImage: "arrow.down.circle") { model.download(item, options: options) }
      }
      if model.fractions[item.id] != nil || model.downloads.titles[item.id] != nil {
        Button("Cancel offline copy", systemImage: "xmark.circle") { model.removeDownload(item.id) }
      }
    }
  }
}
