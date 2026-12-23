import Testing
import AIOBooksKit

@Test func comicRowsAndDirection() {
    var image = [UInt8](repeating: 255, count: 40_000)
    for y in 10..<190 where !(90..<100).contains(y) {
        for x in 10..<190 where y >= 100 || !(80..<90).contains(x) {
            image[y * 200 + x] = 30
        }
    }
    let left = PanelDetector.panels(image, width: 200, height: 200, rtl: false)
    let right = PanelDetector.panels(image, width: 200, height: 200, rtl: true)
    #expect(left.map(\.x) == [0.05, 0.45, 0.05])
    #expect(right.map(\.x) == [0.45, 0.05, 0.05])
    #expect(right.map(\.y) == [0.05, 0.05, 0.5])
}

@Test func uncertainPanels() {
    for shade: UInt8 in [0, 255] {
        var image = [UInt8](repeating: shade, count: 10_000)
        #expect(PanelDetector.panels(image, width: 100, height: 100, rtl: false).isEmpty)
        for i in 500..<900 { image[i] = 255 }
        #expect(PanelDetector.panels(image, width: 100, height: 100, rtl: true).isEmpty)
    }
}

@Test func recapBoundaryAndBudget() {
    #expect(RecapSource.pages(through: 1) == [1, 0])
    #expect(RecapSource.pages(through: 80) == Array((57...80).reversed()))
    let chunks = RecapSource.chunks(newestFirst: ["end", String(repeating: "本", count: 7000), "old"])
    #expect(chunks.allSatisfy { $0.utf8.count <= 3000 })
    #expect(chunks.joined().hasSuffix("本\nend"))
    #expect(!chunks.joined().contains("old"))
}

@Test func panelsInsideAPageFrameWithTitleAndPageNumber() {
    let width = 300, height = 400
    var pixels = [UInt8](repeating: 240, count: width * height)
    func fill(_ x: Int, _ y: Int, _ w: Int, _ h: Int) {
        for row in y..<y + h { for column in x..<x + w { pixels[row * width + column] = 0 } }
    }
    func box(_ x: Int, _ y: Int, _ w: Int, _ h: Int) {
        fill(x, y, w, 2); fill(x, y + h - 2, w, 2); fill(x, y, 2, h); fill(x + w - 2, y, 2, h)
    }
    box(15, 15, 270, 370)
    fill(30, 25, 80, 8)
    for top in [50, 150, 250] { box(30, top, 240, 80) }
    fill(30, 365, 30, 6)
    let panels = PanelDetector.panels(pixels, width: width, height: height, rtl: false)
    #expect(panels.count == 3)
    #expect(panels.map(\.y) == panels.map(\.y).sorted())
}
