import Foundation

public struct PlaybackLocation: Equatable, Sendable {
    public let file: Int
    public let seconds: Double

    public init(file: Int, seconds: Double) {
        self.file = file
        self.seconds = seconds
    }
}

public struct PlaybackTimeline: Sendable {
    public struct Chapter: Equatable, Sendable {
        public let title: String
        public let location: PlaybackLocation
        public let start: Double
        public let duration: Double
    }

    public let offsets: [Double]
    public let duration: Double
    public let chapters: [Chapter]

    /// Like the web player, use individual tracks when the full timeline is unavailable.
    public init?(tracks: [AudioTrack?]) {
        guard !tracks.isEmpty else { return nil }
        var offsets: [Double] = []
        var starts: [(String, PlaybackLocation, Double)] = []
        var length = 0.0
        for (file, entry) in tracks.enumerated() {
            guard let track = entry, track.duration.isFinite, track.duration > 0 else { return nil }
            offsets.append(length)
            var cuts = track.chapters.filter { $0.start.isFinite && $0.start >= 0 && $0.start < track.duration }
                .sorted { $0.start < $1.start }
            if cuts.first?.start != 0 { cuts.insert(AudioChapter(start: 0), at: 0) }
            for cut in cuts {
                let start = length + cut.start
                if starts.last?.2 == start { continue }
                starts.append((cut.title, .init(file: file, seconds: cut.start), start))
            }
            length += track.duration
            guard length.isFinite else { return nil }
        }
        self.offsets = offsets
        duration = length
        chapters = starts.enumerated().map { index, cut in
            let end = index + 1 < starts.count ? starts[index + 1].2 : length
            return Chapter(title: cut.0, location: cut.1, start: cut.2, duration: end - cut.2)
        }
    }

    private init(base: Self, chapters: [Chapter]) {
        offsets = base.offsets
        duration = base.duration
        self.chapters = chapters
    }

    /// Keep file boundaries independent of the book's chapter boundaries.
    public func replacingChapters(_ cuts: [AudioChapter]) -> Self? {
        guard BookChapters.valid(cuts, duration: duration), cuts.count > 1 else { return nil }
        var starts = cuts
        if starts[0].start > 0 { starts.insert(AudioChapter(), at: 0) }
        return Self(base: self, chapters: starts.enumerated().map { i, cut in
            let end = i + 1 < starts.count ? starts[i + 1].start : duration
            return Chapter(title: cut.title, location: location(at: cut.start),
                           start: cut.start, duration: end - cut.start)
        })
    }

    public func location(at seconds: Double) -> PlaybackLocation {
        let clamped = min(max(0, seconds.isFinite ? seconds : 0), max(0, duration - 0.01))
        let file = offsets.lastIndex { $0 <= clamped } ?? 0
        return .init(file: file, seconds: clamped - offsets[file])
    }

    public func elapsed(at location: PlaybackLocation) -> Double {
        guard offsets.indices.contains(location.file) else { return 0 }
        let end = location.file + 1 < offsets.count ? offsets[location.file + 1] : duration
        let offset = offsets[location.file]
        return offset + min(max(0, location.seconds.isFinite ? location.seconds : 0), end - offset)
    }

    public func chapterIndex(at location: PlaybackLocation) -> Int {
        let time = elapsed(at: location)
        return chapters.lastIndex { $0.start <= time } ?? 0
    }

    public func chapterTitle(at index: Int, bookTitle: String) -> String? {
        guard chapters.indices.contains(index) else { return nil }
        let name = chapters[index].title
            .replacingOccurrences(of: #"\.[a-z0-9]{2,4}$"#, with: "", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: #"^(?:(?:chapter|part|track|kapitel|disc)\s*)?\d+[\s.:-]*"#,
                                  with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "Chapter \(index + 1)"
        if name.isEmpty || name.utf16.count > 55 || name.lowercased() == bookTitle.lowercased() { return prefix }
        return prefix + " · " + name
    }
}

public struct PlayerState: Sendable {
    public enum SleepTimer: Equatable, Sendable { case off, deadline(Date), endOfTrack }
    public enum TrackEnd: Equatable, Sendable { case pause, advance(PlaybackLocation), finished }

    public static let speeds: [Double] = [0.65, 0.8, 1, 1.15, 1.25, 1.5, 1.75, 2, 2.5]
    public let fileCount: Int
    public private(set) var timeline: PlaybackTimeline?

    public mutating func setChapters(_ cuts: [AudioChapter]) {
        if let updated = timeline?.replacingChapters(cuts) { timeline = updated }
    }
    public private(set) var speed = 1.0
    public private(set) var sleepTimer: SleepTimer = .off

    public init(fileCount: Int, tracks: [AudioTrack?] = []) {
        self.fileCount = max(0, fileCount)
        timeline = fileCount == tracks.count ? PlaybackTimeline(tracks: tracks) : nil
    }

    public mutating func setSpeed(_ speed: Double) {
        if Self.speeds.contains(speed) { self.speed = speed }
    }

    public mutating func setSleepTimer(_ timer: SleepTimer) { sleepTimer = timer }

    /// Call on the deadline or at a playback tick. True signals that playback should pause.
    public mutating func timerExpired(at now: Date = Date()) -> Bool {
        guard case .deadline(let deadline) = sleepTimer, now >= deadline else { return false }
        sleepTimer = .off
        return true
    }

    public mutating func trackEnded(file: Int, at now: Date = Date()) -> TrackEnd {
        if sleepTimer == .endOfTrack || timerExpired(at: now) {
            sleepTimer = .off
            return .pause
        }
        guard file >= 0, file < fileCount - 1 else { return .finished }
        return .advance(.init(file: file + 1, seconds: 0))
    }

    public func seek(from location: PlaybackLocation, by delta: Double, trackDuration: Double) -> PlaybackLocation {
        let shift = delta.isFinite ? delta : 0
        if let timeline { return timeline.location(at: timeline.elapsed(at: location) + shift) }
        let duration = trackDuration.isFinite ? max(0, trackDuration) : 0
        return .init(file: location.file, seconds: min(duration, max(0, location.seconds + shift)))
    }

    public func section(_ index: Int, trackDuration: Double = 0) -> PlaybackTimeline.Chapter? {
        if let timeline {
            return timeline.chapters.indices.contains(index) ? timeline.chapters[index] : nil
        }
        guard 0..<fileCount ~= index else { return nil }
        return .init(title: "Part \(index + 1)", location: .init(file: index, seconds: 0),
                     start: 0, duration: trackDuration.isFinite ? max(0, trackDuration) : 0)
    }

    public func scrub(section index: Int, seconds: Double, trackDuration: Double = 0) -> PlaybackLocation? {
        guard let section = section(index, trackDuration: trackDuration) else { return nil }
        let offset = min(max(0, section.duration - 0.3), max(0, seconds))
        if let timeline { return timeline.location(at: section.start + offset) }
        return .init(file: section.location.file, seconds: section.location.seconds + offset)
    }

    public func progress(at location: PlaybackLocation, trackDuration: Double) -> Position {
        let seconds = location.seconds.isFinite ? max(0, location.seconds) : 0
        if let timeline {
            let elapsed = timeline.elapsed(at: location)
            return Position(done: elapsed / timeline.duration, file: location.file, value: seconds,
                            left: timeline.duration - elapsed)
        }
        let duration = trackDuration.isFinite && trackDuration > 0 ? trackDuration : 1
        let done = fileCount > 0 ? (Double(location.file) + seconds / duration) / Double(fileCount) : 0
        return Position(done: min(1, max(0, done)), file: location.file, value: seconds)
    }

    public func resume(_ mark: Position?) -> PlaybackLocation {
        guard let mark, mark.reset != true, fileCount > 0 else { return .init(file: 0, seconds: 0) }
        if let seconds = mark.value, seconds.isFinite, (0..<fileCount).contains(mark.file) {
            return .init(file: mark.file, seconds: max(0, seconds))
        }
        let fraction = mark.done.isFinite ? min(1, max(0, mark.done)) : 0
        if let timeline { return timeline.location(at: timeline.duration * fraction) }
        return .init(file: max(0, Int(ceil(fraction * Double(fileCount))) - 1), seconds: 0)
    }
}
