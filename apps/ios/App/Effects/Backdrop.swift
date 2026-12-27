#if os(iOS)
import CoreMotion
#endif
import SwiftUI

/// The moving decoration behind a page. The names match the web app, so the setting carries over.
enum BackdropStyle: String, CaseIterable {
  case off, stars, aurora, bubbles

  var title: String {
    switch self {
    case .off: "None"
    case .stars: "Starry sky"
    case .aurora: "Aurora"
    case .bubbles: "Bubbles"
    }
  }
}

#if os(iOS)
/// The tilt of the device. It is read once per frame, so it needs no callback.
@MainActor private final class Tilt {
  static let shared = Tilt()
  private let manager = CMMotionManager()
  private var users = 0

  func start() {
    users += 1
    guard users == 1, manager.isDeviceMotionAvailable else { return }
    manager.deviceMotionUpdateInterval = 1.0 / 30
    manager.startDeviceMotionUpdates()
  }

  func stop() {
    users = max(0, users - 1)
    if users == 0 { manager.stopDeviceMotionUpdates() }
  }

  /// Both values lie between -1 and 1. A phone held at reading angle is the middle.
  var offset: CGSize {
    guard let attitude = manager.deviceMotion?.attitude else { return .zero }
    return CGSize(width: max(-1, min(1, attitude.roll * 1.4)),
                  height: max(-1, min(1, (attitude.pitch - 0.7) * 1.4)))
  }
}
#else
/// A television cannot be tilted.
@MainActor private final class Tilt {
  static let shared = Tilt()
  let offset = CGSize.zero
  func start() {}
  func stop() {}
}
#endif

struct Backdrop: View {
  let style: BackdropStyle
  let moving: Bool
  let accent: Color

  var body: some View {
    TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !moving)) { context in
      let time = moving ? context.date.timeIntervalSinceReferenceDate : 0
      let tilt = moving ? Tilt.shared.offset : .zero
      Canvas { canvas, size in
        switch style {
        case .off: break
        case .stars: stars(&canvas, size, time, tilt)
        case .aurora: aurora(&canvas, size, time, tilt)
        case .bubbles: bubbles(&canvas, size, time, tilt)
        }
      }
    }
    .onAppear { Tilt.shared.start() }
    .onDisappear { Tilt.shared.stop() }
  }

  /// A repeatable value between 0 and 1, so every frame draws the same sky.
  private func random(_ index: Int, _ salt: Double) -> Double {
    let value = sin(Double(index) * 12.9898 + salt * 78.233) * 43758.5453
    return value - floor(value)
  }

  private func wrap(_ value: Double, _ limit: Double) -> Double {
    let rest = value.truncatingRemainder(dividingBy: limit)
    return rest < 0 ? rest + limit : rest
  }

  private func stars(_ canvas: inout GraphicsContext, _ size: CGSize, _ time: Double, _ tilt: CGSize) {
    for index in 0..<150 {
      let depth = Double(index % 3 + 1)
      let x = wrap(random(index, 1) * size.width + time * depth * 1.6 + tilt.width * depth * 16, size.width)
      let y = wrap(random(index, 2) * size.height + tilt.height * depth * 16, size.height)
      let twinkle = 0.65 + 0.35 * sin(time * (0.6 + random(index, 3)) + Double(index))
      let radius = 0.4 + depth * 0.42 * random(index, 4) + 0.3
      canvas.fill(Path(ellipseIn: CGRect(x: x, y: y, width: radius * 2, height: radius * 2)),
                  with: .color(.white.opacity(0.22 + 0.2 * depth * twinkle)))
    }
  }

  private func aurora(_ canvas: inout GraphicsContext, _ size: CGSize, _ time: Double, _ tilt: CGSize) {
    canvas.addFilter(.blur(radius: 60))
    for (index, color) in [accent, Color.mint, Color.indigo].enumerated() {
      let phase = time * 0.12 + Double(index) * 2.1
      let width = size.width * 1.2
      let x = size.width * (0.5 + 0.3 * sin(phase)) + tilt.width * 40 - width / 2
      let y = size.height * (0.12 + Double(index) * 0.11 + 0.05 * cos(phase * 1.3)) + tilt.height * 30
      canvas.fill(Path(ellipseIn: CGRect(x: x, y: y, width: width, height: size.height * 0.17)),
                  with: .color(color.opacity(0.3)))
    }
  }

  private func bubbles(_ canvas: inout GraphicsContext, _ size: CGSize, _ time: Double, _ tilt: CGSize) {
    for index in 0..<26 {
      let radius = 6 + random(index, 1) * 34
      let x = random(index, 2) * size.width + sin(time * 0.3 + Double(index)) * 14 + tilt.width * radius
      let span = size.height + radius * 2
      let y = wrap(random(index, 3) * span - time * (6 + random(index, 4) * 14), span) - radius
      let circle = Path(ellipseIn: CGRect(x: x - radius, y: y + tilt.height * radius - radius,
                                          width: radius * 2, height: radius * 2))
      canvas.fill(circle, with: .color(accent.opacity(0.07)))
      canvas.stroke(circle, with: .color(.white.opacity(0.12)), lineWidth: 1)
    }
  }
}
