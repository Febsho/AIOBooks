import SwiftUI

extension EnvironmentValues {
  @Entry var effectsPaused = false
}

struct ArtworkLight: PreferenceKey {
  static let defaultValue: [Color] = []
  static func reduce(value: inout [Color], nextValue: () -> [Color]) {
    if value.isEmpty { value = nextValue() }
  }
}

extension View {
  func pauseEffects(_ paused: Bool) -> some View {
    transformEnvironment(\.effectsPaused) { $0 = $0 || paused }
  }

  func livingCanvas(paused: Bool = false, overview: Bool = false) -> some View {
    backgroundPreferenceValue(ArtworkLight.self) { colors in
      ArtworkMesh(colors: colors, overview: overview)
    }.pauseEffects(paused)
  }
}

private struct Glide: Equatable {
  let colors: [Color]
  let move: Bool
}

private struct ArtworkMesh: View {
  let colors: [Color]
  let overview: Bool
  @Environment(Theme.self) private var theme
  @Environment(\.accent) private var accent
  @Environment(\.canvasColor) private var canvas
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.reducedMotion) private var reduce
  @Environment(\.scenePhase) private var phase
  @Environment(\.effectsPaused) private var effectsPaused
  @State private var drift = 0.0

  var body: some View {
    let move = !effectsPaused && !reduce && phase == .active
    let a = colors.first ?? Color.accentColor
    let b = colors.dropFirst().first ?? .indigo
    let c = colors.last ?? .teal
    ZStack {
      canvas
      if !opaque {
        GeometryReader { proxy in
          let size = proxy.size
          // Rasterize just the gradient at reduced resolution. Only its transform drifts.
          MeshGradient(
            width: 3, height: 3,
            points: [
              [0, 0], [0.55, 0], [1, 0],
              [0, 0.42], [0.34, 0.38], [1, 0.57],
              [0, 1], [0.5, 1], [1, 1],
            ], colors: [a, b, canvas, c, canvas, a, canvas, canvas, b]
          )
          .frame(width: size.width / 3, height: size.height / 3)
          .drawingGroup()
          .opacity(colors.isEmpty ? 0.19 : 0.55)
          .animation(move ? .easeInOut(duration: 0.7) : nil, value: colors)
          .scaleEffect(4.26)
          .position(x: size.width * (0.5 + drift * 0.16), y: size.height * (0.5 - drift * 0.11))
          // One glide per appearance or new palette, then rest: an endless loop cost ~7 % CPU.
          .task(id: Glide(colors: colors, move: move)) {
            guard move else { return }
            withAnimation(.easeInOut(duration: 6)) { drift = drift > 0 ? -1 : 1 }
          }
        }
      }
      let style = BackdropStyle(rawValue: theme.prefs.backdrop) ?? .off
      if style != .off, !opaque, overview || theme.prefs.backdropWhere == "everywhere" {
        Backdrop(style: style, moving: move, accent: accent)
      }
    }
    // Clip the drifting gradient first, then let the clipped canvas reach under the bars.
    .clipped().ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
  }
}
