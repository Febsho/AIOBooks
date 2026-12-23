import Foundation
import Testing
import AIOBooksKit

private let book = ClubTitle("Café — Noir", "A. Writer", .ebook)

@Test func clubMergeAndUnlock() throws {
    var mine = ClubNotes(), theirs = ClubNotes()
    try mine.add("Secret", progress: 0.42, label: "Page 42")
    let data = try mine.export(book: book, name: "Sam")
    let match = ClubTitle("CAFE noir", "a writer", .ebook)
    for _ in 0..<2 { try theirs.merge(data, for: match) }
    #expect(theirs.entries.count == 1)
    let entry = try #require(theirs.entries.first)
    #expect(!entry.visible(at: 0.419))
    #expect(entry.visible(at: 0.42))
    #expect(mine.entries.first?.visible(at: 0) == true)
    let forged = Data(String(decoding: data, as: UTF8.self)
        .replacingOccurrences(of: "Secret", with: "Edited").utf8)
    try mine.merge(forged, for: book)
    #expect(mine.entries.first?.note.text == "Secret")
    try theirs.add("Reply", progress: 0, label: "Page 1")
    try mine.merge(theirs.export(book: match, name: "Sam"), for: book)
    #expect(mine.entries.count == 2)
    theirs.delete(entry.id)
    #expect(theirs.entries.count == 1)
    #expect(throws: ClubError.mismatch) {
        try mine.merge(data, for: ClubTitle(book.title, book.author, .audio))
    }
    #expect(throws: ClubError.mismatch) {
        try mine.merge(data, for: ClubTitle(book.title, "Other", .ebook))
    }
}

@Test func clubValidation() throws {
    var notes = ClubNotes()
    for value in [Double.nan, -1, 1.01] {
        #expect(throws: ClubError.invalid) { try notes.add("A", progress: value, label: "1") }
    }
    try notes.add("A", progress: 1, label: "1")
    let data = try notes.export(book: book, name: "Sam")
    var file = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    var list = try #require(file["notes"] as? [[String: Any]])
    for (field, value) in [("progress", -1 as Any), ("text", String(repeating: "a", count: 501)), ("label", "")] {
        var bad = list[0]
        bad[field] = value
        file["notes"] = list + [bad]
        #expect(throws: ClubError.invalid) {
            try notes.merge(JSONSerialization.data(withJSONObject: file), for: book)
        }
    }
    list = Array(repeating: list[0], count: 101)
    file["notes"] = list
    #expect(throws: ClubError.invalid) { try notes.merge(JSONSerialization.data(withJSONObject: file), for: book) }
    #expect(throws: ClubError.large) { try notes.merge(Data(count: ClubNotes.byteLimit + 1), for: book) }
    #expect(notes.entries.count == 1)
}

@Test func clubProgressSurvivesRewindAndReload() throws {
    var progress = ClubProgress()
    let audio = ClubTitle(book.title, book.author, .audio)
    let advanced = progress.advance([(book, 0.1), (audio, 0.25), (book, 0.42)])
    #expect(advanced)
    let saved = try JSONEncoder().encode(progress)
    var restored = try JSONDecoder().decode(ClubProgress.self, from: saved)
    let changed = restored.advance([(book, 0.2), (book, .nan), (book, 1.5)])
    #expect(!changed)
    #expect(restored.furthest(ClubTitle("Cafe Noir", "A Writer", .ebook)) == 0.42)
    #expect(restored.furthest(audio) == 0.25)
}
