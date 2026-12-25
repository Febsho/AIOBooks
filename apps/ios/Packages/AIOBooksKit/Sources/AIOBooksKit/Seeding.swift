import Foundation

public struct Torrent: Decodable, Identifiable, Sendable {
  public let hash: String
  public let name: String
  public let state: String
  public let progress: Double
  public let upspeed: Int64
  public let completionOn: Int64
  public let seedingTime: Int64

  public var id: String { hash }
  public var done: Bool { completionOn > 0 }
  public var paused: Bool { state == "stoppedDL" || state == "stoppedUP" }
  public var stateName: String {
    switch state {
    case "downloading", "forcedDL": "Downloading"
    case "metaDL": "Reading metadata"
    case "stalledDL": "Waiting for seeders"
    case "uploading", "forcedUP": "Uploading"
    case "stalledUP": "Seeding · nobody is downloading"
    case "stoppedDL", "stoppedUP": "Paused"
    case "queuedDL", "queuedUP": "Queued"
    case "checkingDL", "checkingUP": "Checking"
    case "moving": "Moving"
    case "error": "Error"
    case "missingFiles": "Files are missing"
    default: state
    }
  }

  enum CodingKeys: String, CodingKey {
    case hash, name, state, progress, upspeed
    case completionOn = "completion_on"
    case seedingTime = "seeding_time"
  }
}

private struct TorrentList: Decodable { let torrents: [Torrent] }
private struct SeedResult: Decodable { let ok: Bool }

extension AIOBooksClient {
  public func torrents() async throws -> [Torrent] {
    let list: TorrentList = try await post("/seed", ["action": .string("list")])
    return list.torrents
  }

  /// `action` is pause, resume or delete.
  public func torrentAction(_ action: String, hash: String) async throws {
    let _: SeedResult = try await post("/seed", ["action": .string(action), "hash": .string(hash)])
  }

  public func addMagnet(_ link: String) async throws {
    let _: SeedResult = try await post("/seed", ["action": .string("add-magnet"), "url": .string(link)])
  }
}
