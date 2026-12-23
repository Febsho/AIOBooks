import Testing
import AIOBooksKit

@Test func conservativeFormatPairs() {
    let audio = LibraryItem(id: "a", title: "L'Été – 2", author: "JEAN  Noël", kind: .audio)
    let book = LibraryItem(id: "b", title: "L'ete 2", author: "Jean Noel", kind: .ebook)
    #expect(FormatHandoff.counterpart(of: audio, in: [book]) == book)
    #expect(FormatHandoff.counterpart(of: book, in: [audio]) == audio)
    #expect(FormatHandoff.counterpart(of: audio, in: [book, book]) == nil)
    for (title, author) in [("L'ete 3", book.author), (book.title, "Jean"), ("", ""), ("x", "Unknown Author")] {
        let item = LibraryItem(id: "c", title: title, author: author, kind: .ebook)
        #expect(FormatHandoff.counterpart(of: audio, in: [item]) == nil)
        #expect(FormatHandoff.uniqueItem(title: "", author: "", kind: .ebook, in: [item]) == nil)
    }
}

@Test func noisyPassages() async throws {
    let phrase = "the old man opened the door and looked out"
    let page = "Chapter Seven. \(phrase) across the river at the boats tied to the pier."
    let speech = "\(phrase) over the river at the little boats tied to the peer"
        .split(separator: " ").enumerated().map { (String($0.element), Double($0.offset)) }
    let hit = try await FormatHandoff.locate(speech, at: 7, pages: [1: phrase, 2: page])
    #expect(hit?.page == 2)
    #expect(try await FormatHandoff.locate(speech, at: 7, pages: [1: page, 2: page]) == nil)
    #expect(try await FormatHandoff.locate(speech, at: 7, pages: [1: "Chapter Seven. The boats sailed away."]) == nil)
    #expect(try await FormatHandoff.locate([("again again again again again again again again", 0)],
                                           at: 0, pages: [1: "again again again again again again again again"]) == nil)
}

@Test func handoffAcrossPageBoundary() async throws {
    let before = "a distant whistle sounded from the valley below us as we waited"
    let after = "suddenly two birds rose from the trees and vanished"
    let speech = (before + " " + after).split(separator: " ").enumerated()
        .map { (String($0.element), Double($0.offset)) }
    let pages = [4: before, 5: after]
    let hit = try #require(try await FormatHandoff.locate(speech, at: 15, pages: pages))
    #expect(hit.page == 5)
    #expect(hit.seconds == 12)
    #expect(hit.correction(to: 4, secondsPerPage: 60) < -60)
    #expect(hit.correction(to: 6, secondsPerPage: 60) > 0)
    #expect(try await FormatHandoff.locate(speech, at: 6, pages: pages)?.page == 4)
    #expect(try await FormatHandoff.locate(speech, at: 6, pages: [5: after]) == nil)
}
