import SwiftUI

extension View {
  /// A barely visible fade behind the bar titles once content scrolls under them.
  func topFade() -> some View { modifier(TopFade()) }
}

// Nothing is drawn at rest: it must not dim a large title or show as a bar at the top.
private struct TopFade: ViewModifier {
  @Environment(\.canvasColor) private var canvas
  @State private var strength = 0.0

  func body(content: Content) -> some View {
    content
      .scrollEdgeEffectHidden(true, for: .top)
      // Ramps in only after a large title has moved up into the bar.
      .onScrollGeometryChange(for: Double.self) { scroll in
        min(1, max(0, (scroll.contentOffset.y + scroll.contentInsets.top - 24) / 32))
      } action: { _, value in strength = value }
      .overlay(alignment: .top) {
        GeometryReader { proxy in
          let top = proxy.safeAreaInsets.top
          LinearGradient(
            stops: [
              .init(color: canvas.opacity(0.92), location: 0),
              .init(color: canvas.opacity(0.66), location: 0.6),
              .init(color: canvas.opacity(0), location: 1),
            ], startPoint: .top, endPoint: .bottom
          )
          .frame(height: top + 24)
          .offset(y: -top)
          .opacity(strength)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
      }
  }
}
