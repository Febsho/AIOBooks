import SwiftUI

struct SleepShake: UIViewControllerRepresentable {
  let enabled: Bool
  let action: () -> Void

  final class Controller: UIViewController {
    var enabled = false
    var action: (() -> Void)?
    override var canBecomeFirstResponder: Bool { enabled }
    override func viewDidAppear(_ animated: Bool) {
      super.viewDidAppear(animated)
      if enabled { becomeFirstResponder() }
    }
    override func motionEnded(_ motion: UIEvent.EventSubtype, with event: UIEvent?) {
      if enabled, motion == .motionShake { action?() }
      else { super.motionEnded(motion, with: event) }
    }
  }

  func makeUIViewController(context: Context) -> Controller { Controller() }
  func updateUIViewController(_ controller: Controller, context: Context) {
    controller.action = action
    guard controller.enabled != enabled else { return }
    controller.enabled = enabled
    if enabled { controller.becomeFirstResponder() }
    else { controller.resignFirstResponder() }
  }
}
