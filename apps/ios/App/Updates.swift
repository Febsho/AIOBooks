import SwiftUI

/// iOS cannot install an app from inside itself: the app only notices a newer release and hands it to
/// SideStore or AltStore, which downloads and re-signs the IPA.
@MainActor @Observable final class Updates {
  static let shared = Updates()

  static let source = "https://raw.githubusercontent.com/Febsho/AIOBooks/main/apps/altstore.json"
  private static let feed = "https://api.github.com/repos/Febsho/AIOBooks/releases?per_page=30"
  private static let tag = "apps-v"

  struct Release: Equatable {
    let version: String
    let notes: String
    let ipa: URL
    var sideStore: URL? {
      var link = URLComponents(string: "sidestore://install")
      link?.queryItems = [URLQueryItem(name: "url", value: ipa.absoluteString)]
      return link?.url
    }
  }

  private(set) var available: Release?
  private(set) var status = ""
  private(set) var busy = false
  var offered = false

  var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

  private struct Item: Decodable {
    struct Asset: Decodable {
      let name: String
      let browser_download_url: URL
    }
    let tag_name: String
    let body: String?
    let draft: Bool
    let prerelease: Bool
    let assets: [Asset]
  }

  /// `quiet` is the daily check at launch: it speaks up only when there is something to install.
  func check(quiet: Bool = false) async {
    let last = UserDefaults.standard.double(forKey: "updates.checked")
    if busy || quiet && Date().timeIntervalSince1970 - last < 86_400 { return }
    busy = true
    defer { busy = false }
    if !quiet { status = "Checking for updates…" }
    do {
      let (data, response) = try await URLSession.shared.data(from: URL(string: Self.feed)!)
      guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
      let newest = try JSONDecoder().decode([Item].self, from: data)
        .filter { $0.tag_name.hasPrefix(Self.tag) && !$0.draft && !$0.prerelease }
        .compactMap { item in
          item.assets.first { $0.name == "AIOBooks-iOS.ipa" }.map {
            Release(version: String(item.tag_name.dropFirst(Self.tag.count)), notes: item.body ?? "",
                    ipa: $0.browser_download_url)
          }
        }
        .max { $0.version.compare($1.version, options: .numeric) == .orderedAscending }
      UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "updates.checked")
      available = newest.flatMap { $0.version.compare(version, options: .numeric) == .orderedDescending ? $0 : nil }
      offered = available != nil
      if !quiet { status = available == nil ? "You have the latest version." : "" }
    } catch {
      if !quiet { status = "Couldn’t check for updates." }
    }
  }

  func install(_ open: OpenURLAction) {
    guard let release = available, let link = release.sideStore else { return }
    open(link) { [weak self] accepted in
      if !accepted { self?.status = "Install SideStore to update, or download the IPA from GitHub." }
    }
  }
}

struct UpdateOffer: ViewModifier {
  @Environment(\.openURL) private var open
  func body(content: Content) -> some View {
    @Bindable var updates = Updates.shared
    content
      .alert("Version \(updates.available?.version ?? "") is available", isPresented: $updates.offered) {
        Button("Update") { updates.install(open) }
        Button("Later", role: .cancel) {}
      } message: {
        Text(updates.available?.notes.prefix(300) ?? "")
      }
      .task { await updates.check(quiet: true) }
  }
}

struct UpdateSection: View {
  @Environment(\.openURL) private var open
  var body: some View {
    let updates = Updates.shared
    Section {
      LabeledContent("Version", value: updates.version)
      LabeledContent("Widget data", value: ContinueSnapshot.sharingMethod)
      Button(updates.available.map { "Update to \($0.version)" } ?? "Check for updates",
             systemImage: "arrow.down.app") {
        if updates.available != nil { updates.install(open) } else { Task { await updates.check() } }
      }
      .disabled(updates.busy)
      if let add = URL(string: "sidestore://source?url=" + Updates.source) {
        Button("Add to SideStore", systemImage: "plus.app") { open(add) }
      }
    } header: {
      Text("About")
    } footer: {
      if !updates.status.isEmpty { Text(updates.status) }
    }
  }
}
