import Foundation
import Testing
@testable import AIOBooksKit

private let now: Int64 = 1_800_000_000_000
private let day: Int64 = 86_400_000

private func matches(_ field: String, _ value: String, _ item: LibraryItem, status: CollectionRule.Status = .new,
                     opened: Int64 = 0, versions: Int = 1) -> Bool {
    CollectionRule(conditions: [.init(field, value)])
        .matches(item, .init(status: status, opened: opened, versions: versions, now: now))
}

@Test func collectionRulesCompareWithoutCaseAndAccents() {
    let item = LibraryItem(id: "1", title: "Pokémon Adventures", author: "Hidenori Kusaka", kind: .manga,
                           added: (now - 3 * day) / 1000,
                           facets: ["genres": "Shōnen, Fantasy", "series": "Red", "publisher": "VIZ Media"], language: "en")
    #expect(matches("title", "POKEMON", item))
    #expect(matches("text", "batman, viz", item))
    #expect(matches("genre", "romance, fantasy", item))
    #expect(matches("series", "red", item))
    #expect(matches("publisher", "viz", item))
    #expect(matches("author", "kusaka", item))
    #expect(matches("kind", "comic,manga", item))
    #expect(matches("language", "EN", item))
    #expect(!matches("title", "viz", item))
    #expect(!matches("title", " , ", item))
    #expect(!matches("mood", "red", item))
}

@Test func collectionRulesKnowTimeStatusAndVersions() {
    let fresh = LibraryItem(id: "1", title: "A", kind: .audio, added: (now - 3 * day) / 1000)
    let old = LibraryItem(id: "2", title: "B", kind: .audio, added: now - 40 * day)
    #expect(matches("addedDays", "30", fresh))
    #expect(!matches("addedDays", "30", old))
    #expect(matches("addedDays", "45", old))
    #expect(!matches("addedDays", "soon", fresh))
    #expect(matches("status", "new", fresh))
    #expect(matches("status", "finished", fresh, status: .finished))
    #expect(matches("idleDays", "30", old, status: .started, opened: now - 31 * day))
    #expect(!matches("idleDays", "30", old, status: .started, opened: now - 2 * day))
    #expect(!matches("idleDays", "30", old, status: .finished, opened: now - 31 * day))
    #expect(!matches("idleDays", "30", old))
    #expect(matches("versions", "2", old, versions: 2))
    #expect(!matches("versions", "2", old))
}

@Test func collectionRulesCombineConditions() {
    let item = LibraryItem(id: "1", title: "Batman", kind: .comic)
    let facts = CollectionRule.Facts(now: now)
    let conditions: [CollectionRule.Condition] = [.init("title", "batman"), .init("kind", "manga")]
    #expect(CollectionRule(match: "any", conditions: conditions).matches(item, facts))
    #expect(!CollectionRule(match: "all", conditions: conditions).matches(item, facts))
    #expect(!CollectionRule(match: "all", conditions: []).matches(item, facts))
    #expect(CollectionTemplate.all.count == 17)
    #expect(CollectionTemplate.all.first { $0.name == "DC" }?.rule.matches(item, facts) == true)
}

@Test func collectionsKeepUnknownKeysAndNumberValues() throws {
    let wire = #"{"name":"Mine","items":["a"],"created":5,"color":"red","rule":{"match":"all","conditions":[{"field":"addedDays","value":30}]}}"#
    var collection = try JSONDecoder().decode(BookCollection.self, from: Data(wire.utf8))
    #expect(collection.rule == CollectionRule(match: "all", conditions: [.init("addedDays", "30")]))
    collection.name = "Ours"
    let saved = try JSONDecoder().decode(JSONObject.self, from: JSONEncoder().encode(collection))
    #expect(saved["color"] == .string("red"))
    #expect(saved["name"] == .string("Ours"))
    #expect(try JSONDecoder().decode(BookCollection.self, from: JSONEncoder().encode(collection)).rule == collection.rule)
    collection.rule = nil
    #expect(try JSONDecoder().decode(JSONObject.self, from: JSONEncoder().encode(collection))["rule"] == nil)
}

@Test func versionsAreGroupedByKindTitleAndAuthor() throws {
    let library = [
        LibraryItem(id: "a", title: "Dune", author: "Frank Herbert", kind: .audio, added: 1_700_000_000),
        LibraryItem(id: "b", title: "Dune", author: "Frank Herbert", kind: .ebook),
        LibraryItem(id: "c", title: " DUNE ", author: "frank  herbert", kind: .audio, added: 1_700_000_100_000),
        LibraryItem(id: "d", kind: .comic), LibraryItem(id: "e", kind: .comic),
    ]
    let works = LibraryWork.group(library)
    #expect(works.map { $0.versions.map(\.id) } == [["a", "c"], ["b"], ["d"], ["e"]])
    let dune = try #require(works.first)
    #expect(dune.key == "audio|dune|frank herbert")
    #expect(dune.current(chosen: nil, positions: [:])?.id == "c")
    #expect(dune.current(chosen: nil, positions: ["a": Position(at: 9)])?.id == "a")
    #expect(dune.current(chosen: nil, positions: ["a": Position(at: 9, reset: true)])?.id == "c")
    #expect(dune.current(chosen: "a", positions: ["c": Position(at: 9)])?.id == "a")
    #expect(dune.current(chosen: "a", positions: [:]) { $0.id == "c" }?.id == "c")
    #expect(dune.current(chosen: "gone", positions: [:])?.id == "c")
}

@Test func libraryItemsCarryTheirVersionLabel() throws {
    let wire = #"{"id":"a","title":"Dune","kind":"audio","added":1700000000000,"version":"M4B · Ray Porter · 512 MB"}"#
    let item = try JSONDecoder().decode(LibraryItem.self, from: Data(wire.utf8))
    #expect(item.version == "M4B · Ray Porter · 512 MB")
    #expect(item.addedAt == 1_700_000_000_000)
    #expect(try JSONDecoder().decode(LibraryItem.self, from: Data(#"{"id":"a"}"#.utf8)).version == nil)
}

@Test func relatedTitlesSkipWhatCannotBeRead() throws {
    let wire = """
    {"order":[{"name":"Reading order","works":[
        {"title":"Naruto","number":1,"label":"Main story","book":{"id":"anilist:1","kind":"manga","title":"Naruto"}},
        {"title":"Boruto","number":null,"label":"","book":null}, 7]},{"name":"Empty","works":[]}],
     "similar":[{"id":"x","kind":"manga","title":"Bleach"},{"title":3}],"source":"AniList"}
    """
    let related = try JSONDecoder().decode(RelatedTitles.self, from: Data(wire.utf8))
    #expect(related.order.count == 1)
    #expect(related.order[0].works.map(\.title) == ["Naruto", "Boruto"])
    #expect(related.order[0].works[0].number == 1)
    #expect(related.order[0].works[0].book?.id == "anilist:1")
    #expect(related.order[0].works[1].book == nil)
    #expect(related.similar.map(\.title) == ["Bleach"])
    #expect(related.source == "AniList")
    let empty = try JSONDecoder().decode(RelatedTitles.self, from: Data(#"{"order":[],"similar":[]}"#.utf8))
    #expect(empty.order.isEmpty && empty.similar.isEmpty)
}

@Test func authorPagesCarryAnOptionalPortrait() throws {
    let wire = #"{"name":"Kishimoto","books":[{"id":"1","kind":"manga","title":"Naruto","votes":5}],"about":{"image":"https://x/y.jpg","description":"Mangaka","url":null}}"#
    let author = try JSONDecoder().decode(AuthorCatalog.self, from: Data(wire.utf8))
    #expect(author.books.first?.book.title == "Naruto")
    #expect(author.about?.description == "Mangaka")
    #expect(author.about?.url == "")
    #expect(try JSONDecoder().decode(AuthorCatalog.self, from: Data(#"{"name":"A","books":[]}"#.utf8)).about == nil)
}

@Test func collectionRuleWordsBeginAtAWord() {
    let cases: [(text: String, term: String, found: Bool)] = [
        ("Nathaniel Hawthorne", "thor", false), ("Thor: God of Thunder", "thor", true),
        ("Midwest Tales", "idw", false), ("Spider Man", "spider-man", true),
        ("Love Stories", "love", true), ("BOOM! Studios", "boom", true),
        ("Thrillers", "thriller", true), ("Spaceship", "space", true), ("The Hulks", "hulk", true),
        ("Pokémon", "pokemon", true), ("Anything", " - ", false), ("Anything", "", false),
    ]
    for item in cases {
        #expect(CollectionRule.found(CollectionRule.words(item.term), in: CollectionRule.words(item.text)) == item.found,
                "\(item.term) in \(item.text)")
    }
}

@Test func rulesOfNewerClientsSurviveSaving() throws {
    func object(_ text: String) throws -> JSONObject { try JSONDecoder().decode(JSONObject.self, from: Data(text.utf8)) }
    func saved(_ collection: BookCollection) throws -> JSONObject { try JSONDecoder().decode(JSONObject.self, from: JSONEncoder().encode(collection)) }
    let wire = #"{"name":"A","items":[],"created":5,"rule":{"match":"all","limit":20,"conditions":[{"field":"addedDays","value":30,"negate":true},{"match":"any","conditions":[]},7]}}"#
    var collection = try JSONDecoder().decode(BookCollection.self, from: Data(wire.utf8))
    #expect(try saved(collection) == object(wire))
    #expect(collection.rule?.conditions.map(\.known) == [true, false, false])
    collection.rule?.conditions[0].value = "7"
    #expect(try saved(collection)["rule"] == object(wire.replacingOccurrences(of: "30", with: #""7""#))["rule"])

    // Not a rule this client knows: untouched until it is replaced.
    for rule in [#""recent""#, #"{"match":"any","conditions":{"field":"title"}}"#, #"{"match":3}"#] {
        let odd = #"{"name":"A","items":[],"created":5,"icon":4,"rule":\#(rule)}"#
        var collection = try JSONDecoder().decode(BookCollection.self, from: Data(odd.utf8))
        #expect(collection.rule == nil && collection.unreadableRule)
        #expect(try saved(collection) == object(odd))
        collection.rule = CollectionRule(conditions: [.init("title", "x")])
        #expect(try saved(collection)["rule"] == object(#"{"match":"any","conditions":[{"field":"title","value":"x"}]}"#).asValue)
    }
    // Extra keys do not make it another rule.
    let extra = try JSONDecoder().decode(CollectionRule.self, from: Data(#"{"match":"any","x":1,"conditions":[{"field":"title","value":"x","y":2}]}"#.utf8))
    #expect(extra == CollectionRule(conditions: [.init("title", "x")]))
}

private extension JSONObject { var asValue: JSONValue { .object(self) } }

@Test func collectionsKeepAWorkWhenOneVersionIsDeleted() {
    var collection = BookCollection(name: "A", items: ["x", "a", "y"], created: 1)
    let change1 = collection.replace("a", with: ["b", "c"])
    #expect(change1)
    #expect(collection.items == ["x", "b", "y"])
    collection.items = ["a", "c"]
    let change2 = collection.replace("a", with: ["b", "c"])
    #expect(change2)
    #expect(collection.items == ["c"])
    let change3 = collection.replace("c", with: [])
    #expect(!change3)
    let change4 = collection.replace("other", with: ["b"])
    #expect(!change4)
}

@Test func authorLinesNameTheSamePerson() {
    #expect(WorkKey.sameAuthor("Kentaro Miura", "Miura Kentarō"))
    #expect(WorkKey.sameAuthor("A. Writer, B. Artist", "b artist"))
    #expect(WorkKey.sameAuthor("Miura, Kentaro", "Kentaro Miura"))
    #expect(WorkKey.sameAuthor("", "Kentaro Miura"))
    #expect(!WorkKey.sameAuthor("Joe Hill", "Stephen King"))
}
