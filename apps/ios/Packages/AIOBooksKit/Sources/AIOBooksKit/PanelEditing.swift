import CoreGraphics
import Foundation

extension ComicPanel {
    public func crop(width w: Int, height h: Int) -> CGRect {
        CGRect(
            x: x * Double(w), y: y * Double(h), width: width * Double(w),
            height: height * Double(h)
        ).integral.intersection(CGRect(x: 0, y: 0, width: w, height: h))
    }
}

public enum PanelEditing {
    /// Top-down RGBA bytes, with OCR rectangles in pixel coordinates.
    public static func empty(_ rgba: inout [UInt8], width w: Int, boxes: [CGRect]) {
        guard w > 0, w <= rgba.count / 4, rgba.count % (4 * w) == 0 else { return }
        let h = rgba.count / (4 * w)
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        for rect in boxes.prefix(200) {
            let box = rect.integral.intersection(bounds)
            guard !box.isEmpty, box.width * box.height <= 2_000_000 else { continue }
            let l = Int(box.minX)
            let r = Int(box.maxX)
            let t = Int(box.minY)
            let b = Int(box.maxY)
            var samples = [Int]()
            for x in l..<r {
                samples.append(t * w + x)
                samples.append((b - 1) * w + x)
            }
            for y in t..<b {
                samples.append(y * w + l)
                samples.append(y * w + r - 1)
            }
            func brightness(_ i: Int) -> Int {
                Int(rgba[4 * i]) + Int(rgba[4 * i + 1]) + Int(rgba[4 * i + 2])
            }
            samples.sort { brightness($0) < brightness($1) }
            let seed = samples[samples.count * 2 / 3]
            let color = Array(rgba[4 * seed...4 * seed + 3])
            func light(_ i: Int) -> Bool {
                (0..<3).allSatisfy { abs(Int(rgba[4 * i + $0]) - Int(color[$0])) <= 28 }
            }
            // Stage the connected background. Discard the whole flood if it reaches
            // the image edge, the local search fence or the area budget.
            let pad = min(256, Int(min(box.width, box.height)) * 4)
            let fence = box.insetBy(dx: -CGFloat(pad), dy: -CGFloat(pad)).intersection(bounds)
            let limit = min(350_000, Int(box.width * box.height) * 24)
            var queue = [seed]
            var seen: Set<Int> = [seed]
            var closed = brightness(seed) >= 540
            var head = 0
            while closed && head < queue.count {
                let i = queue[head]
                let x = i % w
                let y = i / w
                head += 1
                guard x > Int(fence.minX), x + 1 < Int(fence.maxX),
                    y > Int(fence.minY), y + 1 < Int(fence.maxY), queue.count < limit
                else {
                    closed = false
                    break
                }
                for j in [i - 1, i + 1, i - w, i + w] where light(j) && seen.insert(j).inserted {
                    queue.append(j)
                }
            }
            func paint(_ i: Int) {
                for c in 0..<4 { rgba[4 * i + c] = color[c] }
            }
            if closed {
                for i in queue { paint(i) }
            }
            // Only OCR boxes may overwrite dark ink, even inside a closed region.
            for y in t..<b {
                for x in l..<r { paint(y * w + x) }
            }
        }
    }

    /// Group lines by row before sorting horizontally, avoiding a non-transitive comparator.
    public static func ordered(_ boxes: [CGRect], rtl: Bool) -> [Int] {
        var rest = boxes.indices.sorted { boxes[$0].minY < boxes[$1].minY }
        var result = [Int]()
        while let first = rest.first {
            let row = rest.prefix { boxes[$0].minY <= boxes[first].midY }
            result += row.sorted { rtl ? boxes[$0].midX > boxes[$1].midX : boxes[$0].midX < boxes[$1].midX }
            rest.removeFirst(row.count)
        }
        return result
    }
}
