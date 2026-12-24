import AIOBooksKit
import SwiftUI

/// Covers on a turning ring. `position` is the continuous ring angle in cards, so it wraps endlessly.
struct CoverRing: View {
    let items: [LibraryItem]
    let side: CGFloat
    @Binding var position: Double
    let open: (LibraryItem, String) -> Void
    @Environment(Theme.self) private var theme
    @Environment(\.reducedMotion) private var reduce
    @State private var start: Double?

    static func front(_ position: Double, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let index = Int(position.rounded()) % count
        return index < 0 ? index + count : index
    }

    var body: some View {
        let front = Self.front(position, count: items.count)
        Ring(items: items, side: side, position: position, front: front) { index, item, source in
            if index == front {
                open(item, source)
            } else {
                let count = Double(items.count)
                let turn = (Double(index) - position).remainder(dividingBy: count)
                move(to: position.rounded() + turn.rounded())
            }
        }
        .frame(height: side + 24)
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .gesture(RingPan(enabled: items.count > 1, changed: drag, ended: release))
        .sensoryFeedback(.selection, trigger: front) { _, _ in theme.prefs.haptics }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(items.isEmpty ? "" : "\(items[front].title), \(items[front].author)")
        .accessibilityValue("\(front + 1) of \(items.count)")
        .accessibilityAddTraits(.isButton)
        .accessibilityAdjustableAction { direction in
            move(to: position.rounded() + (direction == .increment ? 1 : -1))
        }
        .accessibilityAction {
            if !items.isEmpty { open(items[front], "home/overview/hero/" + items[front].id) }
        }
    }

    private var spacing: CGFloat { side * 0.7 }

    private func drag(_ translation: CGFloat) {
        let base = start ?? position
        start = base
        position = base - translation / spacing
    }

    private func release(_ translation: CGFloat, _ velocity: CGFloat) {
        let base = (start ?? position).rounded()
        start = nil
        let predicted = base - (translation + velocity * 0.18) / spacing
        move(to: min(base + 2, max(base - 2, predicted.rounded())))
    }

    private func move(to target: Double) {
        withAnimation(reduce ? nil : .spring(duration: 0.55, bounce: 0.22)) { position = target }
    }
}

// Animatable, so cards travel along the ring and swap depth during the spring.
private struct Ring: View, @MainActor Animatable {
    let items: [LibraryItem]
    let side: CGFloat
    var position: Double
    let front: Int
    let tap: (Int, LibraryItem, String) -> Void
    @Environment(\.reducedMotion) private var reduce

    var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        let count = Double(max(items.count, 1))
        ZStack {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                let turn = (Double(index) - position).remainder(dividingBy: count)
                let angle = turn / count * 2 * .pi
                let depth = (cos(angle) + 1) / 2
                // With two titles the back card would hide exactly behind the front one.
                let shift = items.count == 2 ? (1 - cos(angle)) * 0.25 : 0
                let source = "home/overview/hero/" + item.id
                Button { tap(index, item, source) } label: {
                    CoverView(path: item.cover, title: item.title, author: item.author, kind: item.kind,
                              source: source, illuminate: index == front)
                        .frame(width: side, height: side)
                }
                .buttonStyle(.plain)
                .shadow(color: .black.opacity(0.45), radius: 14, y: 9)
                .brightness((depth - 1) * 0.35)
                .scaleEffect(0.5 + 0.5 * depth)
                .rotation3DEffect(.degrees(reduce ? 0 : -sin(angle) * 28), axis: (x: 0, y: 1, z: 0),
                                  perspective: 0.5)
                .rotationEffect(.degrees(reduce ? 0 : sin(angle) * 7))
                .offset(x: (sin(angle) + shift) * side * 0.56, y: (1 - depth) * -6)
                .zIndex(depth)
            }
        }
    }
}

/// The same turning circle for any covers, for example those of the random picker.
struct TurningRing<Cover: View>: View, @MainActor Animatable {
    let count: Int
    let side: CGFloat
    var position: Double
    @ViewBuilder let cover: (Int) -> Cover

    var animatableData: Double {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        ZStack {
            ForEach(0..<count, id: \.self) { index in
                let turn = (Double(index) - position).remainder(dividingBy: Double(count))
                let angle = turn / Double(count) * 2 * .pi
                let depth = (cos(angle) + 1) / 2
                let shift = count == 2 ? (1 - cos(angle)) * 0.25 : 0
                cover(index)
                    .frame(width: side, height: side)
                    .shadow(color: .black.opacity(0.45), radius: 12, y: 8)
                    .brightness((depth - 1) * 0.35)
                    .scaleEffect(0.5 + 0.5 * depth)
                    .rotation3DEffect(.degrees(-sin(angle) * 28), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
                    .rotationEffect(.degrees(sin(angle) * 7))
                    .offset(x: (sin(angle) + shift) * side * 0.62, y: (1 - depth) * -6)
                    .zIndex(depth)
            }
        }
    }
}

// Only horizontal pans are recognized, so the page keeps scrolling vertically.
private struct RingPan: UIGestureRecognizerRepresentable {
    let enabled: Bool
    let changed: (CGFloat) -> Void
    let ended: (CGFloat, CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let velocity = pan.velocity(in: pan.view)
            return abs(velocity.x) > abs(velocity.y)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.delegate = context.coordinator
        pan.isEnabled = enabled
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        if pan.isEnabled != enabled { pan.isEnabled = enabled }
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let x = pan.translation(in: pan.view).x
        switch pan.state {
        case .began, .changed: changed(x)
        case .ended: ended(x, pan.velocity(in: pan.view).x)
        case .cancelled, .failed: ended(0, 0)
        default: break
        }
    }
}
