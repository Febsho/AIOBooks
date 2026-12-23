import AIOBooksKit
import Foundation

@MainActor
struct HandoffSearch {
  let model: AppModel
  let audio: OfflineTitle
  let book: LibraryItem
  let reading: Bool
  let status: (String) -> Void

  func find(estimate: inout Position) async throws -> Position {
    let tracks = try audio.timeline().tracks
    let player = PlayerState(fileCount: audio.item.files.count, tracks: tracks)
    guard let timeline = player.timeline, !book.files.isEmpty else { throw HandoffSpeech.Failure.unavailable }
    if reading {
      let playback = model.playback
      let location = playback.current?.id == audio.item.id ? playback.location
        : player.resume(model.positions[audio.item.id])
      estimate = Position(done: timeline.elapsed(at: location) / timeline.duration)
    }
    let source = model.positions[book.id] ?? Position()
    let files = book.files.count
    let file = reading ? min(files - 1, Int(estimate.done * Double(files)))
      : ReaderProgress.resumeFile(source, files: files)
    let local = model.local(book.id)
    func page(_ index: Int) async throws -> ReaderPage {
      try Task.checkCancellation()
      if let local { return try await local.page(file: file, page: index) }
      let paper = LibraryPaper.saved(for: .ebook, account: model.accountID, itemID: book.id)
      // Use a stable reference layout. ReaderProgress remaps the fraction on reflow.
      let ext = book.files[file].ext.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
      let layout = ["epub", "mobi", "fb2"].contains(ext)
        ? "390x844x\(paper.font)" : nil
      return try await model.client.readerPage(itemID: book.id, file: file, page: index,
                                               options: .init(inline: false, layout: layout))
    }
    let first = try await page(0)
    let count = first.count
    guard (1...100000).contains(count) else { throw HandoffSpeech.Failure.noMatch }
    let target = ReaderProgress.resumePage(source, file: file, files: files, count: count)
    let pageDuration = timeline.duration / Double(files) / Double(count)
    let base = Double(file) * timeline.duration / Double(files)
    var time = reading ? timeline.duration * estimate.done : base + Double(target) * pageDuration
    if !reading {
      estimate = player.progress(at: timeline.location(at: time), trackDuration: 0)
    }
    let language = [audio.item.language, audio.item.facets["language"], book.language, book.facets["language"]]
      .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.first { !$0.isEmpty }
    let code = CatalogLanguages.options.first { $0.name.lowercased() == language?.lowercased() }?.code
    var texts = [0: first.text]
    let attempts = reading ? 1 : 4
    for attempt in 1...attempts {
      try Task.checkCancellation()
      status("Transcribing on device (\(attempt) of \(attempts))…")
      let point = timeline.location(at: time)
      guard let url = audio.audio(point.file) else { throw HandoffSpeech.Failure.unavailable }
      let speech = try await HandoffSpeech.transcribe(url, seconds: point.seconds, language: code ?? language)
      try Task.checkCancellation()
      status("Finding the passage…")
      let center = min(count - 1, max(0, Int((time - base) / pageDuration)))
      var nearby: [Int: String] = [:]
      var match: FormatHandoff.Hit?
      for radius in 0...16 {
        for index in radius == 0 ? [center] : [center - radius, center + radius] {
          guard (0..<count).contains(index) else { continue }
          if texts[index] == nil { texts[index] = try await page(index).text }
          nearby[index] = texts[index]
        }
        if [2, 6, 16].contains(radius) {
          match = try await FormatHandoff.locate(speech, at: point.seconds, pages: nearby)
          if match != nil || nearby.count == count { break }
        }
      }
      guard let hit = match else { break }
      if reading {
        return ReaderProgress.position(file: file, files: files, page: hit.page, count: count)
      }
      if hit.page == target {
        return player.progress(at: .init(file: point.file, seconds: hit.seconds), trackDuration: 0)
      }
      time += hit.correction(to: target, secondsPerPage: pageDuration)
      time = min(timeline.duration, max(0, time))
    }
    throw HandoffSpeech.Failure.noMatch
  }
}
