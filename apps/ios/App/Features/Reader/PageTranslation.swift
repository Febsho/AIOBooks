import AIOBooksKit
import NaturalLanguage
import SwiftUI
import Translation

/// Finds the speech bubbles on a page and letters their translation back into them.
enum PageTranslation {
  struct Bubble: Sendable {
    var text: String
    var box: CGRect
    var lines: [CGRect]
  }

  static let languages = ["de", "en", "fr", "es", "it", "pt", "nl", "pl", "tr", "ja"]

  static func source(of text: String) -> Locale.Language? {
    NLLanguageRecognizer.dominantLanguage(for: text).map { Locale.Language(identifier: $0.rawValue) }
  }

  /// Lines that sit closely below one another belong to the same bubble.
  @concurrent static func bubbles(_ image: CGImage) async throws -> [Bubble] {
    var result: [Bubble] = []
    for (text, rect) in try ComicText.lines(image).sorted(by: { $0.1.minY < $1.1.minY }) {
      let found = result.firstIndex { bubble in
        guard let last = bubble.lines.last else { return false }
        let height = min(last.height, rect.height)
        let overlap = min(last.maxX, rect.maxX) - max(last.minX, rect.minX)
        return rect.minY - last.maxY < height * 0.9 && rect.minY > last.minY
          && overlap > min(last.width, rect.width) * 0.3
      }
      if let found {
        let joined = result[found].text
        result[found].text = joined.hasSuffix("-") ? joined.dropLast() + text : joined + " " + text
        result[found].box = result[found].box.union(rect)
        result[found].lines.append(rect)
      } else {
        result.append(Bubble(text: text, box: rect, lines: [rect]))
      }
    }
    // Comic lettering is mostly capitals, which translates badly. Page numbers and noise are skipped.
    return result.filter { $0.text.filter(\.isLetter).count > 1 }.map {
      var bubble = $0
      if bubble.text == bubble.text.uppercased() {
        let lower = bubble.text.lowercased()
        bubble.text = (lower.prefix(1).uppercased() + lower.dropFirst())
          .replacingOccurrences(of: #"\bi\b"#, with: "I", options: .regularExpression)
      }
      return bubble
    }
  }

  @concurrent static func letter(_ image: CGImage, _ bubbles: [Bubble], into language: String) async -> UIImage? {
    let w = image.width, h = image.height
    guard w * h <= 32_000_000 else { return nil }
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    let space = CGColorSpaceCreateDeviceRGB()
    let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    let drawn = pixels.withUnsafeMutableBytes { bytes in
      guard let context = CGContext(data: bytes.baseAddress, width: w, height: h,
        bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: info)
      else { return false }
      context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
      return true
    }
    guard drawn else { return nil }
    PanelEditing.empty(&pixels, width: w, boxes: bubbles.flatMap(\.lines).map { $0.insetBy(dx: -2, dy: -2) })
    guard let provider = CGDataProvider(data: Data(pixels) as CFData),
      let cleaned = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
        bytesPerRow: w * 4, space: space, bitmapInfo: CGBitmapInfo(rawValue: info),
        provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    else { return nil }
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: format).image { _ in
      UIImage(cgImage: cleaned).draw(at: .zero)
      for bubble in bubbles {
        let line = bubble.lines.map(\.height).reduce(0, +) / CGFloat(bubble.lines.count)
        // A little room beyond the old lettering: translations usually run longer.
        let area = bubble.box.insetBy(dx: -bubble.box.width * 0.06, dy: -line * 0.65)
        let x = min(w - 1, max(0, Int(bubble.lines[0].minX) - 2))
        let y = min(h - 1, max(0, Int(bubble.lines[0].minY) - 2))
        let i = (y * w + x) * 4
        let dark = Int(pixels[i]) + Int(pixels[i + 1]) + Int(pixels[i + 2]) < 360
        draw(bubble.text, in: area, size: line * 0.95, color: dark ? .white : .black, language: language)
      }
    }
  }

  private static func draw(_ text: String, in area: CGRect, size: CGFloat, color: UIColor, language: String) {
    let style = NSMutableParagraphStyle()
    style.alignment = .center
    style.hyphenationFactor = 1
    var font = max(7, size)
    var value: NSAttributedString
    var height: CGFloat
    repeat {
      let base = UIFont.systemFont(ofSize: font, weight: .semibold)
      let rounded = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: font) }
      value = NSAttributedString(string: text, attributes: [
        .font: rounded ?? base, .foregroundColor: color, .paragraphStyle: style,
        .languageIdentifier: language,
      ])
      height = value.boundingRect(with: CGSize(width: area.width, height: .greatestFiniteMagnitude),
        options: .usesLineFragmentOrigin, context: nil).height
      font -= 1
    } while height > area.height && font >= 7
    value.draw(with: CGRect(x: area.minX, y: area.midY - height / 2, width: area.width, height: height),
      options: .usesLineFragmentOrigin, context: nil)
  }

  static func translate(_ texts: [String], with session: TranslationSession) async throws -> [String] {
    let requests = texts.enumerated().map {
      TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset))
    }
    var result = texts
    for response in try await session.translations(from: requests) {
      if let index = response.clientIdentifier.flatMap(Int.init) { result[index] = response.targetText }
    }
    return result
  }
}

/// Translates whatever pages are on screen while the reader option is on.
struct ReaderTranslation: ViewModifier {
  let reader: LibraryPages
  @State private var configuration: TranslationSession.Configuration?

  private struct Request: Equatable {
    let page: RecapKey
    let target: String
    let enabled: Bool
    let loading: Bool
  }

  private var request: Request {
    Request(page: reader.recapKey, target: reader.paper.targetLanguage,
            enabled: reader.paper.translating, loading: reader.loading)
  }

  func body(content: Content) -> some View {
    let current = request
    return content
      .task(id: current) { await prepare(current) }
      .translationTask(configuration) { offered in
        // The session is only used inside this closure, one request at a time.
        nonisolated(unsafe) let session = offered
        guard request == current, current.enabled, !current.loading else { return }
        do {
          let target = current.target
          for leaf in reader.untranslated {
            if let image = leaf.image?.cgImage {
              let bubbles = try await PageTranslation.bubbles(image)
              let texts = try await PageTranslation.translate(bubbles.map(\.text), with: session)
              let translated = zip(bubbles, texts).map { bubble, text in
                var copy = bubble
                copy.text = text
                return copy
              }
              let page = await PageTranslation.letter(image, translated, into: target)
              guard request == current, !Task.isCancelled else { return }
              reader.store(LibraryLeaf(id: leaf.id, image: page ?? leaf.image, text: texts.joined(separator: "\n")),
                of: leaf, into: target)
            } else {
              let parts = leaf.text.components(separatedBy: "\n")
              let filled = parts.indices.filter { !parts[$0].trimmingCharacters(in: .whitespaces).isEmpty }
              let texts = try await PageTranslation.translate(filled.map { parts[$0] }, with: session)
              var result = parts
              for (index, text) in zip(filled, texts) { result[index] = text }
              guard request == current, !Task.isCancelled else { return }
              reader.store(LibraryLeaf(id: leaf.id, image: nil, text: result.joined(separator: "\n")),
                of: leaf, into: target)
            }
          }
          if request == current, !Task.isCancelled { reader.translationEnded(nil) }
        } catch {
          if request == current, !Task.isCancelled { reader.translationEnded("This page couldn’t be translated.") }
        }
      }
  }

  private func prepare(_ current: Request) async {
    guard current.enabled, !current.loading, !reader.untranslated.isEmpty else {
      configuration = nil
      return
    }
    var sample = ""
    for leaf in reader.untranslated {
      if let image = leaf.image?.cgImage {
        sample += ((try? await PageTranslation.bubbles(image)) ?? []).map(\.text).joined(separator: " ")
      } else {
        sample += leaf.text
      }
    }
    guard request == current, !Task.isCancelled else { return }
    guard let source = PageTranslation.source(of: String(sample.prefix(2000))) else {
      configuration = nil
      reader.translationEnded("No text found on this page.")
      return
    }
    let target = Locale.Language(identifier: reader.paper.targetLanguage)
    guard source.languageCode != target.languageCode else {
      configuration = nil
      reader.translationEnded("This page is already in that language.")
      return
    }
    reader.translationStarted()
    if configuration?.source == source, configuration?.target == target {
      configuration?.invalidate()
    } else {
      configuration = TranslationSession.Configuration(source: source, target: target)
    }
  }
}
