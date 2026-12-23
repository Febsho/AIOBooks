import AIOBooksKit
import Foundation
import Testing

@Test func sleepRecoveryAfterRestart() throws {
    let start = PlaybackLocation(file: 0, seconds: 42.5)
    let recovery = SleepRecovery(start: start, stop: .init(file: 1, seconds: 30))
    let saved = try JSONEncoder().encode(recovery)
    let restored = try JSONDecoder().decode(SleepRecovery.self, from: saved)
    let player = PlayerState(fileCount: 2, tracks: [AudioTrack(duration: 600), AudioTrack(duration: 120)])
    #expect(restored.target(in: player) == start)
    #expect(restored.target(in: player, minutesBack: 5) == .init(file: 0, seconds: 330))
    #expect(restored.target(in: player, minutesBack: 15) == .init(file: 0, seconds: 0))
    let partial = PlayerState(fileCount: 2)
    #expect(restored.target(in: partial, minutesBack: 5) == .init(file: 1, seconds: 0))
}
