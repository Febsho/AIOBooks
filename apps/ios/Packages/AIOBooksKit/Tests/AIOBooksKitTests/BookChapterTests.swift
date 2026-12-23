import Foundation
import Testing
import AIOBooksKit

@Test func matchingAudioEditions() throws {
    let json = Data(#"""
    {"products":[
      {"asin":"B000000001","title":"Élan!","authors":[{"name":"J. Doe"}],"runtime_length_min":98},
      {"asin":"B000000002","language":"english","title":"Elan","authors":[{"name":"J Doe"}],"runtime_length_min":100},
      {"asin":"B000000003","title":"Elan II","authors":[{"name":"J Doe"}],"runtime_length_min":100},
      {"asin":"B000000004","title":"Elan","authors":[{"name":"Jane Doe"}],"runtime_length_min":100},
      {"asin":"B000000005","title":"Elan","authors":[{"name":"J Doe"}],"runtime_length_min":104},
      {"asin":"../badpath","title":"Elan","authors":[{"name":"J Doe"}],"runtime_length_min":100}
    ]}
    """#.utf8)
    let ids = try BookChapters.candidates(json, title: "ELAN", author: "j doe", duration: 6000)
    #expect(ids == ["B000000002", "B000000001"])
    let german = try BookChapters.candidates(json, title: "Elan", author: "J Doe", duration: 6000, language: "de-DE")
    #expect(german == ["B000000001"])
    #expect(!BookChapters.searchable(title: "Elan", author: " "))
}

@Test func onlineAudioOffsets() throws {
    let json = #"{"runtimeLengthMs":20000000,"brandIntroDurationMs":5000,"chapters":[{"title":"A","startOffsetMs":0,"lengthMs":9995000},{"title":"B","startOffsetMs":9995000,"lengthMs":10000000}]}"#
    let result = try #require(try BookChapters.parse(Data(json.utf8), duration: 20200))
    #expect(result.cuts.map(\.start) == [5.05, 10100])
    #expect(try BookChapters.parse(Data(json.utf8), duration: 19600) == nil)
    for invalid in ["0", "-1", "123", "20000000"] {
        let changed = json.replacingOccurrences(of: "9995000,\"length", with: invalid + ",\"length")
        #expect(try BookChapters.parse(Data(changed.utf8), duration: 20000) == nil)
    }
    #expect(try BookChapters.parse(Data(count: BookChapters.byteLimit + 1), duration: 20000) == nil)
}

@Test func chaptersAcrossFiles() throws {
    let tracks = [AudioTrack(duration: 100), AudioTrack(duration: 60)]
    var state = PlayerState(fileCount: 2, tracks: tracks)
    #expect(BookChapters.embedded(tracks) == nil)
    let markers = tracks.map { AudioTrack(duration: $0.duration, chapters: [.init(title: "Track")]) }
    #expect(BookChapters.embedded(markers.map(BookChapters.mediaTrack)) == nil)
    #expect(BookChapters.embedded(markers)?.count == 2)
    #expect(state.section(1)?.start == 100)
    state.setChapters([.init(), .init(start: 70), .init(start: 130)])
    #expect(state.section(1)?.duration == 60)
    #expect(state.scrub(section: 1, seconds: 40) == PlaybackLocation(file: 1, seconds: 10))
    #expect(state.section(2)?.location == PlaybackLocation(file: 1, seconds: 30))
    #expect(state.timeline?.chapterIndex(at: .init(file: 1, seconds: 0)) == 1)
    let embedded = BookChapters.embedded([tracks[0], .init(duration: 60, chapters: [.init(), .init(start: 20)])])
    #expect(embedded?.map(\.start) == [0, 100, 120])
    #expect(BookChapters.embedded([.init(duration: 60, chapters: [.init(start: 20), .init()])]) == nil)
}

@Test func audibleStoresAndContributors() throws {
    let json = Data(#"""
    {"products":[{"asin":"B00NWCPRBU","title":"Der Marsianer","subtitle":"Roman","language":"german",
    "authors":[{"name":"Andy Weir"},{"name":"Jürgen Langowski — Translator"}],
    "narrators":[{"name":"Richard Barenberg"}],"runtime_length_min":756}]}
    """#.utf8)
    let editions = try BookChapters.editions(json, store: .de)
    let edition = try #require(editions.first)
    #expect(edition.store.region == "de")
    #expect(BookChapters.Store.com.region == "us")
    #expect(edition.authors == ["Andy Weir"])
    #expect(edition.narrator == "Richard Barenberg")
    #expect(edition.subtitle == "Roman")
    for suffix in [" (Unabridged)", " ungekürzt", " [MP3]", " (Space, Band 1)", " - Roman", ": Roman", ", Band 1"] {
        let matches = BookChapters.matches(editions, title: "Der Marsianer" + suffix,
                                           author: "Weir, Andy & Guest", duration: 45_393, language: "de")
        #expect(matches.first?.asin == "B00NWCPRBU")
    }
    for author in ["Jürgen Langowski", "Weir", "Andy Weirson"] {
        #expect(BookChapters.matches(editions, title: edition.title, author: author,
                                     duration: edition.duration, language: nil).isEmpty)
    }
    let wrong = Data(#"{"asin":"B00NWCPRBU","region":"us","runtimeLengthMs":600000,"chapters":[{"title":"A","startOffsetMs":0,"lengthMs":300000},{"title":"B","startOffsetMs":300000,"lengthMs":300000}]}"#.utf8)
    #expect(try BookChapters.parse(wrong, duration: 600, edition: edition, manual: true) == nil)
}

@Test func manualOffsetsAndTolerance() throws {
    let data = Data(#"""
    {"runtimeLengthMs":1200000,"chapters":[
      {"title":"A","startOffsetMs":0,"lengthMs":400000},
      {"title":"B","startOffsetMs":400000,"lengthMs":400000},
      {"title":"C","startOffsetMs":800000,"lengthMs":400000}]}
    """#.utf8)
    #expect(BookChapters.tolerance(20000) == 400)
    #expect(try BookChapters.parse(data, duration: 1020)?.cuts.map(\.start) == [0, 340, 680])
    #expect(try BookChapters.parse(data, duration: 1019) == nil)
    #expect(try BookChapters.parse(data, duration: 800, manual: true)?.cuts.map(\.start) == [0, 400])
    #expect(try BookChapters.parse(data, duration: 1500, manual: true)?.cuts.map(\.start) == [0, 400, 800])
    #expect(try BookChapters.parse(data, duration: 400, manual: true) == nil)
}
