import Foundation
import Testing
@testable import AIOBooksKit

@Test func sourcedNumbersOnly() throws {
    let rows = [("Third", "3", "Q7725634"), ("First", "1", "Q7725634"),
                ("Unnumbered", "", "Q7725634"), ("TV", "2", "Q21191270"),
                ("Issue #12", "", "Q140727568"), ("Issue #2", "", "Q140727568")]
    let bindings = rows.map { title, number, type in
        ["series": "id", "seriesLabel": "Series", "type": type, "workLabel": title, "number": number]
            .mapValues { ["value": $0] }
    }
    let data = try JSONSerialization.data(withJSONObject: ["results": ["bindings": bindings]])
    let books = try ReadingOrder.wiki(data, comic: false)
    #expect(books.first?.works.map(\.title) == ["First", "Third"])
    let issues = try ReadingOrder.wiki(data, comic: true)
    #expect(issues.first?.works.compactMap(\.number) == [2, 12])
}

@Test func directMangaRelations() throws {
    let data = Data("""
    {"data":{"Media":{"title":{"english":"Main","native":null},"relations":{"edges":[
      {"relationType":"SEQUEL","node":{"format":"MANGA","title":{"romaji":"Next"}}},
      {"relationType":"PREQUEL","node":{"format":"TV","title":{"english":"Show"}}},
      {"relationType":"SPIN_OFF","node":{"format":"MANGA","title":{"english":"Other"}}}
    ]}}}}
    """.utf8)
    let groups = try ReadingOrder.manga(data, name: "main")
    #expect(groups.map(\.name) == ["Selected manga", "Sequels", "Spin-offs"])
    #expect(try ReadingOrder.manga(data, name: "Different").isEmpty)
}
