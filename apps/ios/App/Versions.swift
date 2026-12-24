import AIOBooksKit
import SwiftUI

extension AppModel {
  private var chosenVersions: [String: String] { settings.values.get("versions") ?? [:] }

  private func current(_ work: LibraryWork, chosen: [String: String]) -> LibraryItem? {
    guard work.versions.count > 1 else { return work.versions.first }
    if offline, let item = work.current(chosen: chosen[work.key], positions: positions, available: { local($0.id) != nil }) {
      return item
    }
    return work.current(chosen: chosen[work.key], positions: positions)
  }

  /// The library with one entry for each work: the version that is in use.
  var titles: [LibraryItem] {
    guard works.count != library.count else { return library }
    let chosen = chosenVersions
    return works.compactMap { current($0, chosen: chosen) }
  }

  func versions(of item: LibraryItem) -> [LibraryItem] {
    guard works.count != library.count else { return [item] }
    return work(of: item)?.versions ?? [item]
  }

  private func work(of item: LibraryItem) -> LibraryWork? {
    guard let index = workIndex[item.id], works.indices.contains(index) else { return nil }
    return works[index]
  }

  /// The version in use of the work this item belongs to.
  func current(_ item: LibraryItem) -> LibraryItem {
    guard works.count != library.count, let work = work(of: item) else { return item }
    return current(work, chosen: chosenVersions) ?? item
  }

  /// The version in use now, for an item that was read earlier. The item itself may be gone.
  func present(_ item: LibraryItem) -> LibraryItem? {
    if let folder = mangaSeries.first(where: { $0.id == item.id }) { return folder.tile(added: item.added) }
    guard let work = work(of: item) ?? works.first(where: { $0.key == WorkKey.key(item) }) else { return nil }
    return work.versions.count > 1 ? current(work, chosen: chosenVersions) : work.versions.first
  }

  func use(_ version: LibraryItem) {
    var chosen = chosenVersions
    chosen[WorkKey.key(version)] = version.id
    settings.set(chosen, for: "versions", model: self)
    publishWidget()
  }
}

extension LibraryItem {
  /// The server's label, or the formats and the size of the files.
  var versionLabel: String {
    if let version, !version.isEmpty { return version }
    var seen = Set<String>()
    let formats = files.map { $0.ext.uppercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
      .filter { !$0.isEmpty && seen.insert($0).inserted }.prefix(3)
    let parts = [formats.joined(separator: ", "), files.count > 1 ? "\(files.count) files" : ""].filter { !$0.isEmpty }
    return parts.isEmpty ? medium : parts.joined(separator: " · ")
  }
}

/// The versions of a title: tap one to use it from now on.
struct VersionsSection: View {
  let item: LibraryItem
  let actions: LibraryActionState
  @Environment(\.accent) private var accent
  @Environment(AppModel.self) private var model

  var body: some View {
    let versions = model.versions(of: item)
    let current = model.current(item)
    VStack(alignment: .leading, spacing: 10) {
      Text(versions.count == 1 ? "Version" : "Versions").font(.shelfHeading).accessibilityAddTraits(.isHeader)
      VStack(spacing: 0) {
        ForEach(versions, id: \.id) { version in
          let used = version.id == current.id
          HStack(spacing: 12) {
            Button { model.use(version) } label: {
              HStack(spacing: 12) {
                Image(systemName: used ? "checkmark.circle.fill" : "circle")
                  .font(.title3).foregroundStyle(used ? accent : .secondary)
                VStack(alignment: .leading, spacing: 3) {
                  Text(version.versionLabel).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                  let notes = [model.positions[version.id].flatMap { mark in
                    mark.reset == true ? nil : mark.done.formatted(.percent.precision(.fractionLength(0))) + " done"
                  }, model.local(version.id) == nil ? nil : "Downloaded"].compactMap { $0 }
                  if !notes.isEmpty { Text(notes.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
              }.frame(minHeight: 44).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(used ? .isSelected : [])
              .allowsHitTesting(versions.count > 1)
            Button("Delete this version", systemImage: "trash", role: .destructive) { actions.deleting = version }
              .labelStyle(.iconOnly).buttonStyle(.borderless).frame(minWidth: 44, minHeight: 44)
              .disabled(model.offline)
          }.padding(.horizontal, 14).padding(.vertical, 6)
          if version.id != versions.last?.id { Divider().padding(.leading, 48) }
        }
      }.quietCard()
    }
  }
}
