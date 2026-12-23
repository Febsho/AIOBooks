/// The two points stay fixed even if progress changes on another device.
public struct SleepRecovery: Codable, Sendable {
    private let start: Position
    private let stop: Position
    /// True when headphones paused playback instead of the app's sleep timer. Optional so older records decode.
    public private(set) var automatic: Bool?

    public init(start: PlaybackLocation, stop: PlaybackLocation, automatic: Bool = false) {
        self.automatic = automatic ? true : nil
        self.start = Position(file: start.file, value: start.seconds)
        self.stop = Position(file: stop.file, value: stop.seconds)
    }

    public func target(in player: PlayerState, minutesBack: Int? = nil) -> PlaybackLocation {
        guard let minutesBack else { return player.resume(start) }
        let end = player.resume(stop)
        return player.seek(from: end, by: -Double(max(0, minutesBack)) * 60, trackDuration: end.seconds)
    }
}
