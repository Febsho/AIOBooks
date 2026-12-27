import AIOBooksKit
import AVFoundation
import MediaPlayer
import SwiftUI

@Observable @MainActor final class TVPlayback {
  private(set) var item: LibraryItem?
  private(set) var playing = false
  private(set) var state = PlayerState(fileCount: 0)
  private(set) var file = 0
  private(set) var seconds = 0.0
  private(set) var duration = 0.0
  private(set) var sleepMinutes = 0
  private let player = AVPlayer()
  private weak var store: TVStore?
  private var observer: Any?
  private var endObserver: NSObjectProtocol?
  private var lastSave = Date()

  var location: PlaybackLocation { .init(file: file, seconds: seconds) }
  var skip: Double { Double(UserDefaults.standard.string(forKey: "aio.tv.skip") ?? "") ?? 30 }
  var elapsed: Double { state.timeline?.elapsed(at: location) ?? seconds }
  var length: Double { state.timeline?.duration ?? duration }
  var chapterTitle: String {
    if let timeline = state.timeline, !timeline.chapters.isEmpty {
      return timeline.chapters[min(timeline.chapterIndex(at: location), timeline.chapters.count - 1)].title
    }
    guard let item, item.files.indices.contains(file) else { return "" }
    return item.files[file].name
  }

  func start(_ next: LibraryItem, store: TVStore) async {
    if item?.id == next.id { play(); return }
    stop()
    self.store = store
    item = next
    state = PlayerState(fileCount: next.files.count)
    state.setSpeed(UserDefaults.standard.object(forKey: "aio.tv.speed") as? Double ?? 1)
    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
    try? AVAudioSession.sharedInstance().setActive(true)
    remote()
    if let client = store.client, let tracks = try? await client.timeline(itemID: next.id).tracks, item?.id == next.id {
      var loaded = PlayerState(fileCount: next.files.count, tracks: tracks)
      loaded.setSpeed(state.speed)
      state = loaded
    }
    guard item?.id == next.id else { return }
    let mark = store.position(next.id).flatMap { $0.done < 0.99 ? $0 : nil }
    let place = state.resume(mark)
    await load(place.file, at: place.seconds)
    play()
    observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
                                              queue: .main) { [weak self] time in
      MainActor.assumeIsolated { self?.tick(time.seconds) }
    }
  }

  private func load(_ index: Int, at start: Double) async {
    guard let item, let client = store?.client, item.files.indices.contains(index) else { return }
    do {
      let request = try await client.mediaRequest(itemID: item.id, file: index)
      guard self.item?.id == item.id, let url = request.url, let host = url.host,
            let pair = request.value(forHTTPHeaderField: "Cookie"), pair.hasPrefix("sid="),
            let cookie = HTTPCookie(properties: [.name: "sid", .value: String(pair.dropFirst(4)),
                                                 .domain: host, .path: "/"]) else { return }
      let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: [cookie]])
      let track = AVPlayerItem(asset: asset)
      file = index
      seconds = start
      duration = 0
      if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
      endObserver = NotificationCenter.default.addObserver(
        forName: AVPlayerItem.didPlayToEndTimeNotification, object: track, queue: .main
      ) { [weak self] _ in MainActor.assumeIsolated { self?.ended() } }
      player.replaceCurrentItem(with: track)
      if start > 0 { await player.seek(to: CMTime(seconds: start, preferredTimescale: 600)) }
    } catch { store?.report(error) }
  }

  private func tick(_ time: Double) {
    guard time.isFinite, player.currentItem?.status == .readyToPlay else {
      if player.currentItem?.status == .failed, playing {
        playing = false
        store?.message = "This audio could not be played."
      }
      return
    }
    seconds = max(0, time)
    let total = player.currentItem?.duration.seconds ?? 0
    duration = total.isFinite ? total : 0
    if state.timerExpired() {
      sleepMinutes = 0
      pause()
    }
    if playing, Date().timeIntervalSince(lastSave) > 10 { save() }
    nowPlaying()
  }

  private func ended() {
    switch state.trackEnded(file: file) {
    case .advance(let next):
      Task { await load(next.file, at: next.seconds); if playing { player.rate = Float(state.speed) } }
    case .pause:
      sleepMinutes = 0
      pause()
    case .finished:
      seconds = duration
      pause()
    }
  }

  func play() {
    guard item != nil else { return }
    playing = true
    player.playImmediately(atRate: Float(state.speed))
  }

  func pause() {
    guard playing else { return }
    playing = false
    player.pause()
    save()
  }

  func toggle() { playing ? pause() : play() }

  func seek(by delta: Double) {
    go(to: state.seek(from: location, by: delta, trackDuration: duration))
  }

  func go(to place: PlaybackLocation) {
    Task {
      if place.file != file {
        await load(place.file, at: place.seconds)
        if playing { play() }
      } else {
        seconds = place.seconds
        await player.seek(to: CMTime(seconds: place.seconds, preferredTimescale: 600))
      }
      save()
    }
  }

  func chapter(_ step: Int) {
    if let timeline = state.timeline, !timeline.chapters.isEmpty {
      let index = timeline.chapterIndex(at: location) + step
      if timeline.chapters.indices.contains(index) { go(to: timeline.chapters[index].location) }
    } else if let item, item.files.indices.contains(file + step) {
      go(to: .init(file: file + step, seconds: 0))
    }
  }

  func speed(_ value: Double) {
    state.setSpeed(value)
    UserDefaults.standard.set(value, forKey: "aio.tv.speed")
    if playing { player.rate = Float(value) }
  }

  func sleep(_ minutes: Int) {
    sleepMinutes = minutes
    state.setSleepTimer(minutes == 0 ? .off : minutes < 0 ? .endOfTrack
      : .deadline(Date().addingTimeInterval(Double(minutes) * 60)))
  }

  private func save() {
    guard let item, let store, duration > 0 || state.timeline != nil else { return }
    lastSave = Date()
    let position = state.progress(at: location, trackDuration: duration)
    Task { await store.save(item, position) }
  }

  func stop() {
    pause()
    if let observer { player.removeTimeObserver(observer) }
    observer = nil
    if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
    endObserver = nil
    player.replaceCurrentItem(with: nil)
    item = nil
    seconds = 0
    duration = 0
    sleepMinutes = 0
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
  }

  private func remote() {
    let center = MPRemoteCommandCenter.shared()
    for command in [center.playCommand, center.pauseCommand, center.togglePlayPauseCommand,
                    center.skipForwardCommand, center.skipBackwardCommand] {
      command.removeTarget(nil)
    }
    // These arrive on the main thread.
    center.playCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.play() }; return .success }
    center.pauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.pause() }; return .success }
    center.togglePlayPauseCommand.addTarget { [weak self] _ in MainActor.assumeIsolated { self?.toggle() }; return .success }
    center.skipForwardCommand.preferredIntervals = [NSNumber(value: skip)]
    center.skipBackwardCommand.preferredIntervals = [NSNumber(value: skip)]
    center.skipForwardCommand.addTarget { [weak self] _ in
      MainActor.assumeIsolated { if let self { self.seek(by: self.skip) } }
      return .success
    }
    center.skipBackwardCommand.addTarget { [weak self] _ in
      MainActor.assumeIsolated { if let self { self.seek(by: -self.skip) } }
      return .success
    }
  }

  private func nowPlaying() {
    guard let item else { return }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = [
      MPMediaItemPropertyTitle: item.title, MPMediaItemPropertyArtist: item.author,
      MPMediaItemPropertyPlaybackDuration: length, MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
      MPNowPlayingInfoPropertyPlaybackRate: playing ? state.speed : 0,
    ]
  }
}
