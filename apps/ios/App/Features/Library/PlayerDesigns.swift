import SwiftUI

/// How the audiobook player looks. The names match the web app, so the setting carries over.
enum PlayerDesign: String, CaseIterable {
  case classic, spotify, vinyl, cd, cassette, minimal

  var title: String {
    switch self {
    case .classic: "Classic"
    case .spotify: "Spotify"
    case .vinyl: "Vinyl"
    case .cd: "Spinning CD"
    case .cassette: "Cassette"
    case .minimal: "Minimal"
    }
  }
}

struct PlayerArtwork: View {
  let item: LibraryItem
  let design: PlayerDesign
  let playing: Bool
  let width: CGFloat

  var body: some View {
    switch design {
    case .classic, .spotify: item.artwork().frame(width: width)
    case .minimal: item.artwork().frame(width: width * 0.55)
    case .vinyl: Spinning(playing: playing, secondsPerTurn: 6) { vinyl }.frame(width: width, height: width)
    case .cd: Spinning(playing: playing, secondsPerTurn: 4) { disc }.frame(width: width, height: width)
    case .cassette: cassette.frame(width: width, height: width * 0.66)
    }
  }

  /// The middle of the cover, cut to a circle.
  private func label(_ side: CGFloat) -> some View {
    Color.clear.frame(width: side, height: side)
      .overlay { item.artwork(pixelLimit: 600, fixedRatio: 1) }
      .clipShape(.circle)
  }

  private var vinyl: some View {
    ZStack {
      Circle().fill(Color(white: 0.04))
      ForEach(0..<9) { ring in
        Circle().strokeBorder(.white.opacity(ring.isMultiple(of: 3) ? 0.16 : 0.07), lineWidth: 1)
          .padding(width * (0.02 + 0.026 * CGFloat(ring)))
      }
      // The light catches two sides of the record, which also shows that it turns.
      Circle().fill(AngularGradient(colors: [.clear, .white.opacity(0.14), .clear, .clear,
                                             .white.opacity(0.14), .clear, .clear], center: .center))
      label(width * 0.48)
      Circle().fill(Color(white: 0.12)).frame(width: width * 0.04)
    }
  }

  private var disc: some View {
    ZStack {
      label(width)
      Circle().fill(AngularGradient(colors: [.pink, .yellow, .mint, .cyan, .purple, .pink], center: .center))
        .opacity(0.24).blendMode(.screen)
      Circle().strokeBorder(.white.opacity(0.5), lineWidth: 2)
      Circle().fill(.white.opacity(0.35)).frame(width: width * 0.24)
      Circle().fill(Color(white: 0.1)).frame(width: width * 0.13)
      Circle().strokeBorder(.white.opacity(0.6), lineWidth: 1).frame(width: width * 0.13)
    }
    .compositingGroup()
  }

  private var cassette: some View {
    ZStack {
      RoundedRectangle(cornerRadius: width * 0.05).fill(Color(white: 0.11))
      RoundedRectangle(cornerRadius: width * 0.05).strokeBorder(.white.opacity(0.22), lineWidth: 1.5)
      VStack(spacing: width * 0.035) {
        Color.clear.frame(height: width * 0.24)
          .overlay { item.artwork(pixelLimit: 600, fixedRatio: 2) }
          .clipShape(.rect(cornerRadius: 8))
        HStack {
          reel
          Capsule().fill(Color(white: 0.04)).frame(height: width * 0.1)
          reel
        }
        .padding(.horizontal, width * 0.04)
        Text(item.title).font(.caption.weight(.semibold)).lineLimit(1).foregroundStyle(.white.opacity(0.8))
      }
      .padding(width * 0.06)
    }
  }

  private var reel: some View {
    Spinning(playing: playing, secondsPerTurn: 3) {
      ZStack {
        Circle().fill(.white.opacity(0.9))
        ForEach(0..<3) { spoke in
          Capsule().fill(Color(white: 0.11)).frame(width: width * 0.025, height: width * 0.15)
            .rotationEffect(.degrees(Double(spoke) * 60))
        }
        Circle().fill(Color(white: 0.11)).frame(width: width * 0.05)
      }
    }
    .frame(width: width * 0.17, height: width * 0.17)
  }
}

/// Turns its content while audio plays and stops where it is on a pause.
private struct Spinning<Content: View>: View {
  let playing: Bool
  let secondsPerTurn: Double
  @ViewBuilder let content: Content
  @Environment(\.reducedMotion) private var reduce
  @Environment(\.scenePhase) private var phase
  @State private var turned = 0.0
  @State private var since: Date?

  private var moving: Bool { playing && !reduce && phase == .active }

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving)) { context in
      let elapsed = since.map { context.date.timeIntervalSince($0) } ?? 0
      content.rotationEffect(.degrees(turned + elapsed / secondsPerTurn * 360))
    }
    .onChange(of: moving, initial: true) {
      let now = Date()
      if let since { turned += now.timeIntervalSince(since) / secondsPerTurn * 360 }
      since = moving ? now : nil
    }
    .accessibilityHidden(true)
  }
}
