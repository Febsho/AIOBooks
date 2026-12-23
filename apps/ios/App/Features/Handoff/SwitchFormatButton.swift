import AIOBooksKit
import SwiftUI

struct SwitchFormatButton: View {
  let item: LibraryItem
  @Environment(AppModel.self) private var model
  @State private var work: Task<Void, Never>?
  @State private var status = ""
  @State private var estimate: Position?
  @State private var offeringEstimate = false

  var body: some View {
    if let other = FormatHandoff.counterpart(of: item, in: model.library) {
      let reading = item.kind == .audio
      let audio = reading ? item : other
      VStack(alignment: .leading, spacing: 8) {
        if let local = model.local(audio.id) {
          if work != nil {
            Text(status).font(.callout).foregroundStyle(.secondary)
            Button("Cancel", role: .cancel) { cancel() }
          } else {
            Button(reading ? "Switch to E-Book" : "Switch to Audiobook",
                   systemImage: reading ? "book" : "headphones") {
              begin(other, audio: local)
            }
            .buttonStyle(.bordered)
          }
        } else {
          Text("Download the audiobook to switch formats.").font(.callout)
          if let fraction = model.fractions[audio.id] {
            ProgressView(value: fraction).accessibilityLabel("Audiobook download")
          }
          DownloadActions(item: audio)
        }
      }
      .onDisappear { cancel() }
      .alert("Couldn’t confirm the passage", isPresented: $offeringEstimate) {
        Button("Use Estimate") {
          if let estimate {
            status = "Opening…"
            work = Task { await open(other, at: estimate) }
          }
        }
        Button("Cancel", role: .cancel) {}
      } message: {
        Text(status + " Switch using the approximate position instead?")
      }
    }
  }

  private func cancel() {
    work?.cancel()
    work = nil
  }

  private func begin(_ other: LibraryItem, audio: OfflineTitle) {
    let reading = item.kind == .audio
    let player = model.playback
    if reading, player.current?.id == item.id { player.pause() }
    status = "Checking the book…"
    work = Task {
      var fallback = Position(done: max(0, min(1, model.positions[item.id]?.done ?? 0)))
      let search = HandoffSearch(model: model, audio: audio, book: reading ? other : item,
                                 reading: reading) { if !Task.isCancelled { status = $0 } }
      do {
        let result = try await search.find(estimate: &fallback)
        try Task.checkCancellation()
        await open(other, at: result)
      } catch {
        guard !Task.isCancelled else { return }
        work = nil
        guard !model.expired(error), model.active else { return }
        status = switch error {
        case HandoffSpeech.Failure.unavailable: "On-device transcription is unavailable for this book or device."
        case HandoffSpeech.Failure.noMatch: "There wasn’t a clear text match."
        default: "The audio or page text couldn’t be analyzed on this device."
        }
        estimate = fallback
        offeringEstimate = true
      }
    }
  }

  private func open(_ other: LibraryItem, at position: Position) async {
    defer { if !Task.isCancelled { work = nil } }
    guard model.active, !Task.isCancelled else { return }
    if model.offline && model.local(other.id) == nil {
      model.toast = "Connect to open this book."
      return
    }
    do {
      try await model.progress.save(itemID: other.id, kind: other.kind, position: position)
      await model.refreshPositions()
    } catch {
      model.report(error)
      return
    }
    guard model.active, !Task.isCancelled else { return }
    // The reader and player use different modal presenters. Outlive dismissal of this view.
    let dismiss = model.router.media != nil
    if dismiss { model.router.media = nil }
    Task { [model] in
      if dismiss { try? await Task.sleep(for: .milliseconds(600)) }
      guard model.active, model.router.media == nil else { return }
      let player = model.playback
      if other.kind == .audio, player.current?.id == other.id { player.stop(save: false) }
      model.open(other)
      if other.kind == .audio, player.current?.id == other.id, player.recovery != nil {
        player.dismissRecovery()
        player.play()
      }
    }
  }
}
