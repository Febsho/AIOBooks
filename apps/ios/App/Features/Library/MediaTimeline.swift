import AIOBooksKit
import SwiftUI

struct TimelineMarker: Identifiable {
  let id: String
  let fraction: Double
  let label: String
  let note: String?
  let action: () -> Void
}

struct TimelineRailMarkers: View {
  let markers: [TimelineMarker]
  /// Distance of the first position from the edge of the rail.
  var inset: CGFloat = 12
  @Environment(\.accent) private var accent

  var body: some View {
    GeometryReader { geo in
      ForEach(markers) { marker in
        let bookmark = marker.note != nil
        Button(action: marker.action) {
          Group {
            if bookmark {
              Image(systemName: "bookmark.fill").font(.system(size: 12, weight: .semibold)).foregroundStyle(accent)
            } else {
              Capsule().fill(.primary.opacity(0.75)).frame(width: 2, height: 9)
            }
          }.frame(width: 24, height: 24).contentShape(Rectangle())
        }.buttonStyle(.plain)
          .position(x: inset + max(0, geo.size.width - inset * 2) * min(1, max(0, marker.fraction)),
                    y: geo.size.height / 2 + (bookmark ? -10 : 10))
          .accessibilityLabel(marker.label)
      }
    }
  }
}

struct TimelineHandle: View {
  @Binding var expanded: Bool
  @Environment(\.reducedMotion) private var reduce

  var body: some View {
    Button { set(!expanded) } label: {
      Image(systemName: expanded ? "chevron.down" : "chevron.up")
        .font(.caption.bold()).frame(width: 74, height: 28).contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(expanded ? "Close timeline" : "Expand timeline")
    .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { value in
      if abs(value.translation.height) > abs(value.translation.width) { set(value.translation.height < 0) }
    })
  }

  private func set(_ value: Bool) {
    withAnimation(reduce ? nil : .spring(duration: 0.37, bounce: 0.17)) { expanded = value }
  }
}

enum TimelineSection: String, CaseIterable {
  case chapters = "Chapters", bookmarks = "Bookmarks", pages = "Pages"
}

struct TimelineBookmarkRows: View {
  let marks: [Bookmark]
  let selected: (Bookmark) -> Bool
  let jump: (Bookmark) -> Void
  let edit: (Bookmark) -> Void
  let delete: (Bookmark) -> Void

  var body: some View {
    if marks.isEmpty { Text("No bookmarks yet").foregroundStyle(.secondary).padding(.vertical, 12) }
    ForEach(marks) { mark in
      Button { jump(mark) } label: {
        VStack(alignment: .leading, spacing: 3) {
          Label(mark.label.isEmpty ? "Bookmark" : mark.label, systemImage: selected(mark) ? "bookmark.fill" : "bookmark")
            .font(.subheadline.weight(.semibold))
          if !mark.text.isEmpty { Text(mark.text).font(.caption).lineLimit(2) }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(6).contentShape(Rectangle())
      }.buttonStyle(.plain)
        .accessibilityAddTraits(selected(mark) ? .isSelected : [])
        .swipeActions {
          Button("Delete", systemImage: "trash", role: .destructive) { delete(mark) }
          Button("Edit note", systemImage: "pencil") { edit(mark) }
        }
        .contextMenu {
          Button("Edit note", systemImage: "pencil") { edit(mark) }
          Button("Delete bookmark", systemImage: "trash", role: .destructive) { delete(mark) }
        }
    }
  }
}

struct BookmarkNote: View {
  let note: String
  var body: some View {
    if !note.isEmpty {
      Text(note).font(.footnote).lineLimit(3).padding(.horizontal, 12).padding(.vertical, 6)
        .glassEffect(in: .rect(cornerRadius: 12)).accessibilityLabel("Bookmark note: " + note)
    }
  }
}
