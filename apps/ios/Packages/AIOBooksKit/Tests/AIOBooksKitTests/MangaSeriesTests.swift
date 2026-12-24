import Foundation
import Testing
@testable import AIOBooksKit

@Test func mangaSeriesKeepsPhysicalIDsAndOfflineState() throws {
    let response = try JSONDecoder().decode(LibraryResponse.self, from: Data("""
    {"items":[
      {"id":"c10","kind":"manga","chapter":{"id":"series-a","title":"Trail","author":"Mira","number":"10"}},
      {"id":"c2","kind":"manga","chapter":{"id":"series-a","title":"Trail","author":"Mira","number":"2"}},
      {"id":"c1","kind":"manga","chapter":{"id":"series-a","title":"Trail","author":"Mira","number":"1"}},
      {"id":"novel","kind":"ebook"}],
     "series":[{"id":"series-a","title":"Trail","author":"Mira","cover":"/library/series/series-a/cover","chapters":["c1","c2","c10"]}]}
    """.utf8))
    let decimal = LibraryItem(id: "c2.5", title: "Trail · Chapter 2.5", kind: .manga,
                              chapter: MangaChapter(id: "series-a", title: "Trail", author: "Mira",
                                                    number: "2.5", volume: nil, label: nil))
    let items = response.items + [decimal]
    let folders = MangaSeries.folders(in: items, summaries: response.series)
    #expect(folders.count == 1)
    let folder = try #require(folders.first)
    #expect(folder.chapters == ["c1", "c2", "c2.5", "c10"])
    #expect(!folder.chapters.contains("novel"))
    #expect(MangaSeries.gaps(in: items, known: ["2.5", "10.5"]) == ["3", "4", "5", "6", "7", "8", "9", "10.5"])
    let positions = [
        "c1": Position(at: 100, done: 1, fileDone: false),
        "c2": Position(at: 400, done: 1, reset: true),
        "c10": Position(at: 300, done: 0.4)
    ]
    #expect(folder.continuation(positions: positions, available: Set(folder.chapters)) == "c10")
    #expect(folder.continuation(positions: positions, available: ["c1", "c2", "c2.5"]) == "c2")
    #expect(folder.continuation(positions: positions, available: ["c1"]) == nil)

    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let account = root.appending(path: "original")
    var offline = try OfflineLibrary(account: account)
    try offline.update(items, series: folders)
    try offline.cacheGaps(["10.5"], for: folder.id)
    try offline.queueChapterCover(.init(file: 0, page: 4), for: "c2")
    let restored = try OfflineLibrary(account: account)
    #expect(restored.items == items)
    #expect(restored.series == folders)
    #expect(restored.gaps(for: folder.id) == ["10.5"])
    #expect(restored.pendingChapterCovers["c2"] == .init(file: 0, page: 4))
    let other = try OfflineLibrary(account: root.appending(path: "other"))
    #expect(other.items.isEmpty && other.series.isEmpty && other.pendingChapterCovers.isEmpty)
}
