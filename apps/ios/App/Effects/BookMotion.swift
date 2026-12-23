import SwiftUI

extension View {
  // Each leg belongs to the view's task. Suspension cancels the sleep and
  // immediately settles the transform, without replacing the view.
  func oscillate(_ amount: Binding<Double>, running: Bool, seconds: Double) -> some View {
    task(id: running) {
      guard !Task.isCancelled else { return }
      guard running else {
        withTransaction(Transaction(animation: nil)) { amount.wrappedValue = 0 }
        return
      }
      while !Task.isCancelled {
        withAnimation(.easeInOut(duration: seconds)) { amount.wrappedValue = amount.wrappedValue > 0 ? -1 : 1 }
        do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
      }
    }
  }

  func rise(_ index: Int = 0, lazyCell: Bool = false) -> some View {
    modifier(Arrival(index: index, lazyCell: lazyCell))
  }

  func driftingCover() -> some View { modifier(CoverTilt()) }
}

private struct Arrival: ViewModifier {
  let index: Int
  let lazyCell: Bool
  @Environment(\.effectsPaused) private var paused
  @Environment(\.reducedMotion) private var reduce
  @Environment(\.scenePhase) private var phase
  @State private var arrived = false

  func body(content: Content) -> some View {
    let show = arrived || reduce || paused || phase != .active
    let styled = content
      .offset(y: show ? 0 : 18)
      .opacity(show ? 1 : 0.55)
    if lazyCell {
      // Lazy grids already provide appearance events. Avoid tracking each cell's scroll geometry.
      styled.onAppear(perform: arrive)
    } else {
      styled.onScrollVisibilityChange(threshold: 0.01) { if $0 { arrive() } }
    }
  }

  private func arrive() {
    guard !arrived else { return }
    withAnimation(
      reduce || paused || phase != .active
        ? nil : .smooth(duration: 0.48).delay(Double(index % 5) * 0.055)
    ) { arrived = true }
  }
}

private struct CoverTilt: ViewModifier {
  @Environment(\.reducedMotion) private var reduce
  @Environment(\.scenePhase) private var phase
  @Environment(\.effectsPaused) private var paused
  @State private var direction = 0

  func body(content: Content) -> some View {
    let active = !reduce && phase == .active && !paused
    content
      .rotation3DEffect(
        .degrees(active ? Double(direction) * 13 : 0),
        axis: (x: -0.35, y: 1, z: 0), perspective: 0.65
      )
      .animation(active ? .spring(duration: 0.38, bounce: 0.23) : nil, value: direction)
      .gesture(TiltPan(direction: $direction, enabled: active))
      .onDisappear { direction = 0 }
  }
}

// Reject vertical pans before recognition. Horizontal gestures can drive both
// the cover tilt and a surrounding deck without delaying its scroll recognizer.
private struct TiltPan: UIGestureRecognizerRepresentable {
  @Binding var direction: Int
  let enabled: Bool

  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
      guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return false }
      let velocity = pan.velocity(in: pan.view)
      return abs(velocity.x) > abs(velocity.y)
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
      other is UIPanGestureRecognizer
    }
  }

  func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

  func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
    let pan = UIPanGestureRecognizer()
    pan.delegate = context.coordinator
    pan.isEnabled = enabled
    pan.cancelsTouchesInView = false
    return pan
  }

  func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
    if pan.isEnabled != enabled { pan.isEnabled = enabled }
  }

  func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
    let moving = pan.state == .began || pan.state == .changed
    let next = moving ? (pan.translation(in: pan.view).x < 0 ? -1 : 1) : 0
    if next != direction { direction = next }
  }
}

struct BookDeck<Element, Card: View>: View {
  let items: [Element]
  let key: KeyPath<Element, String>
  @ViewBuilder let card: (Element, Bool) -> Card
  @Environment(\.reducedMotion) private var reduce
  @State private var selection: String?

  var body: some View {
    let ids = items.map { $0[keyPath: key] }
    let current = selection.flatMap { ids.contains($0) ? $0 : nil } ?? ids.first
    VStack(spacing: 10) {
      ScrollView(.horizontal) {
        HStack(spacing: 12) {
          ForEach(items, id: key) { item in
            card(item, item[keyPath: key] == current)
              .containerRelativeFrame(.horizontal)
              .scrollTransition(.interactive, axis: .horizontal) { [reduce] view, phase in
                let t = reduce ? 0 : phase.value
                return view.scaleEffect(1 - abs(t) * 0.12)
                  .rotation3DEffect(.degrees(-18 * t), axis: (x: 0, y: 1, z: 0))
                  .rotationEffect(.degrees(3 * t)).opacity(1 - abs(t) * 0.28)
              }
          }
        }.scrollTargetLayout().padding(.vertical, 6)
      }
      .scrollIndicators(.hidden).scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
      .scrollPosition(id: $selection, anchor: .center)
      .sensoryFeedback(.selection, trigger: current) { old, new in
        !reduce && old != nil && new != nil
      }
      if ids.count > 1 {
        HStack(spacing: 5) {
          ForEach(ids, id: \.self) { id in
            Capsule().fill(id == current ? Color.accentColor : .secondary.opacity(0.35))
              .frame(width: id == current ? 22 : 6, height: 6)
          }
        }.animation(reduce ? nil : .snappy, value: current).accessibilityHidden(true)
      }
    }
  }
}

// Keep the report's view identity (including its scroll position) across suspension.
struct MinuteClock<Content: View>: View {
  @ViewBuilder let content: (Date) -> Content
  @Environment(\.scenePhase) private var phase
  @Environment(\.effectsPaused) private var effectsPaused
  @State private var date = Date()
  var body: some View {
    content(date).task(id: phase == .active && !effectsPaused) {
      guard phase == .active && !effectsPaused else { return }
      while !Task.isCancelled {
        date = Date()
        let seconds = date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 60)
        do { try await Task.sleep(for: .seconds(60 - seconds)) } catch { return }
      }
    }
  }
}

