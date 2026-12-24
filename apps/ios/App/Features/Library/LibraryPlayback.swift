import AIOBooksKit
import AVFoundation
import MediaPlayer
import SwiftUI

@MainActor @Observable final class PlaybackController {
  var current: LibraryItem?
  var reading: LibraryItem?
  private var shouldStartDefaultTimer = false
  private var lastWasAudio = false
  var accessory: LibraryItem? {
    playing || lastWasAudio ? current ?? reading : reading ?? current
  }
  func preferReading() { lastWasAudio = false }
  var readPage = 0
  private(set) var state = PlayerState(fileCount: 0)
  private(set) var location = PlaybackLocation(file: 0, seconds: 0)
  private(set) var duration = 0.0
  private(set) var playing = false
  private(set) var status = ""
  private(set) var timer = 0
  private var timerStart: PlaybackLocation?
  /// Where and when the listener last did something, so was certainly awake.
  private var awake = (location: PlaybackLocation(file: 0, seconds: 0), date: Date())
  private(set) var recovery: SleepRecovery?
  private(set) var artwork: UIImage?
  private weak var model: AppModel?
  private let player = AVPlayer()
  private var clock = ActivityClock()
  private var pausedAt = Date()
  private var lastSave = Date()
  private var lastTick = Date()
  private var ready = false
  private var seeking = false
  private var loadTask: Task<Void, Never>?
  private var silenceTask: Task<Void, Never>?
  private var silenceRanges: [Range<Double>] = []
  private var silenceWindow: Range<Double>?
  private var silenceUnavailable = false
  private var silenceDownload: Task<Void, Never>?
  private var silenceFile: URL?
  private var chapterTask: Task<Void, Never>?
  private var chapterFile: URL?
  private var fileState: PlayerState?
  private var officialSource: String?
  var chapterSource: String { officialSource ?? "From your files" }
  var canSearchEditions: Bool { model?.offline == false && ChapterLookup.enabled }
  private var probe: Task<Void, Never>?
  private var catchUp: Task<Void, Never>?
  private(set) var pendingSave: Task<Void, Never>?
  private var resumeTask: Task<Void, Never>?
  private var commands: [(MPRemoteCommand, Any)] = []
  private var session = UUID()
  private var lastSpeed = ""
  private var listening = ListeningCoverage()
  private var heardFrom: PlaybackLocation?
  private var lastCoverageSave = Date()
  private var sleepChapterEnd: Double?
  private var fading = false
  var nextTitle: LibraryItem?
  var nextCatalogBook: Book?
  private var readyAtEnd = false
  private var seekID = UUID()
  private let unavailable = "Audio unavailable. Check your session or file format."
  var skip: Double {
    guard let value = Int(Preferences.load().skip), (1...3600).contains(value) else { return 15 }
    return Double(value)
  }
  var index: Int { state.timeline?.chapterIndex(at: location) ?? location.file }
  var sections: Int { state.timeline?.chapters.count ?? state.fileCount }
  func title(_ i: Int) -> String {
    if let chapters = state.timeline?.chapters, chapters.indices.contains(i),
       !chapters[i].title.isEmpty, current?.files[chapters[i].location.file].name != chapters[i].title {
      return chapters[i].title
    }
    return state.timeline?.chapterTitle(at: i, bookTitle: current?.title ?? "") ?? "Part \(i+1)"
  }

  func attach(_ model: AppModel) { self.model = model }

  func run() async {
    guard let model else { return }
    let background = Task {
      for await _ in NotificationCenter.default.notifications(
        named: UIApplication.didEnterBackgroundNotification
      ).map({ _ in true }) {
        if playing { remember() }
        await flush()
      }
    }
    let interrupt = Task {
      for await type in NotificationCenter.default.notifications(
        named: AVAudioSession.interruptionNotification
      ).map({ $0.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt }) {
        if type == AVAudioSession.InterruptionType.began.rawValue { pause() }
      }
    }
    let route = Task {
      for await reason in NotificationCenter.default.notifications(
        named: AVAudioSession.routeChangeNotification
      ).map({ $0.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt }) {
        if reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue { pause() }
      }
    }
    defer {
      route.cancel()
      background.cancel()
      interrupt.cancel()
      stop()
      reading = nil

    }
    var count = 0
    while !Task.isCancelled {
      do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
      count += 1
      if current != nil { tick() }
      if count % 240 == 0, UIApplication.shared.applicationState == .active {
        Task {
          if model.offline { await model.refreshLibrary() }
          else { await model.pullPositions() }
          if model.saved.state == nil {
            await model.saved.load(model)
            await model.saved.authorNews(model)
          } else {
            await model.saved.flushFinished(model)
          }
        }
      } else if count % 8 == 0 {
        Task { await flush() }
      }
    }
  }
  func write(_ item: LibraryItem, _ mark: Position) async {
    guard let model else { return }
    do {
      let saved = try await model.progress.save(itemID: item.id, kind: item.kind, position: mark)
      guard model.active else { return }
      guard saved else { return }
      await model.refreshPositions()
      await model.tracking.sync(item, position: mark, model: model)
    } catch { model.report(error) }
  }
  private func scanSilence() {
    guard Preferences.load().skipSilence else {
      if silenceTask != nil || silenceWindow != nil || silenceDownload != nil || silenceFile != nil || silenceUnavailable {
        resetSilence()
      }
      return
    }
    guard catchUp == nil, !silenceUnavailable, let item = player.currentItem,
      let asset = item.asset as? AVURLAsset, duration > 0 else { return }
    guard let url = asset.url.isFileURL ? asset.url : silenceFile else {
      prepareSilenceFile()
      return
    }
    let time = location.seconds
    if let quiet = silenceRanges.first(where: { $0.contains(time) }),
      quiet.upperBound - time >= 0.18, quiet.upperBound < duration - 0.05 {
      go(.init(file: location.file, seconds: quiet.upperBound), automatic: true)
      return
    }
    guard silenceTask == nil, silenceWindow?.contains(time) != true else { return }
    let start = max(0, time - 0.2)
    let end = min(duration + 0.01, start + SilenceScan.window - 2)
    guard end > start else { return }
    silenceWindow = start..<end
    silenceTask = Task { [weak self] in
      let scan = Task.detached(priority: .utility) { try SilenceScan.ranges(in: url, from: start) }
      let result = await withTaskCancellationHandler {
        await scan.result
      } onCancel: { scan.cancel() }
      guard let self, !Task.isCancelled else { return }
      silenceTask = nil
      switch result {
      case .success(let ranges): silenceRanges = ranges
      case .failure: silenceUnavailable = true
      }
    }
  }

  /// Keep one temporary copy of a streamed track while silence detection is enabled.
  private func prepareSilenceFile() {
    guard silenceDownload == nil, let model, let item = current,
      item.files.indices.contains(location.file) else { return }
    let file = location.file
    let ext = URL(fileURLWithPath: item.files[file].name).pathExtension
    let temporary = URL.temporaryDirectory.appending(path: "aio-silence-" + UUID().uuidString)
    let destination = ext.isEmpty ? temporary : temporary.appendingPathExtension(ext)
    silenceDownload = Task { [weak self] in
      do {
        try await model.client.downloadMedia(itemID: item.id, file: file, to: destination)
        try Task.checkCancellation()
        guard let self else {
          try? FileManager.default.removeItem(at: destination)
          return
        }
        silenceFile = destination
        silenceDownload = nil
      } catch {
        try? FileManager.default.removeItem(at: destination)
        guard let self, !Task.isCancelled else { return }
        silenceDownload = nil
        silenceUnavailable = true
        model.expired(error)
      }
    }
  }

  private func resetSilence() {
    silenceTask?.cancel()
    silenceTask = nil
    silenceRanges = []
    silenceWindow = nil
    silenceUnavailable = false
    silenceDownload?.cancel()
    silenceDownload = nil
    if let silenceFile { try? FileManager.default.removeItem(at: silenceFile) }
    silenceFile = nil
  }

  func flush() async {
    await pendingSave?.value
    guard let model, model.active, await model.client.username != nil, !(await model.progress.snapshot.pending.isEmpty) else { return }
    do {
      try await model.progress.flush()
      await model.refreshPositions()
    } catch { model.expired(error) }
  }
  func pull(_ item: LibraryItem, limit: Int) async {
    guard let model, model.active, !model.offline, !Task.isCancelled else { return }
    let task = Task {
      do {
        try await model.syncPositions(itemID: item.id)
      } catch { model.expired(error) }
    }
    let end = Date().addingTimeInterval(Double(limit) / 1000)
    // Poll a completion flag so the UI deadline does not depend on transport cancellation.
    var finished = false
    let waiter = Task {
      await task.value
      finished = true
    }
    while !finished && !Task.isCancelled && Date() < end {
      try? await Task.sleep(for: .milliseconds(50))
    }
    if !finished {
      task.cancel()
      waiter.cancel()
    }
  }

  func start(_ item: LibraryItem, bookmark: Bookmark? = nil) {
    lastWasAudio = true
    guard let model else { return }
    model.history.record(item)
    if current?.id == item.id {
      if let bookmark { jump(bookmark) }
      if !playing && recovery == nil { play() }
      return
    }
    stop()
    current = item
    state = PlayerState(fileCount: item.files.count)
    lastSpeed = Preferences.load().speed
    let title: TitlePreferences? = model.settings.values.get("title." + item.id)
    state.setSpeed(title?.speed ?? Double(lastSpeed) ?? 1)
    listening = model.loadCoverage(ListeningCoverage.self, item) ?? ListeningCoverage()
    lastCoverageSave = Date()
    heardFrom = nil
    nextTitle = nil
    nextCatalogBook = nil
    model.accentArtwork = item.cover
    player.volume = Float(
      min(1, max(0, UserDefaults.standard.object(forKey: "aio.volume") as? Double ?? 1)))
    lastSave = Date()
    let token = session
    installCommands()
    let mark = model.positions[item.id]
    if let key = recoveryKey, let data = UserDefaults.standard.data(forKey: key) {
      recovery = try? JSONDecoder().decode(SleepRecovery.self, from: data)
    }
    shouldStartDefaultTimer = recovery == nil
    let bookmarkLocation = bookmark.flatMap { item.files.indices.contains($0.file) ? PlaybackLocation(file: $0.file, seconds: Double($0.page)) : nil }
    load(bookmarkLocation ?? state.resume(mark), autoplay: bookmarkLocation != nil || recovery == nil,
         saveOnReady: bookmarkLocation != nil)
    markAwake(location)
    if bookmarkLocation == nil {
      catchUp = Task {
        await pull(item, limit: 5000)
        guard !Task.isCancelled, token == session else { return }
        catchUp = nil
        if let latest = model.positions[item.id], latest.at > (mark?.at ?? 0) { adopt(latest) }
        else if !playing && recovery == nil { remember() }
      }
    }
    probe = Task {
      async let image = model.covers.image(item.cover, client: model.client)
      var tracks: [AudioTrack?] = []
      do {
        if let local = model.local(item.id) { tracks = try local.timeline().tracks }
        else { tracks = try await model.client.timeline(itemID: item.id).tracks }
      } catch { model.expired(error) }
      guard token == session else { return }
      let input = tracks
      async let discovery: Void? = try? discover(item, model, input)
      do {
        let result = try await image
        if token == session {
          artwork = result
          publish()
        }
      } catch { model.expired(error) }
      _ = await discovery
    }
  }
  private func mediaAsset(_ item: LibraryItem, _ fileIndex: Int, _ model: AppModel) async throws -> AVURLAsset {
    if let file = model.local(item.id)?.audio(fileIndex) {
      return AVURLAsset(url: file)
    } else {
      guard !model.offline else { throw URLError(.notConnectedToInternet) }
      let request = try await model.client.mediaRequest(itemID: item.id, file: fileIndex)
      try Task.checkCancellation()
      guard let url = request.url, let host = url.host,
        let pair = request.value(forHTTPHeaderField: "Cookie"), pair.hasPrefix("sid="),
        let cookie = HTTPCookie(properties: [
          .name: "sid", .value: String(pair.dropFirst(4)), .domain: host, .path: "/",
        ])
      else { throw ClientError.unauthorized(nil) }
      return AVURLAsset(url: url, options: [AVURLAssetHTTPCookiesKey: [cookie]])
    }
  }

  private func discover(_ item: LibraryItem, _ model: AppModel, _ supplied: [AudioTrack?]) async throws {
    var tracks = [AudioTrack]()
    for i in item.files.indices {
      try Task.checkCancellation()
      if supplied.count == item.files.count, let track = supplied[i], track.duration > 0, track.duration.isFinite {
        tracks.append(BookChapters.mediaTrack(track))
      } else {
        let asset = try await mediaAsset(item, i, model)
        tracks.append(.init(duration: try await asset.load(.duration).seconds))
      }
    }
    try Task.checkCancellation()
    var next = PlayerState(fileCount: tracks.count, tracks: tracks.enumerated().map { i, track in
      AudioTrack(duration: track.duration, chapters: [.init(title: item.files[i].name)])
    })
    guard let timeline = next.timeline else { return }
    next.setSpeed(state.speed)
    next.setSleepTimer(state.sleepTimer)
    let embedded = BookChapters.embedded(tracks)
    if let embedded { next.setChapters(embedded) }
    fileState = next
    state = next
    if let latest = model.positions[item.id], latest.value == nil,
       latest.reset != true, latest.done > 0 { adopt(latest) }

    let file = ChapterCache.file(item, account: model.accountID, tracks: tracks)
    chapterFile = file
    let cached = ChapterCache.read(file)
    if ChapterLookup.enabled, let cached, timeline.replacingChapters(cached.cuts) != nil {
      state.setChapters(cached.cuts)
      officialSource = cached.source
    }
    publish()
    if canSearchEditions, cached?.manual != true {
      chapterTask = Task {
        guard let result = await ChapterLookup.online(title: item.title, author: item.author,
                                                       duration: timeline.duration, language: item.language),
              !Task.isCancelled, canSearchEditions else { return }
        applyChapters(result)
      }
    }
    guard embedded == nil else { return }
    for i in tracks.indices {
      try Task.checkCancellation()
      guard let asset = try? await mediaAsset(item, i, model),
            let metadata = try? await ChapterLookup.embedded(in: asset), !metadata.isEmpty else { continue }
      tracks[i] = .init(duration: tracks[i].duration, chapters: metadata)
    }
    try Task.checkCancellation()
    if let cuts = BookChapters.embedded(tracks) {
      fileState?.setChapters(cuts)
      if officialSource == nil {
        state.setChapters(cuts)
        publish()
      }
    }
  }

  func chooseEdition(_ edition: BookChapters.Edition) async throws {
    let token = session
    guard let length = state.timeline?.duration, canSearchEditions else { throw URLError(.notConnectedToInternet) }
    let (result, _) = try await ChapterLookup.chapters(edition, duration: length, manual: true)
    try Task.checkCancellation()
    guard session == token, canSearchEditions else { throw CancellationError() }
    applyChapters(result)
  }

  private func applyChapters(_ result: ChapterCache) {
    guard let chapterFile else { return }
    if result.manual { chapterTask?.cancel() }
    state.setChapters(result.cuts)
    officialSource = result.cuts.isEmpty ? nil : result.source
    publish()
    result.save(to: chapterFile)
  }

  func useFileChapters() {
    guard var fallback = fileState else { return }
    fallback.setSpeed(state.speed)
    fallback.setSleepTimer(state.sleepTimer)
    state = fallback
    applyChapters(ChapterCache(cuts: [], source: "From your files", manual: true))
  }

  func useDownload(_ id: String) {
    guard current?.id == id, !readyAtEnd else { return }
    load(location, autoplay: playing)
  }

  func adopt(_ position: Position) {
    guard current != nil else { return }
    let next = state.resume(position)
    if next.file != location.file || abs(next.seconds - location.seconds) > 1 {
      load(next, autoplay: playing)
    }
  }

  private func activate() throws {
    let audio = AVAudioSession.sharedInstance()
    try audio.setCategory(.playback, mode: .spokenAudio)
    try audio.setActive(true)
  }
  private func load(_ target: PlaybackLocation, autoplay: Bool, saveOnReady: Bool = false) {
    heardFrom = nil
    seekID = UUID()
    loadTask?.cancel()
    resetSilence()
    player.pause()
    player.replaceCurrentItem(with: nil)
    readyAtEnd = false
    ready = false
    seeking = false
    duration = 0
    location = target
    playing = autoplay
    publish()
    status = "Loading …"
    guard let item = current, let model, item.files.indices.contains(target.file) else {
      failed()
      return
    }
    loadTask = Task {
      do {
        let asset = try await mediaAsset(item, target.file, model)
        try Task.checkCancellation()
        let track = AVPlayerItem(asset: asset)
        player.replaceCurrentItem(with: track)
        let timeout = Date().addingTimeInterval(45)
        while track.status == .unknown {
          if Date() > timeout { throw URLError(.timedOut) }
          try await Task.sleep(for: .milliseconds(80))
        }
        try Task.checkCancellation()
        guard track.status == .readyToPlay else { throw track.error ?? ClientError.invalidResponse }
        let length = track.duration.seconds
        duration = length.isFinite ? max(0, length) : 0
        if target.seconds > 0 {
          let time = target.seconds < duration || duration == 0 ? target.seconds : 0
          await player.seek(to: CMTime(seconds: time, preferredTimescale: 60000),
                            toleranceBefore: .zero, toleranceAfter: .zero)
          try Task.checkCancellation()
          location = .init(file: target.file, seconds: time)
        }
        ready = true
        if saveOnReady { remember() }
        status = state.timeline == nil ? "Using individual tracks" : ""
        if playing { begin() } else { publish() }
        for await _ in NotificationCenter.default.notifications(
          named: AVPlayerItem.didPlayToEndTimeNotification, object: track
        ).map({ _ in true }) {
          guard !Task.isCancelled, player.currentItem === track else { return }
          ended()
        }
      } catch {
        guard !Task.isCancelled else { return }
        if !model.expired(error) {
          failed()
          guard !model.offline, model.local(item.id) == nil else { return }
          do {
            _ = try await model.client.media(itemID: item.id, file: target.file, range: "bytes=0-0")
          } catch { model.expired(error) }
        }
      }
    }
  }
  private func failed() {
    player.pause()
    playing = false
    ready = false
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    status = unavailable
    publish()
  }
  private func begin() {
    do { try activate() } catch {
      playing = false
      status = "Tap play or check the audio format."
      return
    }
    if shouldStartDefaultTimer {
      shouldStartDefaultTimer = false
      let hour = Calendar.current.component(.hour, from: .now)
      if timer == 0, (hour >= 22 || hour < 5), let minutes = Int(Preferences.load().sleep), minutes > 0 {
        sleep(minutes)
      }
    }
    playing = true
    status = state.timeline == nil ? "Using individual tracks" : ""
    clock.audioStarted()
    heardFrom = location
    lastTick = Date()
    player.playImmediately(atRate: Float(state.speed))
    publish()
  }
  func play() {
    lastWasAudio = true
    guard let item = current, let model, !playing else { return }
    shouldStartDefaultTimer = true
    dismissRecovery()
    markAwake(location)
    if readyAtEnd {
      if location.file + 1 < state.fileCount {
        load(.init(file: location.file + 1, seconds: 0), autoplay: true)
      } else {
        load(.init(file: 0, seconds: 0), autoplay: true)
      }
      return
    }
    if status == unavailable || status == "Finished" {
      load(status == "Finished" ? .init(file: 0, seconds: 0) : location, autoplay: true)
      return
    }
    let delay = -pausedAt.timeIntervalSinceNow
    playing = true
    guard ready else { return }
    resumeTask?.cancel()
    resumeTask = Task {
      if delay > 10 {
        await pull(item, limit: 5000)
        guard !Task.isCancelled, playing else { return }
        if let p = model.positions[item.id], Double(p.at) > pausedAt.timeIntervalSince1970 * 1000 {
          let next = state.resume(p)
          if next.file != location.file || abs(next.seconds - location.seconds) > 1 {
            load(next, autoplay: true)
            markAwake(next)
            return
          }
        }
      }
      guard !Task.isCancelled, playing else { return }
      if delay > 30, let back = Double(Preferences.load().rewind), back > 0 {
        seek(-back)
        if !ready { return }
      }
      begin()
    }
  }
  func toggle() { if playing { pause() } else { play() } }
  func pause(save: Bool = true) {
    guard playing else { return }
    resumeTask?.cancel()
    if ready, !seeking, !readyAtEnd, save {
      let time = player.currentTime().seconds
      if time.isFinite { location = .init(file: location.file, seconds: max(0, time)) }
    }
    if let model {
      clock.audioPaused(
        current, ready: ready && !seeking && player.timeControlStatus == .playing,
        into: &model.history)
    }
    if let current { model?.saveCoverage(listening, current) }
    heardFrom = nil
    player.pause()
    playing = false
    model?.publishWidget()
    pausedAt = Date()
    if save { remember() }
    publish()
    try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
  }
  func stop(save: Bool = true) {
    session = UUID()
    catchUp?.cancel()
    probe?.cancel()
    chapterTask?.cancel()
    chapterFile = nil
    fileState = nil
    officialSource = nil
    loadTask?.cancel()
    resetSilence()
    resumeTask?.cancel()
    guard current != nil else { return }
    pause(save: save)
    catchUp = nil
    player.replaceCurrentItem(with: nil)
    for (command, target) in commands { command.removeTarget(target) }
    commands = []
    MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    recovery = nil
    timerStart = nil
    current = nil
    timer = 0
    artwork = nil
    ready = false
    status = ""
  }
  private func ended() {
    guard playing, !seeking else { return }
    if let model {
      clock.audioPaused(current, ready: !seeking, into: &model.history)
    }
    if duration > 0 { location = .init(file: location.file, seconds: duration) }
    recordListening()
    if let current, let model {
      model.saveCoverage(listening, current)
      if location.file == current.files.count - 1 {
        let total = state.timeline?.duration ?? (current.files.count == 1 ? duration : 0)
        if listening.finished(duration: total, naturalEnd: true) {
          model.saved.mark(current, finished: true, model: model)
        }
        nextTitle = model.nextInSeries(after: current)
        if nextTitle == nil {
          let token = session
          Task {
            let next = await model.nextCatalogInSeries(after: current)
            if session == token, self.current?.id == current.id { nextCatalogBook = next }
          }
        }
      }
    }
    heardFrom = nil
    remember()
    if timer < 0, let end = sleepChapterEnd, let timeline = state.timeline,
       location.file + 1 < state.fileCount, timeline.elapsed(at: location) < end - 0.1 {
      load(.init(file: location.file + 1, seconds: 0), autoplay: true)
      return
    }
    switch state.trackEnded(file: location.file) {
    case .advance(let next): load(next, autoplay: true)
    case .pause:
      readyAtEnd = true
      finishTimer(atEnd: true)
    case .finished:
      pause(save: false)
      status = "Finished"
      model?.removeFinishedDownloadsIfIdle()
    }
  }
  private func tick() {
    tickSleep()
    guard ready, !seeking else { return }
    if player.currentItem?.status == .failed {
      let unauthorized = player.currentItem?.errorLog()?.events.contains { $0.errorStatusCode == 401 }
      if unauthorized == true, let model {
        Task { _ = try? await model.client.validateSession() }
      }
      failed()
      return
    }
    if state.timeline != nil && status == "Using individual tracks" { status = "" }
    let t = player.currentTime().seconds
    if t.isFinite { location = .init(file: location.file, seconds: max(0, t)) }
    if let d = player.currentItem?.duration.seconds, d.isFinite, d > 0 { duration = d }
    guard playing else { return }
    if player.timeControlStatus == .playing {
      recordListening()
      scanSilence()
    } else { heardFrom = nil }
    if -lastTick.timeIntervalSinceNow >= 5, let model {
      let pref = Preferences.load().speed
      if pref != lastSpeed {
        lastSpeed = pref
        let override: TitlePreferences? = current.flatMap { model.settings.values.get("title." + $0.id) }
        applySpeed(override?.speed ?? Double(pref) ?? 1)
      }
      clock.tick(
        playing: current, audioReady: player.timeControlStatus == .playing, into: &model.history)
      lastTick = Date()
    }
    if -lastSave.timeIntervalSinceNow >= 3 && player.timeControlStatus == .playing {
      remember()
      publish()
    }
  }
  private func recordListening() {
    if let previous = heardFrom, previous.file == location.file,
       location.seconds - previous.seconds <= max(1.2, state.speed * 0.9) {
      listening.hear(file: location.file, from: previous.seconds, to: location.seconds)
    }
    heardFrom = location
    if -lastCoverageSave.timeIntervalSinceNow > 4, let current {
      model?.saveCoverage(listening, current)
      lastCoverageSave = Date()
    }
  }

  private func remember() {
    guard catchUp == nil, let item = current, ready, !seeking, duration > 0 || state.timeline != nil else { return }
    lastSave = Date()
    let p = state.progress(at: location, trackDuration: duration)
    guard let model else { return }
    pendingSave = Task { [pendingSave, model] in
      await pendingSave?.value
      await model.playback.write(item, p)
    }
  }
  func go(_ target: PlaybackLocation, automatic: Bool = false) {
    guard current != nil else { return }
    heardFrom = nil
    if !automatic, timer < 0, let timeline = state.timeline {
      sleepChapterEnd = state.section(timeline.chapterIndex(at: target)).map { $0.start + $0.duration }
    }
    if !automatic {
      catchUp?.cancel()
      catchUp = nil
      markAwake(target)
    }
    if target.file != location.file || !ready {
      load(target, autoplay: playing, saveOnReady: true)
      return
    }
    readyAtEnd = false
    seeking = true
    location = target
    status = ""
    let token = UUID()
    seekID = token
    player.seek(
      to: CMTime(seconds: target.seconds, preferredTimescale: 600), toleranceBefore: .zero,
      toleranceAfter: .zero
    ) { [weak self] done in
      Task { @MainActor in
        guard let self, self.seekID == token, self.ready else { return }
        self.seeking = false
        if done {
          if self.playing { self.heardFrom = self.location }
          self.remember()
          self.publish()
        }
      }
    }
  }
  func seek(_ delta: Double) { go(state.seek(from: location, by: delta, trackDuration: duration)) }
  func jump(_ bookmark: Bookmark) {
    guard current?.files.indices.contains(bookmark.file) == true else { return }
    go(.init(file: bookmark.file, seconds: Double(bookmark.page)))
  }
  func jump(_ i: Int) { if let section = state.section(i) { go(section.location) } }
  func speed(_ rate: Double) {
    applySpeed(rate)
    if let current, let model { model.editTitle(current.id) { $0.speed = state.speed } }
  }

  func applySpeed(_ rate: Double) {
    state.setSpeed(rate)
    if playing && ready && player.rate != 0 { player.rate = Float(state.speed) }
    publish()
  }
  func volume(_ value: Double) { if !fading { player.volume = Float(value) } }
  func sleep(_ minutes: Int) {
    shouldStartDefaultTimer = false
    dismissRecovery()
    timerStart = minutes == 0 ? nil : location
    timer = minutes
    fading = false
    player.volume = normalVolume
    sleepChapterEnd = minutes < 0 && state.timeline != nil ? state.section(index).map { $0.start + $0.duration } : nil
    state.setSleepTimer(
      minutes == 0
        ? .off
        : minutes < 0 ? .endOfTrack : .deadline(Date().addingTimeInterval(Double(minutes) * 60)))
  }
  private var normalVolume: Float {
    Float(min(1, max(0, UserDefaults.standard.object(forKey: "aio.volume") as? Double ?? 1)))
  }

  var sleepRemaining: Double {
    if case .deadline(let time) = state.sleepTimer { return time.timeIntervalSinceNow }
    if let end = sleepChapterEnd, let timeline = state.timeline {
      return (end - timeline.elapsed(at: location)) / state.speed
    }
    if duration > 0 { return (duration - location.seconds) / state.speed }
    return .infinity
  }

  private func tickSleep() {
    guard timer != 0, playing else { return }
    let left = sleepRemaining
    if left <= 0 {
      state.setSleepTimer(.off)
      finishTimer(atEnd: false)
    } else if left < 15 {
      fading = true
      player.volume = normalVolume * Float(left / 15)
    }
  }

  func extendSleep() {
    guard timer != 0 || recovery != nil else { return }
    let wasPlaying = playing
    if case .deadline(let end) = state.sleepTimer, timer > 0 {
      state.setSleepTimer(.deadline(max(Date(), end).addingTimeInterval(300)))
      fading = false
      player.volume = normalVolume
    } else { sleep(5) }
    if !wasPlaying { play() }
  }

  private var recoveryKey: String? {
    guard let model, let current else { return nil }
    return "sleep.\(model.accountID).\(current.id)"
  }

  private func finishTimer(atEnd: Bool) {
    timer = 0
    fading = false
    player.volume = normalVolume
    defer { timerStart = nil; sleepChapterEnd = nil }
    guard playing, let timerStart, let key = recoveryKey else { return }
    pause(save: !atEnd)
    status = "Sleep timer ended"
    keep(SleepRecovery(start: timerStart, stop: location), key)
  }

  private func keep(_ record: SleepRecovery, _ key: String) {
    recovery = record
    UserDefaults.standard.set(try? JSONEncoder().encode(record), forKey: key)
  }

  private func markAwake(_ location: PlaybackLocation) { awake = (location, Date()) }

  /// AirPods pause on falling asleep with an ordinary pause command. iOS does not say why, so a
  /// Bluetooth pause after a long stretch without any action is offered as a possible sleep.
  private func remotePause() {
    let bluetooth = AVAudioSession.sharedInstance().currentRoute.outputs.contains {
      $0.portType == .bluetoothA2DP || $0.portType == .bluetoothLE
    }
    let asleep = playing && bluetooth && -awake.date.timeIntervalSinceNow >= 600
    pause()
    if asleep, let key = recoveryKey {
      keep(SleepRecovery(start: awake.location, stop: location, automatic: true), key)
    }
  }

  func dismissRecovery() {
    guard recovery != nil, let key = recoveryKey else { return }
    recovery = nil
    UserDefaults.standard.removeObject(forKey: key)
    if status == "Sleep timer ended" { status = "" }
  }

  func recover(minutesBack: Int? = nil) {
    guard let recovery else { return }
    let target = recovery.target(in: state, minutesBack: minutesBack)
    dismissRecovery()
    markAwake(target)
    catchUp?.cancel()
    catchUp = nil
    load(target, autoplay: true, saveOnReady: true)
  }

  private func publish() {
    model?.publishWidget()
    guard let item = current else { return }
    var info: [String: Any] = [
      MPMediaItemPropertyTitle: item.title, MPMediaItemPropertyArtist: item.author,
      MPMediaItemPropertyPlaybackDuration: state.timeline?.duration ?? duration,
      MPNowPlayingInfoPropertyElapsedPlaybackTime: state.timeline?.elapsed(at: location) ?? location.seconds,
      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
      MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
      MPNowPlayingInfoPropertyPlaybackRate: playing && ready ? Double(player.rate) : 0,
    ]
    if item.files.indices.contains(location.file) {
      info[MPMediaItemPropertyAlbumTitle] = item.files[location.file].name
    }
    if sections > 1 {
      info[MPMediaItemPropertyTitle] = title(index)
      info[MPMediaItemPropertyAlbumTitle] = item.title
      info[MPNowPlayingInfoPropertyChapterNumber] = index + 1
      info[MPNowPlayingInfoPropertyChapterCount] = sections
    }
    if let artwork {
      info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.size) { @Sendable _ in artwork
      }
    }
    MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    let center = MPRemoteCommandCenter.shared()
    let intervals = [NSNumber(value: skip)]
    center.skipForwardCommand.preferredIntervals = intervals
    center.skipBackwardCommand.preferredIntervals = intervals
    center.nextTrackCommand.isEnabled = index + 1 < sections
    center.previousTrackCommand.isEnabled = index > 0
    center.changePlaybackPositionCommand.isEnabled = ready && (duration > 0 || state.timeline != nil)
  }
  private func installCommands() {
    let center = MPRemoteCommandCenter.shared()
    func add(
      _ command: MPRemoteCommand,
      _ action: @escaping @MainActor @Sendable (PlaybackController, Double) -> Void
    ) {
      command.isEnabled = true
      let target = command.addTarget { @Sendable [weak self] event in
        let value = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime ?? 0
        Task { @MainActor in if let self, self.current != nil { action(self, value) } }
        return .success
      }
      commands.append((command, target))
    }
    center.skipForwardCommand.preferredIntervals = [NSNumber(value: skip)]
    center.skipBackwardCommand.preferredIntervals = [NSNumber(value: skip)]
    add(center.playCommand) { p, _ in p.play() }
    add(center.pauseCommand) { p, _ in p.remotePause() }
    add(center.togglePlayPauseCommand) { p, _ in p.toggle() }
    add(center.nextTrackCommand) { p, _ in p.jump(p.index + 1) }
    add(center.previousTrackCommand) { p, _ in p.jump(p.index - 1) }
    add(center.skipForwardCommand) { p, _ in p.seek(p.skip) }
    add(center.skipBackwardCommand) { p, _ in p.seek(-p.skip) }
    add(center.changePlaybackPositionCommand) { p, t in
      let location = p.state.timeline?.location(at: t)
        ?? .init(file: p.location.file, seconds: min(p.duration, max(0, t)))
      p.go(location)
    }
    add(center.stopCommand) { p, _ in
      if p.model?.router.media?.item.kind == .audio { p.model?.router.media = nil }
      p.stop()
    }
  }
}
