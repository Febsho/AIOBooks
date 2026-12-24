import AIOBooksKit
import SwiftUI
import Photos
import Vision

struct PanelPage: View {
  let leaves: [LibraryLeaf]
  var paper: LibraryPaper
  let size: CGSize
  let panel: ComicPanel?
  @Environment(\.reducedMotion) private var reduce

  var body: some View {
    var fit = paper
    fit.size = "Fit page"
    let image = leaves.first?.image?.size ?? size
    let ratio = min(size.width / max(1, image.width), size.height / max(1, image.height))
    let w = image.width * ratio, h = image.height * ratio
    let box = panel.map {
      CGRect(x: w * CGFloat($0.x), y: h * CGFloat($0.y),
        width: w * CGFloat($0.width), height: h * CGFloat($0.height))
    } ?? CGRect(x: 0, y: 0, width: w, height: h)
    let zoom = max(1, 0.96 * min(size.width / max(1, box.width), size.height / max(1, box.height)))
    return LibrarySpread(leaves: leaves, paper: fit, size: size)
      .scaleEffect(zoom)
      .offset(x: (w / 2 - box.midX) * zoom, y: (h / 2 - box.midY) * zoom)
      .mask {
        Rectangle().frame(width: box.width * zoom + 4, height: box.height * zoom + 4)
      }
      .animation(reduce ? nil : .smooth(duration: 0.32), value: panel)
  }

  @concurrent static func detect(_ image: UIImage, rtl: Bool) async -> [ComicPanel] {
    guard let source = image.cgImage else { return [] }
    let factor = min(1, 512 / Double(max(source.width, source.height)))
    let w = Int(Double(source.width) * factor), h = Int(Double(source.height) * factor)
    var pixels = [UInt8](repeating: 255, count: w * h)
    pixels.withUnsafeMutableBytes { bytes in
      guard let context = CGContext(data: bytes.baseAddress, width: w, height: h,
        bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
      context.interpolationQuality = .medium
      context.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    return PanelDetector.panels(pixels, width: w, height: h, rtl: rtl)
  }
}


enum ComicText {
  static func lines(_ image: CGImage) throws -> [(String, CGRect)] {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.recognitionLanguages = ["ja-JP", "en-US", "de-DE", "fr-FR", "es-ES", "it-IT"]
    request.automaticallyDetectsLanguage = true
    try VNImageRequestHandler(cgImage: image).perform([request])
    return (request.results ?? []).compactMap { observation in
      guard let hit = observation.topCandidates(1).first, hit.confidence > 0.3 else { return nil }
      var rect = VNImageRectForNormalizedRect(observation.boundingBox, image.width, image.height)
      rect.origin.y = CGFloat(image.height) - rect.maxY
      return (hit.string, rect)
    }
  }

  @concurrent static func read(_ image: UIImage, rtl: Bool) async throws -> String {
    guard let cg = image.cgImage else { throw ClientError.invalidResponse }
    let items = try lines(cg)
    let panels = await PanelPage.detect(image, rtl: rtl)
    let order = PanelEditing.ordered(items.map(\.1), rtl: rtl)
    var groups = Array(repeating: [String](), count: panels.count + 1)
    for i in order {
      let rect = items[i].1
      let group = panels.firstIndex {
        $0.crop(width: cg.width, height: cg.height).contains(CGPoint(x: rect.midX, y: rect.midY))
      } ?? panels.count
      groups[group].append(items[i].0)
    }
    return groups.flatMap { $0 }.joined(separator: "\n")
  }

  @concurrent static func empty(_ image: CGImage) async throws -> UIImage? {
    let boxes = try lines(image).map(\.1)
    guard !boxes.isEmpty else { return nil }
    let w = image.width, h = image.height
    guard w * h <= 32_000_000 else { throw ClientError.invalidResponse }
    var pixels = [UInt8](repeating: 0, count: w*h*4)
    let space = CGColorSpaceCreateDeviceRGB()
    let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    try pixels.withUnsafeMutableBytes { bytes in
      guard let context = CGContext(data: bytes.baseAddress, width: w, height: h,
        bitsPerComponent: 8, bytesPerRow: w*4, space: space, bitmapInfo: info)
      else { throw ClientError.invalidResponse }
      context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    try Task.checkCancellation()
    PanelEditing.empty(&pixels, width: w, boxes: boxes)
    guard let provider = CGDataProvider(data: Data(pixels) as CFData),
      let output = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32,
        bytesPerRow: w*4, space: space, bitmapInfo: CGBitmapInfo(rawValue: info),
        provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    else { throw ClientError.invalidResponse }
    return UIImage(cgImage: output)
  }
}

struct PanelExport: View {
  let reader: LibraryPages
  @Environment(\.dismiss) private var dismiss
  @State private var page: Int
  @State private var index: Int
  @State private var panels = [ComicPanel]()
  @State private var source: CGImage?
  @State private var empty = false
  @State private var allowsEmpty = false
  @State private var message = ""

  init(reader: LibraryPages) {
    self.reader = reader
    _page = State(initialValue: reader.page)
    _index = State(initialValue: reader.paper.guided ? reader.panelIndex : 0)
  }

  var body: some View {
    NavigationStack {
      VStack {
        if reader.visible.count > 1 {
          Picker("Page", selection: $page) {
            ForEach(reader.visible) { leaf in Text("Page \(leaf.id + 1)").tag(leaf.id) }
          }.pickerStyle(.segmented)
        }
        if let source {
          if !panels.isEmpty {
            Picker("Panel", selection: $index) {
              ForEach(panels.indices, id: \.self) { i in Text("Panel \(i+1)").tag(i) }
              Text("Full page").tag(-1)
            }
          }
          let box = panels.indices.contains(index) ? panels[index] : nil
          PanelPreview(source: source, panel: box, empty: $empty, allowsEmpty: allowsEmpty).id("\(page)/\(index)")
        } else if message.isEmpty { ProgressView("Preparing panel…") }
        else { Text(message) }
      }
      .padding()
      .navigationTitle("Save or share panel").navigationBarTitleDisplayMode(.inline)
      .toolbar { Button("Close", systemImage: "xmark") { dismiss() } }
      .onChange(of: reader.loading) { if reader.loading { dismiss() } }
      .task(id: page) {
        source = nil
        message = ""
        do {
          let full = try await reader.exportPage(page)
          let leaf = reader.visible.first(where: { $0.id == page })
          let art = reader.book.kind != .ebook || (leaf?.image != nil
            && (leaf?.text.split(whereSeparator: \.isWhitespace).count ?? 0) < 20)
          allowsEmpty = art
          if !art { empty = false }
          let found = if !art { [ComicPanel]() }
            else if reader.paper.guided && page == reader.page { reader.panels }
            else if let untoned = reader.visible.first(where: { $0.id == page })?.image {
            await PanelPage.detect(untoned, rtl: reader.paper.rtl)
          } else { [ComicPanel]() }
          try Task.checkCancellation()
          if !reader.paper.guided { index = -1 }
          panels = found
          source = full
        } catch { if !Task.isCancelled { message = "Couldn’t load the full page." } }
      }
    }
  }
}

private struct PanelPreview: View {
  let source: CGImage
  let panel: ComicPanel?
  @Binding var empty: Bool
  var allowsEmpty: Bool
  @State private var original: CGImage?
  @State private var edited: UIImage?
  @State private var message = ""
  @State private var sharing = false
  @State private var saving = false

  var body: some View {
    let image = empty ? edited : original.map { UIImage(cgImage: $0) }
    VStack(spacing: 16) {
      if let image {
        Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: .infinity)
      } else if message.isEmpty { ProgressView("Recognizing text…") }
      if !message.isEmpty { Text(message).font(.footnote) }
      if allowsEmpty { Toggle("Empty speech bubbles", isOn: $empty).disabled(saving) }
      if let image {
        HStack {
          Button("Save", systemImage: "square.and.arrow.down") {
            saving = true
            Task {
              defer { saving = false }
              guard Bundle.main.object(forInfoDictionaryKey: "NSPhotoLibraryAddUsageDescription") != nil else {
                message = "Choose Save Image in the share sheet."
                sharing = true
                return
              }
              guard await PHPhotoLibrary.requestAuthorization(for: .addOnly) == .authorized else {
                message = "Allow adding photos in Settings to save panels."
                return
              }
              do {
                try await PHPhotoLibrary.shared().performChanges {
                  PHAssetChangeRequest.creationRequestForAsset(from: image)
                }
                message = "Saved to Photos."
              } catch { message = "Couldn’t save to Photos." }
            }
          }
          Button("Share", systemImage: "square.and.arrow.up") { sharing = true }
            .sheet(isPresented: $sharing) { PanelShare(image: image).preferredColorScheme(.dark) }
          Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.image = image; message = "Copied." }
        }.buttonStyle(.bordered).disabled(saving)
      }
    }
    .task(id: empty) {
      message = ""
      if original == nil {
        original = panel.flatMap { source.cropping(to: $0.crop(width: source.width, height: source.height)) } ?? source
      }
      guard empty, edited == nil, let original else { return }
      do {
        let result = try await ComicText.empty(original)
        try Task.checkCancellation()
        edited = result
        if result == nil { message = "No text recognized. Turn off the toggle to use the original." }
      } catch { if !Task.isCancelled { message = "Couldn’t remove the text." } }
    }
  }
}

private struct PanelShare: UIViewControllerRepresentable {
  let image: UIImage
  func makeUIViewController(context: Context) -> UIActivityViewController {
    UIActivityViewController(activityItems: [image], applicationActivities: nil)
  }
  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
