import AIOBooksKit
import SwiftUI

extension TrackerService {
  var settingsName: String { self == .anilist ? "AniList" : "Hardcover" }
  static let settingsServices: [Self] = [.anilist, .hardcover]
}

@Observable @MainActor final class TrackingController {
  private(set) var accounts: [String: String] = [:]
  private(set) var log: [TrackerLog] = []
  private var configurationVersion = 0
  private var didLoadAccounts = false
  private var pending: [String: Task<Void, Never>] = [:]
  private var sending: [String: Task<Void, Never>] = [:]
  private var sent: [String: Submission] = [:]

  private struct Submission {
    let id = UUID()
    let bucket: Int
    let completedFile: Int?
    let finished: Bool
    var retryAfter: ContinuousClock.Instant?

    func matches(_ other: Self) -> Bool {
      bucket == other.bucket && completedFile == other.completedFile && finished == other.finished
    }
  }

  func run(_ model: AppModel) async {
    defer {
      pending.values.forEach { $0.cancel() }
      pending.removeAll()
      sending.values.forEach { $0.cancel() }
      sending.removeAll()
      sent.removeAll()
    }
    do { try await load(model) }
    catch { _ = model.expired(error) }
    for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification).map({ _ in true }) {
      guard !Task.isCancelled else { break }
      do { try await load(model) }
      catch { _ = model.expired(error) }
      await model.pullPositions()
    }
  }

  func load(_ model: AppModel) async throws {
    let version = configurationVersion
    let result = try await model.client.trackingStatus()
    guard !Task.isCancelled, version == configurationVersion else { return }
    apply(result)
  }

  func cancelPending(for id: String) {
    sent[id] = nil
    pending.removeValue(forKey: id)?.cancel()
  }

  func configured(_ result: TrackingOverview, itemID: String? = nil) {
    configurationVersion += 1
    if let itemID {
      cancelPending(for: itemID)
    }
    apply(result)
  }

  private func apply(_ result: TrackingOverview) {
    if accounts != result.accounts {
      configurationVersion += 1
      sent.removeAll()
      pending.values.forEach { $0.cancel() }
      pending.removeAll()
    }
    didLoadAccounts = true
    accounts = result.accounts
    log = result.log
  }

  func sync(_ item: LibraryItem, position: Position, model: AppModel) async {
    guard model.active, model.chapterFolders[item.id] == nil, !item.id.isEmpty, position.reset != true, didLoadAccounts, !accounts.isEmpty else { return }
    let finished = model.saved.isFinished(item)
    let done = finished ? 1 : position.done.isFinite ? min(0.94, max(0, position.done)) : 0
    let fileDone = position.fileDone == true
    let submission = Submission(bucket: Int((done * 50).rounded(.down)),
                                completedFile: fileDone ? position.file : nil, finished: finished)
    if let previous = sent[item.id], previous.matches(submission),
       previous.retryAfter.map({ $0 > .now }) ?? true {
      return
    }

    sent[item.id] = submission
    pending[item.id]?.cancel()
    pending[item.id] = Task { [weak self, weak model] in
      do { try await Task.sleep(for: .seconds(6)) } catch { return }
      guard let self, let model else { return }
      while self.sending[item.id] != nil {
        do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
      }
      guard self.sent[item.id]?.id == submission.id, !self.accounts.isEmpty else { return }
      self.sending[item.id] = self.pending.removeValue(forKey: item.id)
      await self.submit(item, position: position, done: done, submission: submission, model: model)
      self.sending[item.id] = nil
    }
  }

  private func submit(_ item: LibraryItem, position: Position, done: Double,
                      submission: Submission, model: AppModel) async {
    let version = configurationVersion
    let file = item.files.indices.contains(position.file) ? item.files[position.file].name : nil
    do {
      let result = try await model.client.syncTracking(
        itemID: item.id, title: item.title, author: item.author, kind: item.kind, file: file,
        files: item.files.count, done: done, fileDone: position.fileDone == true)
      guard !Task.isCancelled, version == configurationVersion else { return }
      log = Array((log.filter { $0.id != item.id } + result.log.filter { $0.id == item.id })
        .sorted { $0.at > $1.at }.prefix(30))
      if result.results?.values.contains(where: { !$0.ok && $0.state != "No match found" }) == true {
        retry(item.id, submission)
      }
    } catch {
      if !model.expired(error), !Task.isCancelled { retry(item.id, submission) }
    }
  }

  private func retry(_ id: String, _ submission: Submission) {
    if sent[id]?.id == submission.id { sent[id]?.retryAfter = .now + .seconds(120) }
  }

}

struct TrackersView: View {
  @Environment(AppModel.self) private var model
  @State private var loaded = false
  @State private var error: String?
  @State private var busy = false

  var body: some View {
    Form {
      Text("Your progress is sent while you read or listen. The token is stored on your server, for your account only.")
        .foregroundStyle(.secondary)
      if let error {
        SettingsStatus(message: error, isError: true)
        Button("Retry") { Task { await load() } }
      } else if !loaded {
        ProgressView("Loading …")
      } else {
        ForEach(TrackerService.settingsServices, id: \.rawValue) { service in
          SettingsTrackerAccount(service: service, busy: $busy)
        }
        if !model.tracking.log.isEmpty {
          Section("Recently tracked") {
            ForEach(Array(model.tracking.log.prefix(8)), id: \.id) { entry in
              ForEach(TrackerService.settingsServices, id: \.rawValue) { service in
                if let result = entry.services[service.rawValue] {
                  SettingsTrackerMatch(entry: entry, service: service, result: result)
                }
              }
            }
          }
        }
      }
    }
    .settingsPage("Tracking")
    .task { await load() }
  }

  private func load() async {
    error = nil
    do {
      try await model.tracking.load(model)
      loaded = true
    } catch {
      if !model.expired(error), !Task.isCancelled { self.error = errorMessage(error) }
    }
  }
}

private struct SettingsTrackerAccount: View {
  let service: TrackerService
  @Binding var busy: Bool
  @Environment(AppModel.self) private var model
  @Environment(\.openURL) private var openURL
  @State private var token = ""
  @State private var clientID = ""
  @State private var disconnect = false
  @State private var checking = false
  @State private var error: String?
  private var name: String { service.settingsName }

  var body: some View {
    Section(name) {
      if let account = model.tracking.accounts[service.rawValue] {
        Text("Connected as \(account)")
        Button("Disconnect", role: .destructive) { disconnect = true }
          .confirmationDialog("Disconnect \(name)?", isPresented: $disconnect, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { Task { await submit(disconnect: true) } }
            Button("Cancel", role: .cancel) {}
          } message: {
            Text("Progress is no longer sent. Your list on \(name) stays as it is.")
          }
      } else {
        Text(service == .anilist ? "Manga and light novels" : "Books, audiobooks and comics")
          .foregroundStyle(.secondary)
        if service == .anilist {
          if let url = URL(string: "https://anilist.co/settings/developer") {
            Link("Create an API client ↗", destination: url)
          }
          Text("with the redirect URL https://anilist.co/api/v2/oauth/pin")
            .font(.footnote).foregroundStyle(.secondary).textSelection(.enabled)
          LabeledContent("Enter its ID: ") {
            TextField("Client ID", text: $clientID).keyboardType(.numberPad)
              .accessibilityLabel("AniList client ID")
          }
          Button("Get your token ↗", action: authorize)
          Text("and paste it below.").foregroundStyle(.secondary)
        } else {
          if let url = URL(string: "https://hardcover.app/account/api/key/new?scope=read:me+read:me:content+read:catalog+read:library+write:library") {
            Link("Create an API key ↗", destination: url)
          }
          Text("with the preselected permissions.").foregroundStyle(.secondary)
          Text("Copy it and paste it below.").foregroundStyle(.secondary)
        }
        SecureField("Paste token", text: $token).accessibilityLabel("\(name) token")
        Button("Connect") { Task { await submit(disconnect: false) } }
          .disabled(token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
      }
      if checking { ProgressView("Checking …") }
      if let error { SettingsStatus(message: error, isError: true) }
    }
    .disabled(busy)
  }

  private func authorize() {
    let id = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !id.isEmpty, id.utf8.allSatisfy({ (48...57).contains($0) }),
          let url = URL(string: "https://anilist.co/api/v2/oauth/authorize?client_id=\(id)&response_type=token") else {
      error = "Enter the client ID first."
      return
    }
    error = nil
    openURL(url)
  }

  private func submit(disconnect: Bool) async {
    guard !busy else { return }
    busy = true
    checking = true
    error = nil
    defer { busy = false; checking = false }
    do {
      let result = try await (disconnect
        ? model.client.disconnectTracker(service)
        : model.client.connectTracker(service, token: token))
      model.tracking.configured(result)
      token = ""
    } catch {
      if !model.expired(error), !Task.isCancelled { self.error = errorMessage(error) }
    }
  }
}

private struct SettingsTrackerMatch: View {
  let entry: TrackerLog
  let service: TrackerService
  let result: TrackerResult
  @Environment(AppModel.self) private var model
  @Environment(\.reducedMotion) private var reduce
  @State private var editing = false
  @State private var query = ""
  @State private var candidates: [TrackerMatch]?
  @State private var busy = false
  @State private var message: String?
  @State private var failed = false
  @FocusState private var focused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(entry.title).font(.headline)
      SettingsStatus(message: detail, isError: !result.ok)
      if editing {
        TextField("Search \(service.settingsName)", text: $query).focused($focused)
          .submitLabel(.search).onSubmit { Task { await search() } }
        Button("Search") { Task { await search() } }
          .disabled(busy || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        if let candidates {
          ForEach(candidates, id: \.id) { candidate in
            Button { Task { await link(candidate) } } label: {
              VStack(alignment: .leading) {
                Text(candidate.title).font(.headline)
                Text(candidate.detail).font(.footnote).foregroundStyle(.secondary)
              }.frame(maxWidth: .infinity, alignment: .leading)
            }.disabled(busy)
          }
        }
      } else {
        Button(result.ok ? "Change" : "Match") {
          withAnimation(reduce ? nil : .smooth) {
            query = entry.title
            message = nil
            candidates = nil
            editing = true
          }
          focused = true
        }
      }
      if let message { SettingsStatus(message: message, isError: failed) }
    }
    .buttonStyle(.borderless)
  }

  private var detail: String {
    [service.settingsName, result.state, result.match == entry.title ? "" : result.match]
      .filter { !$0.isEmpty }.joined(separator: " · ")
  }

  private func search() async {
    guard !busy else { return }
    busy = true
    focused = false
    failed = false
    message = "Searching …"
    candidates = nil
    defer { busy = false }
    do {
      let found = try await model.client.trackerSearch(service, query: query).found
      candidates = found
      message = found.isEmpty ? "Nothing found." : nil
    } catch { report(error) }
  }

  private func link(_ candidate: TrackerMatch) async {
    guard !busy else { return }
    busy = true
    message = "Please wait …"
    failed = false
    defer { busy = false }
    do {
      let updated = try await model.client.linkTracker(service, itemID: entry.id, id: candidate.id, title: candidate.title)
      model.tracking.configured(updated, itemID: entry.id)
      editing = false
      message = "Saved. It applies the next time you read or listen."
    } catch { report(error) }
  }

  private func report(_ error: Error) {
    if !model.expired(error), !Task.isCancelled {
      message = errorMessage(error)
      failed = true
    }
  }
}
