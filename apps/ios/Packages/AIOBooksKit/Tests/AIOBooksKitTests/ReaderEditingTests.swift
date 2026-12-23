import CoreGraphics
import Foundation
import Testing

@testable import AIOBooksKit

@Test func boundedBubbleAndFallback() {
    let box = CGRect(x: 8, y: 8, width: 5, height: 5)
    func offset(_ x: Int, _ y: Int) -> Int { (y * 22 + x) * 4 }
    for closed in [true, false] {
        var pixels = [UInt8](repeating: 255, count: 22 * 22 * 4)
        for y in 0..<22 {
            for x in 0..<22 {
                let edge = closed && (x == 4 || x == 16 || y == 4 || y == 16)
                let i = offset(x, y)
                pixels[i] = edge ? 0 : 240
                pixels[i + 1] = edge ? 0 : 230
                pixels[i + 2] = edge ? 0 : 210
            }
        }
        pixels[offset(10, 10)] = 0
        pixels[offset(6, 6)] = 236
        pixels[offset(1, 1)] = 235
        let original = pixels
        PanelEditing.empty(&pixels, width: 22, boxes: [box, CGRect(x: -10, y: -2, width: 1, height: 1)])
        #expect(pixels[offset(10, 10)] == 240)
        #expect(pixels[offset(10, 10) + 2] == 210)
        #expect(pixels[offset(6, 6)] == (closed ? 240 : 236))
        #expect(pixels[offset(1, 1)] == 235)
        #expect(pixels[offset(4, 4)] == original[offset(4, 4)])
        #expect(original[offset(10, 10)] == 0)
    }
}

@Test func cropAndReadingDirection() {
    let panel = ComicPanel(x: 0.5, y: 0.25, width: 0.5, height: 0.5)
    #expect(panel.crop(width: 1200, height: 2000) == CGRect(x: 600, y: 500, width: 600, height: 1000))
    let lines = [
        CGRect(x: 10, y: 0, width: 20, height: 10),
        CGRect(x: 50, y: 2, width: 20, height: 10),
        CGRect(x: 0, y: 20, width: 20, height: 10),
    ]
    #expect(PanelEditing.ordered(lines, rtl: true) == [1, 0, 2])
    #expect(PanelEditing.ordered(lines, rtl: false) == [0, 1, 2])
}

@Test func readerHeadingsAndFolders() {
    var contents = ReaderContents()
    contents.comic(["10/a.jpg", "2/b.png", "2/a.jpg", "__MACOSX/foo.jpg", ".hidden.png"], count: 3)
    #expect(contents.starts == [0: "2", 2: "10"])
    contents.titles = ["an unexpected guest"]
    #expect(contents.heading("12\nAn unexpected guest\nBody") == "An unexpected guest")
    #expect(contents.heading("Chapter 4 — Rain") == "Chapter 4 — Rain")
    #expect(contents.heading("The chapter ends.") == nil)
}

@Test func compressedNavigationEntries() async throws {
    // Deflated ComicInfo and an EPUB with a nonstandard nav file name.
    let comic =
        "UEsDBBQAAAAIAPJzll07UPFwNwAAAEgAAAANAAAAQ29taWNJbmZvLnhtbLNxzs/NTPbMS8u3swlITE8thlAKnrlA0lbJUEnBKT8/OzexKNtWKbgkvyhXSd/ORh+qUh+hGQBQSwECFAMUAAAACADyc5ZdO1DxcDcAAABIAAAADQAAAAAAAAAAAAAAgAEAAAAAQ29taWNJbmZvLnhtbFBLBQYAAAAAAQABADsAAABiAAAAAAA="
    let book =
        "UEsDBBQAAAAIAPJzll3ybWdmPQAAAEEAAAAIAAAAYm9vay5vcGazKUhMzk5MT7WzySxJzVUoKMovSC0qyUwttlXKSyxTUsgoSk2zVUrOzytJzSsp1qvIKMnNUdK3s9GH6QMAUEsDBBQAAAAIAPJzll0qo2RcKQAAACkAAAAOAAAAY29udGVudHMueGh0bWyzyUsss7NJVMgoSk2zVSpILCrRq8goyc1RsgsuyS/KtdFPtLPRB6kBAFBLAQIUAxQAAAAIAPJzll3ybWdmPQAAAEEAAAAIAAAAAAAAAAAAAACAAQAAAABib29rLm9wZlBLAQIUAxQAAAAIAPJzll0qo2RcKQAAACkAAAAOAAAAAAAAAAAAAACAAWMAAABjb250ZW50cy54aHRtbFBLBQYAAAAAAgACAHIAAAC4AAAAAAA="
    for isComic in [true, false] {
        let zip = try #require(Data(base64Encoded: isComic ? comic : book))
        let contents = try await ReaderContents.archive(comic: isComic, count: 3) { range in
            if range.hasPrefix("-") { return zip }
            let ends = range.split(separator: "-").compactMap { Int($0) }
            return zip.subdata(in: ends[0]..<(ends[1] + 1))
        }
        if isComic {
            #expect(contents.starts[1] == "Storm")
        } else {
            #expect(contents.heading("Storm") == "Storm")
        }
    }
}
