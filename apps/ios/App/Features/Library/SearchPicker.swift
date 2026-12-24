import AIOBooksKit
import SwiftUI

/// A dropdown with a search field, for lists too long for a menu.
struct SearchPicker: View {
  let title: String
  let options: [String]
  var selected = ""
  var label: (String) -> String = { $0 }
  var note: (String) -> String = { _ in "" }
  let pick: (String) -> Void
  @State private var open = false

  var body: some View {
    Button { open = true } label: {
      HStack(spacing: 8) {
        Text(selected.isEmpty ? title : label(selected)).lineLimit(1)
        Spacer(minLength: 8)
        Image(systemName: "chevron.up.chevron.down").font(.caption)
      }.frame(maxWidth: .infinity, minHeight: 30)
    }
    .buttonStyle(.glass)
    .popover(isPresented: $open) {
      SearchPickerList(title: title, options: options, selected: selected, label: label, note: note) {
        open = false
        pick($0)
      }
      .frame(minWidth: 320, minHeight: 420)
      .presentationDetents([.medium, .large])
    }
  }
}

private struct SearchPickerList: View {
  let title: String
  let options: [String]
  let selected: String
  let label: (String) -> String
  let note: (String) -> String
  let pick: (String) -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var query = ""

  var body: some View {
    let term = query.trimmingCharacters(in: .whitespaces)
    let shown = term.isEmpty ? options : options.filter { label($0).localizedCaseInsensitiveContains(term) }
    NavigationStack {
      List {
        ForEach(shown, id: \.self) { option in
          Button { pick(option) } label: {
            HStack {
              VStack(alignment: .leading, spacing: 2) {
                Text(label(option)).foregroundStyle(.primary)
                let hint = note(option)
                if !hint.isEmpty { Text(hint).font(.caption).foregroundStyle(.secondary) }
              }
              Spacer()
              if option == selected { Image(systemName: "checkmark") }
            }.contentShape(Rectangle())
          }.accessibilityAddTraits(option == selected ? .isSelected : [])
        }
        if shown.isEmpty { Text("Nothing found").foregroundStyle(.secondary) }
      }
      .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search")
      .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
      .toolbar { Button("Close", systemImage: "xmark") { dismiss() } }
    }
  }
}
