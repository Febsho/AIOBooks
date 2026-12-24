import AIOBooksKit
import SwiftUI

struct AudioTimelinePanel: View {
  let player: PlaybackController
  let jump: (Bookmark) -> Void
  @Environment(AppModel.self) private var model
  @Environment(\.accent) private var accent
  @State private var section = TimelineSection.chapters
  @State private var draft: Bookmark?
  @State private var adding = false

  var body: some View {
    if let item = player.current {
      VStack(spacing: 8) {
        HStack {
          Picker("Timeline section", selection: $section) {
            Text("Chapters").tag(TimelineSection.chapters)
            Text("Bookmarks").tag(TimelineSection.bookmarks)
          }.pickerStyle(.segmented)
          Button("Add bookmark", systemImage: "plus") {
            adding = true
            let time = max(0, min(player.duration, player.location.seconds))
            draft = Bookmark(item: item.id, file: player.location.file, page: Int(time.rounded(.down)),
              count: Int(player.duration.rounded(.up)), label: player.title(player.index) + " · " + libraryTime(time), text: "")
          }.labelStyle(.iconOnly).buttonStyle(.glass)
            .disabled(!player.duration.isFinite || player.duration <= 0 || player.duration > Double(Int32.max))
        }
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 5) {
            if section == .bookmarks {
              TimelineBookmarkRows(marks: model.account.bookmarks.bookmarks(of: item.id),
                selected: { $0.file == player.location.file && abs(Double($0.page) - player.location.seconds) < 2 },
                jump: jump, edit: { adding = false; draft = $0 }, delete: { mark in
                  model.account.change(model) { $0.remove(mark.id) }
                })
            } else {
              ForEach(0..<player.sections, id: \.self) { i in
                let selected = i == player.index
                Button { player.jump(i) } label: {
                  Label(player.title(i), systemImage: selected ? "checkmark.circle.fill" : "text.alignleft")
                    .font(.subheadline).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6).contentShape(Rectangle())
                }.buttonStyle(.plain)
                  .foregroundStyle(selected ? accent : .primary)
                  .accessibilityAddTraits(selected ? .isSelected : [])
              }
            }
          }
        }.frame(maxHeight: 160)
      }.padding(9).glassEffect(in: .rect(cornerRadius: 18))
        .sheet(item: $draft) { mark in
          BookmarkEditor(bookmark: mark, adding: adding) { note in
            model.account.change(model) {
              if adding {
                var value = mark
                value.text = note
                $0.add(value)
              } else { $0.edit(mark.id, text: note) }
            }
          }
        }
    }
  }
}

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
