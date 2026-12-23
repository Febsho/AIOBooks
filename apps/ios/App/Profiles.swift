import AIOBooksKit
import SwiftUI

/// An account this device knows. Passwords are never stored.
struct Profile: Codable, Hashable, Identifiable {
  let server: String
  let username: String
  var id: String { server + "\n" + username }

  static func load() -> [Self] {
    UserDefaults.standard.data(forKey: "aio.profiles").flatMap {
      try? JSONDecoder().decode([Self].self, from: $0)
    } ?? []
  }

  static func store(_ profiles: [Self]) {
    UserDefaults.standard.set(try? JSONEncoder().encode(profiles), forKey: "aio.profiles")
  }
}

struct ProfileBadge: View {
  let name: String
  var size: CGFloat = 32
  var body: some View {
    // A stable colour per name. `hashValue` changes with every launch.
    let hue = Double(name.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360
    Text(name.prefix(1).uppercased())
      .font(.system(size: size * 0.45, weight: .bold, design: .rounded))
      .foregroundStyle(.white)
      .frame(width: size, height: size)
      .background(Color(hue: hue, saturation: 0.55, brightness: 0.7).gradient, in: .circle)
      .accessibilityHidden(true)
  }
}

struct ProfilesView: View {
  @Environment(AppModel.self) private var model
  @Environment(Session.self) private var session
  @State private var accounts: [String] = []
  @State private var name = ""
  @State private var password = ""
  @State private var busy = false
  @State private var message = ""
  @State private var failed = false

  private var server: String { model.client.server.url.absoluteString }
  private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
  private var canCreate: Bool { !busy && !trimmed.isEmpty && password.count >= 8 && !model.offline }
  /// Server accounts that are not set up on this device yet.
  private var others: [String] {
    accounts.filter { account in
      !session.profiles.contains(Profile(server: server, username: account))
    }
  }

  var body: some View {
    Form {
      Section {
        ForEach(session.profiles) { profile in
          let current = profile == session.current
          Button {
            Task { await session.switchTo(profile) }
          } label: {
            HStack(spacing: 12) {
              ProfileBadge(name: profile.username)
              VStack(alignment: .leading) {
                Text(profile.username)
                if profile.server != server {
                  Text(profile.server).font(.footnote).foregroundStyle(.secondary)
                }
              }
              Spacer()
              if current { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }.frame(minHeight: 44).contentShape(.rect)
          }
          .buttonStyle(HomePressStyle())
          .accessibilityAddTraits(current ? .isSelected : [])
          .swipeActions {
            if !current {
              Button("Remove", role: .destructive) { session.forget(profile) }
            }
          }
        }
        Button("Sign in to another account", systemImage: "person.badge.key") { session.addProfile() }
      } header: {
        Text("On this device")
      } footer: {
        Text("Each profile has its own library, progress and connections. Swiping removes a profile from this device only.")
      }
      if !others.isEmpty {
        Section("Also on the server") {
          ForEach(others, id: \.self) { account in
            Button {
              Task { await session.switchTo(Profile(server: server, username: account)) }
            } label: {
              HStack(spacing: 12) {
                ProfileBadge(name: account)
                Text(account)
              }
            }.frame(minHeight: 44).buttonStyle(HomePressStyle())
          }
        }
      }
      Section {
        TextField("Name", text: $name).textContentType(.username)
          .textInputAutocapitalization(.never).autocorrectionDisabled()
        SecureField("Password (8+ characters)", text: $password).textContentType(.newPassword)
          .submitLabel(.done).onSubmit {
            if canCreate { Task { await create() } }
          }
        Button {
          Task { await create() }
        } label: {
          if busy { ProgressView() } else { Text("Create profile") }
        }
        .disabled(!canCreate)
        if !message.isEmpty { SettingsStatus(message: message, isError: failed) }
      } header: {
        Text("New profile")
      } footer: {
        Text("Creates an account on \(model.client.server.url.host() ?? server). It also works in the web app.")
      }
    }
    .settingsPage("Profiles")
    .task { await load() }
  }

  private func load() async {
    guard !model.offline else { return }
    do { accounts = try await model.client.accounts().users } catch { show(error) }
  }

  private func create() async {
    guard canCreate else { return }
    busy = true
    defer { busy = false }
    let created = trimmed
    do {
      accounts = try await session.createProfile(created, password).users
      name = ""
      password = ""
      failed = false
      message = "Profile “\(created)” created."
    } catch { show(error) }
  }

  private func show(_ error: Error) {
    guard !model.expired(error) else { return }
    failed = true
    message = errorMessage(error)
  }
}
