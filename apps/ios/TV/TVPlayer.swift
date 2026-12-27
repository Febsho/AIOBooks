import AIOBooksKit
import SwiftUI

struct TVPlayerView: View {
  let item: LibraryItem
  @Environment(TVStore.self) private var store
  @Environment(TVPlayback.self) private var playback
  @AppStorage("aio.tv.player") private var chosen = "classic"
  @State private var backdrop: UIImage?
  @FocusState private var onPlay: Bool

  private var design: PlayerDesign { PlayerDesign(rawValue: chosen) ?? .classic }

  var body: some View {
    let p = playback
    HStack(spacing: 100) {
      PlayerArtwork(item: item, design: design, playing: p.playing, width: design == .cassette ? 640 : 520)
        .shadow(color: .black.opacity(0.5), radius: 30, y: 18)
      VStack(alignment: .leading, spacing: 30) {
        VStack(alignment: .leading, spacing: 8) {
          Text(item.title).font(.title2.bold()).lineLimit(2)
          Text(item.author).font(.title3).foregroundStyle(.secondary)
          Text(p.chapterTitle).font(.headline).lineLimit(1)
        }
        VStack(spacing: 8) {
          ProgressView(value: p.length > 0 ? min(1, max(0, p.elapsed / p.length)) : 0)
            .tint(design == .spotify ? .green : .white)
          HStack {
            Text(clock(p.elapsed))
            Spacer()
            Text("−" + clock(p.length - p.elapsed))
          }
          .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        HStack(spacing: 30) {
          Button("Previous chapter", systemImage: "backward.end.fill") { p.chapter(-1) }
          Button("Back \(Int(p.skip)) seconds", systemImage: "gobackward.\(Int(p.skip))") { p.seek(by: -p.skip) }
          Button(p.playing ? "Pause" : "Play", systemImage: p.playing ? "pause.fill" : "play.fill") { p.toggle() }
            .focused($onPlay)
          Button("Forward \(Int(p.skip)) seconds", systemImage: "goforward.\(Int(p.skip))") { p.seek(by: p.skip) }
          Button("Next chapter", systemImage: "forward.end.fill") { p.chapter(1) }
        }
        .labelStyle(.iconOnly).font(.title2)
        .focusSection()
        HStack(spacing: 30) {
          Menu("Speed \(p.state.speed.formatted())×") {
            ForEach(PlayerState.speeds, id: \.self) { rate in Button(rate.formatted() + "×") { p.speed(rate) } }
          }
          Menu(p.sleepMinutes == 0 ? "Sleep" : p.sleepMinutes < 0 ? "Sleep: chapter" : "Sleep: \(p.sleepMinutes) min") {
            Button("Off") { p.sleep(0) }
            ForEach([15, 30, 45, 60], id: \.self) { n in Button("\(n) minutes") { p.sleep(n) } }
            Button("End of chapter") { p.sleep(-1) }
          }
          Menu("Design") {
            ForEach(PlayerDesign.allCases, id: \.rawValue) { style in Button(style.title) { chosen = style.rawValue } }
          }
        }
        .focusSection()
      }
      .frame(maxWidth: 900)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .background {
      ZStack {
        Color(white: design == .minimal ? 0.03 : 0.12)
        if design != .minimal, let backdrop {
          if design == .spotify {
            LinearGradient(colors: [Color(uiColor: backdrop.average), .black], startPoint: .top, endPoint: .bottom)
          } else {
            Color.clear.overlay { Image(uiImage: backdrop).resizable().scaledToFill().blur(radius: 90) }
              .overlay(.black.opacity(0.55)).clipped()
          }
        }
      }
      .ignoresSafeArea()
    }
    .defaultFocus($onPlay, true)
    .onPlayPauseCommand { p.toggle() }
    .task {
      await p.start(item, store: store)
      if let client = store.client { backdrop = await TVImages.image(item.cover, client: client) }
    }
  }

  private func clock(_ value: Double) -> String {
    let total = Int(max(0, value.isFinite ? value : 0))
    let text = String(format: "%02d:%02d", total / 60 % 60, total % 60)
    return total >= 3600 ? "\(total / 3600):" + text : text
  }
}

private extension UIImage {
  /// One colour that stands for the whole picture.
  var average: UIColor {
    let renderer = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1), format: .preferred())
    let dot = renderer.image { _ in draw(in: CGRect(x: 0, y: 0, width: 1, height: 1)) }
    var pixel = [UInt8](repeating: 0, count: 4)
    guard let image = dot.cgImage,
          let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return .darkGray }
    context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return UIColor(red: Double(pixel[0]) / 255 * 0.75, green: Double(pixel[1]) / 255 * 0.75,
                   blue: Double(pixel[2]) / 255 * 0.75, alpha: 1)
  }
}
